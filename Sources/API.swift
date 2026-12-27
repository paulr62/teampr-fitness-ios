import Foundation
import Security

// Talks to the Apps Script web app (the same functions the web page uses),
// through the token-protected API in Code.gs. The Google Sheet stays the database.

enum APIError: LocalizedError {
    case notConfigured
    case server(String)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return API.mode == .phone ? "Finish setting up the app first." : "Add your web app URL and API token in Settings first."
        case .server(let m): return m
        case .unreadable(let m): return "The web app sent something unexpected: \(m)"
        }
    }
}

/// Where the data lives: in your own Google Sheet (through Code.gs on Google's servers),
/// or only on this phone (the same Code.gs, run on the phone).
enum DataMode: String { case sheet, phone }

enum API {
    private static let urlKey = "apiURL"

    /// nil until chosen on first launch. Installs set up before phone mode existed count as sheet.
    static var mode: DataMode? {
        get {
            if let raw = UserDefaults.standard.string(forKey: "dataMode") { return DataMode(rawValue: raw) }
            return (URL(string: url) != nil && url.hasPrefix("https://") && !token.isEmpty) ? .sheet : nil
        }
        set { UserDefaults.standard.set(newValue?.rawValue ?? "none", forKey: "dataMode") }
    }
    private static let tokenKey = "apiToken"

    static var url: String {
        get { UserDefaults.standard.string(forKey: urlKey) ?? "" }
        set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: urlKey) }
    }

    /// Cached in memory (it's read on every request and from view bodies). Safe from any thread.
    private static let tokenCache = Keychain.Cached(tokenKey)

    static var token: String {
        get { tokenCache.value }
        set { tokenCache.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    static var isConfigured: Bool {
        switch mode {
        case .phone: return LocalBackend.shared.hasUser
        case .sheet: return URL(string: url) != nil && url.hasPrefix("https://") && !token.isEmpty
        case nil: return false
        }
    }

    /// Calls a Code.gs function and decodes its result.
    static func call<T: Decodable>(_ fn: String, _ args: [Any] = [], as type: T.Type) async throws -> T {
        let data = try await raw(fn, args)
        do {
            return try JSONDecoder().decode(Wrap<T>.self, from: data).r
        } catch {
            throw APIError.unreadable("\(fn): \(error)")
        }
    }

    /// Last saved result of a call, kept on the phone so screens can show it instantly.
    static func cached<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let d = try? Data(contentsOf: cacheFile(key)) else { return nil }
        return try? JSONDecoder().decode(Wrap<T>.self, from: d).r
    }

    /// Calls a Code.gs function, decodes it and saves the result under key for next time.
    static func callCaching<T: Decodable>(_ key: String, _ fn: String, _ args: [Any] = [], as type: T.Type) async throws -> T {
        let data = try await raw(fn, args)
        let value: T
        do { value = try JSONDecoder().decode(Wrap<T>.self, from: data).r }
        catch { throw APIError.unreadable("\(fn): \(error)") }
        try? data.write(to: cacheFile(key), options: .atomic)
        return value
    }

    private static func cacheFile(_ key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("api", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    /// Calls a Code.gs function when the result doesn't matter.
    static func run(_ fn: String, _ args: [Any] = []) async throws {
        _ = try await raw(fn, args)
    }

    private struct Wrap<T: Decodable>: Decodable { let r: T }

    private static func raw(_ fn: String, _ args: [Any]) async throws -> Data {
        if mode == .phone {
            guard isConfigured else { throw APIError.notConfigured }
            return try await LocalBackend.shared.call(fn, args)
        }
        guard isConfigured, let u = URL(string: url) else { throw APIError.notConfigured }
        var req = URLRequest(url: u)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["api": fn, "args": args, "token": token])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            let text = String(data: data.prefix(200), encoding: .utf8) ?? ""
            if text.contains("<html") || text.contains("<!DOCTYPE") {
                throw APIError.server("The web app returned a web page instead of data. Check the URL ends in /exec and that the deployment is set to 'Anyone'.")
            }
            throw APIError.unreadable(text)
        }
        if (obj["ok"] as? Bool) != true {
            throw APIError.server(obj["error"] as? String ?? "Unknown error from the web app.")
        }
        return try JSONSerialization.data(withJSONObject: ["r": obj["result"] ?? NSNull()])
    }
}

/// Small secrets (the Gemini key, a Sheet API token) in the iPhone's keychain.
///
/// Items are readable after the first unlock (so background syncs work) and deliberately not
/// "this device only": they come back when the phone is restored from its backup.
/// Every keychain result is checked; a value is never deleted before its replacement is stored.
enum Keychain {
    private static let service = "uk.teampr.fitness"

