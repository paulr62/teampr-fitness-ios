import SwiftUI
import UIKit
import UserNotifications

/// Home Screen quick actions (long-press the icon) and notification buttons.
@MainActor
final class QuickActions: ObservableObject {
    static let shared = QuickActions()
    @Published var openAddFood = false
    @Published var tab: Int?

    func handle(_ type: String) {
        switch type {
        case "uk.teampr.fitness.logfood":
            tab = 0; openAddFood = true
        case "uk.teampr.fitness.water":
            tab = 0
            Task {
                let iso = Parse.isoString(Date())
                try? await API.run("addWater", [250, iso])
                NotificationCenter.default.post(name: HealthSync.syncedNotification, object: nil)
            }
        case "uk.teampr.fitness.weigh":
            tab = 2
        case "uk.teampr.fitness.progress":
            tab = 3
        default:
            break
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        // Bring Bluetooth up straight away when iOS relaunches the app for the scale,
        // or when a scale has been used before (so background weigh-ins keep working).
        if launchOptions?[.bluetoothCentrals] != nil || (ScaleService.hasKnownScale && ScaleService.backgroundOn) {
            _ = ScaleService.shared
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem {
            let type = item.type
            Task { @MainActor in QuickActions.shared.handle(type) }
        }
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    // Show reminders even while the app is open.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    // "Log …" buttons on the lunch and dinner reminders.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        guard action.hasPrefix("log"), let n = Int(action.dropFirst(3)), category.hasPrefix("pr.meal.") else { return }
        let meal = String(category.dropFirst("pr.meal.".count))
        await MainActor.run { }
        guard let item = Reminders.quickItems(for: meal)[safe: n] else { return }
        let iso = Parse.isoString(Date())
        do {
            try await API.run("saveFoodItems", [[item], iso, meal])
            if let d = try? await API.call("getUserData", [iso], as: UserData.self) {
                await MainActor.run { WidgetBridge.publish(d, iso: iso) }
            }
            await MainActor.run { NotificationCenter.default.post(name: HealthSync.syncedNotification, object: nil) }
        } catch {}
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
                     completionHandler: @escaping (Bool) -> Void) {
        let type = shortcutItem.type
        Task { @MainActor in QuickActions.shared.handle(type) }
        completionHandler(true)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// "2,300 steps short" in the early evening, at most once a day.
enum StepNudge {
    static let onKey = "stepNudgeOn", timeKey = "stepNudgeTime"
    private static let sentKey = "stepNudgeSent"

    static func check(steps: Double, target: Double) {
        let d = UserDefaults.standard
        guard d.bool(forKey: onKey), target > 0 else { return }
        let mins = d.object(forKey: timeKey) as? Int ?? 18 * 60
        let c = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let now = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        guard now >= mins, now < 22 * 60 else { return }
        let today = Parse.isoString(Date())
        guard d.string(forKey: sentKey) != today else { return }
        let short = target - steps
        guard short >= 500 else { return }
        d.set(today, forKey: sentKey)
        let walk = max(5, Int((short / 110).rounded() / 5) * 5)
        let content = UNMutableNotificationContent()
        content.title = "\(Int(short).formatted()) steps to go"
        content.body = "A \(walk)-minute walk would reach today's \(Int(target).formatted())."
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "pr.steps.\(today)", content: content,
                                                                     trigger: UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)))
    }
}
