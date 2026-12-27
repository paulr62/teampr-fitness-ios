import Foundation
import HealthKit
import WatchConnectivity

/// The iPhone side of the Watch app: sends today's numbers to the watch and
/// carries out what the watch asks for (add water, log a weigh-in or a strength set).
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private static let zonesKey = "watchZonesSent"
    private let health = HKHealthStore()
    private var zonesChecked: Date?

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        refreshZones()
    }

    func send(_ s: WidgetSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(s) else { return }
        var context: [String: Any] = ["snapshot": data]
        context["zones"] = storedZones
        try? session.updateApplicationContext(context)
    }

    // MARK: Heart rate zones

    private var storedZones: [String: Any]? { UserDefaults.standard.dictionary(forKey: Self.zonesKey) }

    /// Works out the watch's zone figures, at most once an hour. Rest is 0 if unknown,
    /// and the watch then uses its own Health data.
    private func refreshZones() {
        Task { @MainActor in
            if let last = self.zonesChecked, Date().timeIntervalSince(last) < 3600 {
                self.pushZones()
                return
            }
            guard let maxHR = HRZoneMath.maxHeartRate(self.health) else { return }
            self.zonesChecked = Date()
            var rest = await HRZoneMath.latestRestingHR(self.health)
            if rest == nil, API.isConfigured {
                let d = try? await API.call("getUserData", [Parse.isoString(Date())], as: UserData.self)
                rest = d?.health?.restingHR
            }
            let zones: [String: Any] = ["rest": Int((rest ?? 0).rounded()), "max": Int(maxHR.rounded())]
            UserDefaults.standard.set(zones, forKey: Self.zonesKey)
            self.pushZones()
        }
    }

    /// Adds the zones to whatever was last sent to the watch.
    private func pushZones() {
        guard WCSession.isSupported(), let zones = storedZones else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled else { return }
        var context = session.applicationContext
        context["zones"] = zones
        try? session.updateApplicationContext(context)
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        refreshZones()
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        handle(message, reply: replyHandler)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        handle(userInfo) { _ in }
    }

    private func handle(_ m: [String: Any], reply: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            let today = Parse.isoString(Date())
            do {
                guard API.isConfigured else { throw APIError.notConfigured }
                let day = (m["iso"] as? String) ?? today
                if let set = m["strengthSet"] as? [String: Any] {
                    var o = set
                    o["iso"] = day
                    let saved = try await API.call("logStrengthSet", [o], as: WatchSetResult.self)
                    reply(["ok": true, "isPR": saved.isPR ?? false, "suggestion": saved.suggestion ?? ""])
                    return
                }
                if m["strengthRecent"] != nil {
                    let summary = try await API.call("getStrengthSummary", as: WatchStrengthSummary.self)
                    // Most recently trained first.
                    let newest = summary.exercises.sorted { ($0.lastIso ?? "") > ($1.lastIso ?? "") }
                    let list: [[String: Any]] = newest.prefix(20).map { e in
                        var d: [String: Any] = ["name": e.name]
                        d["lastTop"] = e.lastTop?.plist
                        return d
                    }
                    reply(["ok": true, "exercises": list])
                    return
                }
                if m["refresh"] != nil { refreshZones() }
                if m["list"] != nil {
                    // Recipes and recent foods for the watch's Log food screen.
                    var r: [String: Any] = ["ok": true]
                    let recipes = (try? await API.call("getSavedMeals", as: [Recipe].self)) ?? []
                    r["recipes"] = recipes.prefix(25).map { ["name": $0.name, "cals": $0.cals, "pro": $0.pro, "fib": $0.fib] as [String: Any] }
                    let recents = (try? await API.call("getRecentFoods", as: [FoodItem].self)) ?? []
                    r["recents"] = recents.prefix(15).map { $0.saveDict(remember: false) }
                    reply(r)
                    return
                }
                if let item = m["logItem"] as? [String: Any] {
                    try await API.run("saveFoodItems", [[item], day, (m["meal"] as? String) ?? "Snacks"])
                }
                if let text = m["logText"] as? String, !text.isEmpty {
                    _ = try await API.call("logFoodText", [text, (m["meal"] as? String) ?? "", day], as: LoggedFood.self)
                }
                if let ml = m["addWater"] as? Int, ml != 0 {
                    try await API.run("addWater", [ml, day])
                }
                if let lbs = m["weight"] as? Double {
                    try await API.run("saveWeight", [lbs, day])
                    let ctx = AppData.container.mainContext
                    try? HealthIngest.upsertWeight(day, lbs: lbs, ctx, source: "watch")
                    try? ctx.save()
                    HealthSync.shared.saveWeighIn(lbs: lbs, bodyFat: nil)
                }
                let d = try await API.call("getUserData", [today], as: UserData.self)
                WidgetBridge.publish(d, iso: today)
                var r: [String: Any] = ["ok": true]
                if let s = SharedStore.load(), let data = try? JSONEncoder().encode(s) { r["snapshot"] = data }
                r["zones"] = storedZones
                reply(r)
            } catch {
                reply(["ok": false, "error": error.localizedDescription])
            }
        }
    }
}

// MARK: - Strength shapes

private struct WatchSetResult: Decodable {
    let isPR: Bool?
    let suggestion: String?
}

private struct WatchStrengthSummary: Decodable {
    let exercises: [Item]

    struct Item: Decodable {
        let name: String
        let lastIso: String?
        let lastTop: Top?
    }

    /// The last top set: a weight in kg, a short description, or {weightKg, reps}.
    enum Top: Decodable {
        case weight(Double)
        case text(String)
        case set(weightKg: Double?, reps: Int?)

        private struct Parts: Decodable {
            let weightKg: Double?
            let reps: Int?
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let v = try? c.decode(Double.self) { self = .weight(v); return }
            if let s = try? c.decode(String.self) { self = .text(s); return }
            let p = try c.decode(Parts.self)
            self = .set(weightKg: p.weightKg, reps: p.reps)
        }

        /// A value WatchConnectivity can send.
        var plist: Any {
            switch self {
            case .weight(let v): return v
            case .text(let s): return s
            case .set(let kg, let reps):
                var d: [String: Any] = [:]
                d["weightKg"] = kg
                d["reps"] = reps
                return d
            }
        }
    }
}