    private static func identity(_ key: String, service: String? = Keychain.service) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecAttrSynchronizable as String: false]
        if let service { q[kSecAttrService as String] = service }
        return q
    }

    private static func read(_ q: [String: Any]) -> (OSStatus, String?) {
        var query = q
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        guard status == errSecSuccess, let d = out as? Data else { return (status, nil) }
        return (status, String(data: d, encoding: .utf8))
    }

    /// Blocks on the keychain: call off the main thread, or go through `Cached`.
    static func get(_ key: String) -> String? {
        lookup(key).value
    }

    /// `answered` is false when the keychain couldn't be asked, so "no value" mustn't be remembered.
    private static func lookup(_ key: String) -> (value: String?, answered: Bool) {
        let (status, value) = read(identity(key))
        switch status {
        case errSecSuccess:
            return (value, true)
        case errSecItemNotFound:
            // Items saved by earlier versions had no service: move them across once.
            let (legacyStatus, legacy) = read(identity(key, service: nil))
            guard legacyStatus == errSecSuccess, let legacy else { return (nil, legacyStatus == errSecItemNotFound) }
            if (try? store(key, legacy)) != nil {
                // Only the old item, whose service is empty; the new one is untouched.
                let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrAccount as String: key,
                                        kSecAttrService as String: ""]
                _ = SecItemDelete(q as CFDictionary)
            }
            return (legacy, true)
        default:
            // errSecInteractionNotAllowed (phone locked since restart) and others: not "missing".
            return (nil, false)
        }
    }

    /// Blocks on the keychain. Returns false if the write failed.
    @discardableResult
    static func set(_ key: String, _ value: String) -> Bool {
        do {
            if value.isEmpty { try remove(key) } else { try store(key, value) }
            return true
        } catch {
            #if DEBUG
            print("Keychain write failed for \(key): \(error)")
            #endif
            return false
        }
    }

    /// One keychain item with an in-memory copy, so repeated reads don't touch the keychain.
    ///
    /// Thread safety: `stored` and `writes` are only touched while holding `lock`. All keychain
    /// work for the item runs on one serial queue, so writes reach the keychain in the order they
    /// were made and a load can't overtake them. The lock is never held while waiting on the queue.
    /// Every write to the item must go through this object, or the copy goes stale.
    final class Cached: @unchecked Sendable {
        private let key: String
        private let queue: DispatchQueue
        private let lock = NSLock()
        /// nil until loaded. An empty string means there is no item.
        private var stored: String?
        private var writes = 0

        init(_ key: String) {
            self.key = key
            self.queue = DispatchQueue(label: "uk.teampr.fitness.keychain." + key, qos: .userInitiated)
        }

        /// From memory once loaded. The first read waits for the keychain.
        var value: String {
            if let known = current() { return known }
            let found = queue.sync { Keychain.lookup(key) }
            lock.lock()
            defer { lock.unlock() }
            // A write made while we were loading is newer than what we read.
            if let stored { return stored }
            let loaded = found.value ?? ""
            if found.answered { stored = loaded }
            return loaded
        }

        /// Updates the copy at once and saves to the keychain in the background.
        func set(_ newValue: String) {
            lock.lock()
            defer { lock.unlock() }
            stored = newValue
            writes += 1
            let generation = writes
            queue.async { [self] in
                if Keychain.set(key, newValue) { return }
                // Not saved: forget the copy (unless there's a newer write) and read it again.
                lock.lock()
                defer { lock.unlock() }
                if writes == generation { stored = nil }
            }
        }

        private func current() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    struct Failure: Error { let status: OSStatus }

    /// Add, or update in place if it already exists.
    private static func store(_ key: String, _ value: String) throws {
        let id = identity(key)
        var add = id
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        switch SecItemAdd(add as CFDictionary, nil) {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            let status = SecItemUpdate(id as CFDictionary, [kSecValueData as String: Data(value.utf8)] as CFDictionary)
            guard status == errSecSuccess else { throw Failure(status: status) }
        case let status:
            throw Failure(status: status)
        }
    }

    private static func remove(_ key: String) throws {
        let status = SecItemDelete(identity(key) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure(status: status) }
    }
}

// MARK: - Shapes returned by Code.gs

struct UserData: Decodable {
    let date: String
    let targetCalories: Double?
    let exercise: Exercise?
    let targetProtein: Double?
    let targetFiber: Double?
    let maintenance: Maintenance?
    let consumedCalories: Double
    let consumedProtein: Double
    let consumedFiber: Double
    let diary: [DiaryEntry]
    let health: HealthValues?
    let bodyFatLatest: BodyFatLatest?
    let weight: WeightInfo?
    let trend: Trend?
    let weekly: Weekly?
    let goal: Goal?
    let geminiConfigured: Bool?
    let plan: Plan?
    let targetSteps: Double?
    let water: Water?
    let workouts: [WorkoutLite]?
    let weekBudget: WeekBudget?
    let alcohol: Alcohol?

    struct Alcohol: Decodable { let units: Double; let guideline: Double? }

