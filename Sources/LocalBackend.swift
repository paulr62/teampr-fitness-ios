import Foundation
import JavaScriptCore
import CryptoKit
import UIKit

/// Phone-only mode: runs the same Code.gs as the Google Sheet version, inside JavaScriptCore,
/// against a "spreadsheet" kept in a file on the phone. Screens call it through API exactly as
/// they call the web app, so both modes behave the same.
final class LocalBackend {
    static let shared = LocalBackend()

    private let queue = DispatchQueue(label: "pr.localbackend")
    private var context: JSContext?

    static var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("phone-store.json")
    }

    static var reportsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: Calls

    /// Runs a Code.gs API function and returns its result wrapped as {"r": result}.
    func call(_ fn: String, _ args: [Any]) async throws -> Data {
        let argsJSON = String(data: try JSONSerialization.data(withJSONObject: args), encoding: .utf8) ?? "[]"
        let text: String = try await run { ctx in
            ctx.objectForKeyedSubscript("__call").call(withArguments: [fn, argsJSON])?.toString() ?? ""
        }
        guard let d = text.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else {
            throw APIError.unreadable(text)
        }
        if (obj["ok"] as? Bool) != true { throw APIError.server(obj["error"] as? String ?? "Unknown error.") }
        return try JSONSerialization.data(withJSONObject: ["r": obj["result"] ?? NSNull()], options: [.fragmentsAllowed])
    }

    func setupNewUser(_ profile: [String: Any]) async throws {
        let json = String(data: try JSONSerialization.data(withJSONObject: profile), encoding: .utf8) ?? "{}"
        _ = try await run { $0.objectForKeyedSubscript("__setupNewUser").call(withArguments: [json]) }
    }

    func saveProfile(_ profile: [String: Any]) async throws {
        let json = String(data: try JSONSerialization.data(withJSONObject: profile), encoding: .utf8) ?? "{}"
        _ = try await run { $0.objectForKeyedSubscript("__saveProfile").call(withArguments: [json]) }
    }

    func profile() async throws -> LocalProfile? {
        let text: String = try await run { $0.objectForKeyedSubscript("__getProfile").call(withArguments: [])?.toString() ?? "null" }
        guard let d = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(LocalProfile.self, from: d)
    }

    var hasUser: Bool { FileManager.default.fileExists(atPath: Self.storeURL.path) }

    /// Everything on the phone as one JSON file (backup).
    func exportStore() async throws -> Data {
        let text: String = try await run { $0.objectForKeyedSubscript("__exportStore").call(withArguments: [])?.toString() ?? "" }
        return Data(text.utf8)
    }

    /// Replaces everything with a backup or an imported workbook.
    func replaceStore(_ data: Data) async throws {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], obj["sheets"] is [String: Any] else {
            throw APIError.unreadable("That file isn't a PR Weight and Fitness phone backup.")
        }
        let text = String(decoding: data, as: UTF8.self)
        _ = try await run { $0.objectForKeyedSubscript("__replaceStore").call(withArguments: [text]) }
    }

    func eraseAll() async {
        _ = try? await run { _ in true }
        try? FileManager.default.removeItem(at: Self.storeURL)
        queue.sync { context = nil }
    }

    // MARK: Engine

    private func run<T>(_ body: @escaping (JSContext) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                do {
                    let ctx = try self.engine()
                    var jsError: String?
                    ctx.exceptionHandler = { _, ex in jsError = ex?.toString() }
                    let v = try body(ctx)
                    if let jsError { throw APIError.server("Script error: \(jsError)") }
                    cont.resume(returning: v)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    private func engine() throws -> JSContext {
        if let context { return context }
        guard let ctx = JSContext() else { throw APIError.server("Couldn't start the on-phone engine.") }
        var loadError: String?
        ctx.exceptionHandler = { _, ex in loadError = ex?.toString() }
        ctx.setObject(Host.make(in: ctx), forKeyedSubscript: "__host" as NSString)
        // The shim, then Code.gs, then each feature module (Strength.js, Plans.js…) in name order.
        let modules = (Bundle.main.urls(forResourcesWithExtension: "js", subdirectory: nil) ?? [])
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { $0 != "AppsScriptShim" && $0 != "Code" }
            .sorted()
        for name in ["AppsScriptShim", "Code"] + modules {
            guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
                  let src = try? String(contentsOf: url, encoding: .utf8) else {
                throw APIError.server("Missing \(name).js in the app.")
            }
            ctx.evaluateScript(src, withSourceURL: url)
            if let loadError { throw APIError.server("Couldn't load \(name).js: \(loadError)") }
        }
        context = ctx
        return ctx
    }
}

struct LocalProfile: Decodable {
    var feet: Double
    var inches: Double
    var gender: String
    var activity: Double
    var weightLbs: Double
    var startWeight: Double?
    var age: Double
    var goalWeight: Double?
    var deficit: Double

    var heightCm: Double { (feet * 12 + inches) * 2.54 }
}

// MARK: - Native services for the shim

private enum Host {
    static func make(in ctx: JSContext) -> JSValue {
        let host = JSValue(newObjectIn: ctx)!
        func set(_ name: String, _ block: Any) { host.setObject(block, forKeyedSubscript: name as NSString) }

        let log: @convention(block) (String) -> Void = { text in
            #if DEBUG
            print("[js] \(text)")
            #endif
        }
        set("log", log)

        let load: @convention(block) () -> String? = {
            (try? String(contentsOf: LocalBackend.storeURL, encoding: .utf8))
        }
        set("load", load)

        let save: @convention(block) (String) -> Void = { text in
            try? Data(text.utf8).write(to: LocalBackend.storeURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        set("save", save)

        let tz: @convention(block) () -> String = { TimeZone.current.identifier }
        set("timeZone", tz)

        let formatDate: @convention(block) (Double, String, String) -> String = { ms, zone, fmt in
            formatter(zone, fmt).string(from: Date(timeIntervalSince1970: ms / 1000))
        }
        set("formatDate", formatDate)

        let parseDate: @convention(block) (String, String, String) -> Any = { text, zone, fmt in
            guard let d = formatter(zone, fmt).date(from: text) else { return NSNull() }
            return d.timeIntervalSince1970 * 1000
        }
        set("parseDate", parseDate)

        let uuid: @convention(block) () -> String = { UUID().uuidString.lowercased() }
        set("uuid", uuid)

        let sleep: @convention(block) (Double) -> Void = { ms in Thread.sleep(forTimeInterval: min(ms, 10_000) / 1000) }
        set("sleep", sleep)

        let md5: @convention(block) (String) -> String = { text in
            Insecure.MD5.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        set("md5", md5)

        let getProp: @convention(block) (String) -> String = { key in
            if key == "GEMINI_API_KEY" { return Gemini.key }
            if isSecretProperty(key) { return Keychain.get("jsprop." + key) ?? "" }
            return UserDefaults.standard.string(forKey: "jsprop." + key) ?? ""
        }
        set("getProp", getProp)

        let setProp: @convention(block) (String, String) -> Void = { key, value in
            if key == "GEMINI_API_KEY" { Gemini.key = value; return }
            if isSecretProperty(key) {
                Keychain.set("jsprop." + key, value)
                UserDefaults.standard.removeObject(forKey: "jsprop." + key)
                return
            }
            if value.isEmpty { UserDefaults.standard.removeObject(forKey: "jsprop." + key) }
            else { UserDefaults.standard.set(value, forKey: "jsprop." + key) }
        }
        set("setProp", setProp)

        let fetch: @convention(block) (String, String) -> String = { url, optsJSON in
            fetchSync(url, optsJSON)
        }
        set("fetch", fetch)

        let aiMode: @convention(block) () -> String = { AIMode.current.rawValue }
        set("aiMode", aiMode)
        let aiReady: @convention(block) () -> String = { AppleAI.readyJSON() }
        set("aiReady", aiReady)
        let aiGenerate: @convention(block) (String, String) -> String = { engine, request in
            AppleAI.generateSync(engine, request)
        }
        set("aiGenerate", aiGenerate)
        let aiUsed: @convention(block) (String, String) -> Void = { job, engine in
            Task { @MainActor in AIStatus.shared.record(job, engine) }
        }
        set("aiUsed", aiUsed)

        let makePdf: @convention(block) (String, String) -> String = { html, name in
            makePDF(html: html, name: name)
        }
        set("makePdf", makePdf)

        return host
    }

    private static var formatters: [String: DateFormatter] = [:]
    private static func formatter(_ zone: String, _ fmt: String) -> DateFormatter {
        let key = zone + "|" + fmt
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.calendar = Calendar(identifier: .gregorian)
        f.timeZone = TimeZone(identifier: zone) ?? .current
        f.dateFormat = fmt
        formatters[key] = f
        return f
    }

    /// The only places the phone's copy of Code.gs may connect to, over HTTPS:
    /// Google's Gemini service and Open Food Facts.
    static func isAllowedAddress(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == "generativelanguage.googleapis.com" || host == "openfoodfacts.org" || host.hasSuffix(".openfoodfacts.org")
    }

    /// UrlFetchApp.fetch, done synchronously because Code.gs expects it to be.
    private static func fetchSync(_ urlString: String, _ optsJSON: String) -> String {
        func out(_ o: [String: Any]) -> String {
            String(data: (try? JSONSerialization.data(withJSONObject: o)) ?? Data("{}".utf8), encoding: .utf8) ?? "{}"
        }
        guard let url = URL(string: urlString) else { return out(["error": "Bad address: \(urlString)"]) }
        guard isAllowedAddress(url) else { return out(["error": "The app doesn't connect to \(url.host ?? urlString)."]) }
        let opts = ((try? JSONSerialization.jsonObject(with: Data(optsJSON.utf8))) as? [String: Any]) ?? [:]
        var req = URLRequest(url: url)
        req.timeoutInterval = 90
        req.httpMethod = (opts["method"] as? String) ?? "GET"
        for (k, v) in (opts["headers"] as? [String: Any]) ?? [:] { req.setValue("\(v)", forHTTPHeaderField: k) }
        if let ct = opts["contentType"] as? String { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        if let body = opts["payload"] as? String { req.httpBody = Data(body.utf8) }

        let sem = DispatchSemaphore(value: 0)
        var result: [String: Any] = ["error": "No response."]
        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let err {
                result = ["error": err.localizedDescription]
            } else if let http = resp as? HTTPURLResponse {
                let text = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) } ?? ""
                var headers: [String: String] = [:]
                for (k, v) in http.allHeaderFields { headers["\(k)"] = "\(v)" }
                result = ["code": http.statusCode, "text": text, "headers": headers]
            }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + 120)
        return out(result)
    }

    /// Turns the report HTML into a PDF in the app's Documents/Reports folder.
    private static func makePDF(html: String, name: String) -> String {
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let fileURL = LocalBackend.reportsDir.appendingPathComponent(safe.hasSuffix(".pdf") ? safe : safe + ".pdf")
        let work = {
            let renderer = UIPrintPageRenderer()
            renderer.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
            let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4 in points
            renderer.setValue(page, forKey: "paperRect")
            renderer.setValue(page.insetBy(dx: 36, dy: 36), forKey: "printableRect")
            let data = NSMutableData()
            UIGraphicsBeginPDFContextToData(data, page, nil)
            for i in 0..<max(1, renderer.numberOfPages) {
                UIGraphicsBeginPDFPage()
                renderer.drawPage(at: i, in: UIGraphicsGetPDFContextBounds())
            }
            UIGraphicsEndPDFContext()
            try? data.write(to: fileURL, options: .atomic)
        }
        if Thread.isMainThread { work() } else { DispatchQueue.main.sync(execute: work) }
        return fileURL.absoluteString
    }
}


/// Script properties that hold secrets (tokens, keys) live in the keychain, not UserDefaults.
func isSecretProperty(_ key: String) -> Bool {
    let k = key.uppercased()
    return k.contains("TOKEN") || k.hasSuffix("_KEY") || k.contains("SECRET") || k.contains("PASSWORD")
}
