import Foundation
import UserNotifications

/// A 6pm nudge on days with a plan session that isn't done yet. Only used when
/// notifications are already allowed; it never asks for permission itself.
enum PlanReminders {
    private static let prefix = "plan-"
    private static let hour = 18

    static func refresh(active: GuidedActivePlan?) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests()
        let mine = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: mine)

        guard let active else { return }
        let settings = await center.notificationSettings()
        let status = settings.authorizationStatus
        guard status == .authorized || status == .provisional else { return }

        for session in active.upcoming {
            guard let iso = session.iso, let note = notification(for: session, iso: iso, plan: active) else { continue }
            try? await center.add(note)
        }
    }

    private static func notification(for session: GuidedSession, iso: String, plan: GuidedActivePlan) -> UNNotificationRequest? {
        let parts = iso.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var when = DateComponents()
        when.calendar = Calendar(identifier: .gregorian)
        when.year = parts[0]
        when.month = parts[1]
        when.day = parts[2]
        when.hour = hour
        when.minute = 0
        guard let fire = when.date, fire > Date() else { return nil }

        let content = UNMutableNotificationContent()
        content.title = plan.title
        content.body = "Today's session: \(wording(session, kind: plan.kind))"
        content.sound = .default
        let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: false)
        return UNNotificationRequest(identifier: prefix + iso, content: content, trigger: trigger)
    }

    private static func wording(_ session: GuidedSession, kind: String) -> String {
        guard kind == "running" else { return session.title }
        return "\(session.title), \(GuidedFormat.minutes(session.totalMinutes))"
    }
}