    struct WeekBudget: Decodable {
        let start: String
        let banked: Double
        let loggedDays: Int
        let remainingDays: Int
        let perDay: Double
        let todayTarget: Double
        let todayWithBank: Double
        let days: [Day]
        struct Day: Decodable, Identifiable { let iso: String; let target: Double; let eaten: Double; let logged: Bool; var id: String { iso } }
    }

    struct WorkoutLite: Decodable { let type: String?; let mins: Double? }

    var dayTarget: Double { exercise?.total ?? targetCalories ?? 0 }

    struct Plan: Decodable {
        let key: String?
        let pace: String?
        let label: String?
        let deficit: Double?
        let band: Band?
        struct Band: Decodable { let low: Double; let high: Double; let centre: Double?; let status: String? }
    }
    struct Water: Decodable { let ml: Double; let target: Double }

    struct Exercise: Decodable {
        let mode: String?
        let pct: Double?
        let active: Double?
        let baseline: Double?
        let bonus: Double?
        let total: Double?
        let topUp: Double?
        let floor: Double?
    }
    struct Maintenance: Decodable {
        let maintenance: Double?
        let source: String?
        let confidence: Double?
        let resting: Double?
        let bmr: Double?
        let loggedDays: Double?
        let adaptive: Double?
    }
    struct HealthValues: Decodable {
        let steps: Double?
        let activeEnergy: Double?
        let restingHR: Double?
        let hrv: Double?
        let sleepHours: Double?
        let exerciseMinutes: Double?
        let bodyFat: Double?
    }
    struct BodyFatLatest: Decodable { let value: Double; let iso: String }
    struct WeightInfo: Decodable {
        let onDate: Double?
        let kg: Double?
        let bmi: Double?
        let bmiFromTrend: Bool?
        let latest: Double?
        let latestKg: Double?
        let latestDate: String?
    }
    struct Trend: Decodable { let value: Double?; let change7: Double?; let ratePerWeek: Double? }
    struct Weekly: Decodable {
        let average: Double?
        let previousAverage: Double?
        let change: Double?
        let start: String?
        let end: String?
    }
    struct Goal: Decodable { let weight: Double; let toGo: Double; let reached: Bool; let projectedDate: String? }
}

struct DiaryEntry: Decodable, Identifiable, Hashable {
    let row: Int
    let time: String
    let rawName: String
    let name: String
    let grams: Double?
    let meal: String
    let cals: Double
    let pro: Double
    let fib: Double
    var id: String { "\(row)|\(rawName)" }
}

/// A food the web app suggests: values `per` 100 g (unit "g") or per portion.
struct FoodItem: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var qty: Double
    var unit: String
    var per: Per
    var origQty: Double?
    var confidence: String?
    var source: String?
    /// Sheet row, for favourites (needed to delete one).
    var row: Int?

    struct Per: Codable, Hashable { var cals: Double; var pro: Double; var fib: Double }

    enum CodingKeys: String, CodingKey { case name, qty, unit, per, origQty, confidence, source, row }

    var base: Double { unit == "portion" ? 1 : 100 }
    var cals: Double { per.cals * qty / base }
    var pro: Double { per.pro * qty / base }
    var fib: Double { per.fib * qty / base }

    /// What saveFoodItems expects. `remember` saves the corrected portion to FoodMemory.
    func saveDict(remember: Bool) -> [String: Any] {
        var d: [String: Any] = ["name": name, "cals": cals.rounded(), "pro": round1(pro), "fib": round1(fib)]
        if unit == "g" { d["grams"] = qty.rounded() }
        if remember {
            d["remember"] = ["unit": unit, "qty": qty, "per": ["cals": per.cals, "pro": per.pro, "fib": per.fib]]
        }
        return d
    }

    var asDict: [String: Any] {
        ["name": name, "qty": qty, "unit": unit, "per": ["cals": per.cals, "pro": per.pro, "fib": per.fib]]
    }

    static func quick(name: String, cals: Double, pro: Double, fib: Double) -> FoodItem {
        FoodItem(name: name, qty: 1, unit: "portion", per: Per(cals: cals, pro: pro, fib: fib), origQty: 1,
                 confidence: "high", source: "quick", row: nil)
    }
}

struct FoodResult: Decodable {
    let items: [FoodItem]
    let notes: String?
}

struct BarcodeResult: Decodable {
    let found: Bool
    let barcode: String?
    let items: [FoodItem]?
    let servingLabel: String?
    let fiberMissing: Bool?
    let incomplete: Bool?
}

struct ServerSettings: Decodable {
    let goalWeight: Double?
    let deficit: Double?
    let exerciseMode: String?
    let exercisePct: Double?
    let plan: String?
    let pace: String?
    let waterTarget: Double?
    let stepTarget: Double?
    let stepGoalMode: String?
    let stepGoalMax: Double?
    let defaultWater: Double?
    let geminiConfigured: Bool?
    let geminiModel: String?
    let webhookUrl: String?
}
