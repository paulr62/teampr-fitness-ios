import Foundation
import WatchConnectivity

/// The iPhone side of the Watch app: sends today's numbers to the watch and
/// carries out what the watch asks for (add water, log a weigh-in).
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ s: WidgetSnapshot) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired, session.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(s) else { return }
        try? session.updateApplicationContext(["snapshot": data])
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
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
                reply(r)
            } catch {
                reply(["ok": false, "error": error.localizedDescription])
            }
        }
    }
}
