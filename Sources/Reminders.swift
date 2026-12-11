import SwiftUI
import UserNotifications

/// Local reminders. Weigh-in and meal nudges are scheduled a week ahead and
/// today's is skipped once you've already done it. Wording is kept neutral.
enum Reminders {
    // Settings keys (minutes after midnight for times)
    static let weighOn = "remWeighOn", weighTime = "remWeighTime"
    static let lunchOn = "remLunchOn", lunchTime = "remLunchTime"
    static let dinnerOn = "remDinnerOn", dinnerTime = "remDinnerTime"
    static let weeklyOn = "remWeeklyOn"
    static let doseOn = "remDoseOn", doseDay = "remDoseDay", doseTime = "remDoseTime"
    private static let prefix = "pr."

    /// Your usual foods for a meal, offered as buttons on its reminder.
    static func quickItems(for meal: String) -> [[String: Any]] {
        guard let data = d.data(forKey: "quick_" + meal),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return list
    }

    private static func prepareQuick(_ meal: String) async {
        struct Usual: Decodable { let name: String; let cals: Double; let pro: Double; let fib: Double; let grams: Double? }
        guard let usual = try? await API.call("usualFoods", [meal, 3], as: [Usual].self), !usual.isEmpty else { return }
        let items: [[String: Any]] = usual.map {
            var o: [String: Any] = ["name": $0.name, "cals": $0.cals, "pro": $0.pro, "fib": $0.fib]
            if let g = $0.grams { o["grams"] = g }
            return o
        }
        if let data = try? JSONSerialization.data(withJSONObject: items) { d.set(data, forKey: "quick_" + meal) }
        let actions = usual.enumerated().map { i, u in
            UNNotificationAction(identifier: "log\(i)", title: "Log \(u.name) (\(Int(u.cals)) kcal)", options: [])
        }
        let cat = UNNotificationCategory(identifier: "pr.meal." + meal, actions: actions, intentIdentifiers: [], options: [])
        let center = UNUserNotificationCenter.current()
        var cats = await center.notificationCategories()
        cats = cats.filter { $0.identifier != cat.identifier }
        cats.insert(cat)
        center.setNotificationCategories(cats)
    }

    private static var d: UserDefaults { .standard }
    private static func minutes(_ key: String, _ def: Int) -> Int { d.object(forKey: key) as? Int ?? def }

    static func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Rebuilds every reminder. Pass today's data so today's nudges are skipped when done.
    static func refresh(_ today: UserData? = nil) async {
        let score = d.integer(forKey: "weekScore"), maxScore = d.integer(forKey: "weekMax")
        let weekScore: (Int, Int)? = maxScore > 0 ? (score, maxScore) : nil
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: pending)

        if d.bool(forKey: lunchOn) { await prepareQuick("Lunch") }
        if d.bool(forKey: dinnerOn) { await prepareQuick("Dinner") }
        let cal = Calendar.current
        let now = Date()
        let todayIso = Parse.isoString(now)
        let weighedToday = today?.weight?.latestDate == todayIso
        let meals = Set((today?.diary ?? []).map(\.meal))

        for offset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: now)) else { continue }
            let isToday = offset == 0
            if d.bool(forKey: weighOn) && !(isToday && weighedToday) {
                add(center, "weigh.\(offset)", day, minutes(weighTime, 7 * 60 + 30),
                    "Morning weigh-in", "Step on the scale before breakfast.")
            }
            if d.bool(forKey: lunchOn) && !(isToday && meals.contains("Lunch")) {
                add(center, "lunch.\(offset)", day, minutes(lunchTime, 14 * 60),
                    "Lunch", "Don't forget to log lunch. Press and hold to log your usual.", category: "pr.meal.Lunch")
            }
            if d.bool(forKey: dinnerOn) && !(isToday && meals.contains("Dinner")) {
                add(center, "dinner.\(offset)", day, minutes(dinnerTime, 20 * 60 + 30),
                    "Dinner", "Log your dinner to keep today's total right. Press and hold to log your usual.", category: "pr.meal.Dinner")
            }
        }

        if d.bool(forKey: weeklyOn) {
            var c = DateComponents(); c.weekday = 1; c.hour = 18; c.minute = 0
            let body = weekScore.map { "You hit \($0.0) of \($0.1) goals this week. Tap to see your progress." }
                ?? "Your weekly summary is ready. Tap to see your progress."
            repeating(center, "weekly", c, "Your week", body)
        }
        if d.bool(forKey: doseOn) {
            let m = minutes(doseTime, 9 * 60)
            var c = DateComponents(); c.weekday = d.object(forKey: doseDay) as? Int ?? 1; c.hour = m / 60; c.minute = m % 60
            repeating(center, "dose", c, "Weekly reminder", "Tap for details.")
        }
    }

    private static func add(_ center: UNUserNotificationCenter, _ id: String, _ day: Date, _ mins: Int, _ title: String, _ body: String,
                            category: String? = nil) {
        guard let fire = Calendar.current.date(byAdding: .minute, value: mins, to: day), fire > Date() else { return }
        let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        schedule(center, id, UNCalendarNotificationTrigger(dateMatching: c, repeats: false), title, body, category: category)
    }

    private static func repeating(_ center: UNUserNotificationCenter, _ id: String, _ c: DateComponents, _ title: String, _ body: String) {
        schedule(center, id, UNCalendarNotificationTrigger(dateMatching: c, repeats: true), title, body)
    }

    private static func schedule(_ center: UNUserNotificationCenter, _ id: String, _ trigger: UNNotificationTrigger, _ title: String, _ body: String,
                                 category: String? = nil) {
        let content = UNMutableNotificationContent()
        if let category { content.categoryIdentifier = category }
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: prefix + id, content: content, trigger: trigger))
    }
}

struct RemindersView: View {
    @AppStorage(Reminders.weighOn) private var weighOn = false
    @AppStorage(Reminders.weighTime) private var weighTime = 7 * 60 + 30
    @AppStorage(Reminders.lunchOn) private var lunchOn = false
    @AppStorage(Reminders.lunchTime) private var lunchTime = 14 * 60
    @AppStorage(Reminders.dinnerOn) private var dinnerOn = false
    @AppStorage(Reminders.dinnerTime) private var dinnerTime = 20 * 60 + 30
    @AppStorage(Reminders.weeklyOn) private var weeklyOn = false
    @AppStorage(Reminders.doseOn) private var doseOn = false
    @AppStorage(Reminders.doseDay) private var doseDay = 1
    @AppStorage(Reminders.doseTime) private var doseTime = 9 * 60
    @AppStorage(StepNudge.onKey) private var stepOn = false
    @AppStorage(StepNudge.timeKey) private var stepTime = 18 * 60
    @State private var denied = false

    var body: some View {
        Form {
            if denied {
                Section {
                    Text("Notifications are turned off for this app. Turn them on in the iPhone's Settings > Notifications > PR Weight and Fitness.")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                NavigationLink { NotificationTestView() } label: { IconLabel("Test notifications", "bell.badge") }
            } footer: {
                Text("Every reminder below is off until you turn it on. Check permission and send yourself a test here.")
            }
            Section {
                Toggle("Morning weigh-in", isOn: $weighOn)
                if weighOn { timePicker("Time", $weighTime) }
            } footer: { Text("Skipped if you've already weighed in that day.") }
            Section {
                Toggle("Log lunch", isOn: $lunchOn)
                if lunchOn { timePicker("Time", $lunchTime) }
                Toggle("Log dinner", isOn: $dinnerOn)
                if dinnerOn { timePicker("Time", $dinnerTime) }
            } footer: { Text("Only sent if nothing is logged for that meal yet. Press and hold the reminder to log one of your usual meals without opening the app.") }
            Section {
                Toggle("Evening step nudge", isOn: $stepOn)
                if stepOn { timePicker("From", $stepTime) }
            } footer: { Text("Once a day, if you're more than 500 steps short of your target, with how long a walk would close the gap. Needs Read from Apple Health on.") }
            Section {
                Toggle("Weekly summary (Sunday 6pm)", isOn: $weeklyOn)
            } footer: { Text("How many of your daily goals you hit that week.") }
            if AppPrefs.showMounjaro {
                Section {
                    Toggle("Weekly reminder", isOn: $doseOn)
                    if doseOn {
                        Picker("Day", selection: $doseDay) {
                            ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                        }
                        timePicker("Time", $doseTime)
                    }
                } footer: {
                    Text("For your injection day. The notification only says \"Weekly reminder\", so nothing shows on your lock screen; the suggested site is in the app.")
                }
            }
        }
        .navigationTitle("Reminders")
        .onChange(of: [weighOn, lunchOn, dinnerOn, weeklyOn, doseOn, stepOn]) { _, flags in
            Task {
                if flags.contains(true) { denied = !(await Reminders.requestPermission()) }
                await Reminders.refresh()
            }
        }
        .onChange(of: [weighTime, lunchTime, dinnerTime, doseTime, doseDay]) { _, _ in
            Task { await Reminders.refresh() }
        }
    }

    private func timePicker(_ label: String, _ minutes: Binding<Int>) -> some View {
        DatePicker(label, selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes.wrappedValue / 60, minute: minutes.wrappedValue % 60, second: 0, of: Date()) ?? Date() },
            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minutes.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
        ), displayedComponents: .hourAndMinute)
    }
}


// MARK: - Testing notifications

/// Shows whether iOS will deliver the app's notifications, what's scheduled, and sends a test.
struct NotificationTestView: View {
    @State private var settings: UNNotificationSettings?
    @State private var pending: [(title: String, next: Date?)] = []
    @State private var status: String?
    @State private var countdown = 0

    var body: some View {
        List {
            Section {
                if let s = settings {
                    LabeledContent("Permission") {
                        Text(permissionText(s.authorizationStatus))
                            .foregroundStyle(s.authorizationStatus == .authorized ? Color.brand : Color.over)
                    }
                    if s.authorizationStatus == .authorized || s.authorizationStatus == .provisional {
                        row("Alerts", s.alertSetting)
                        row("Lock Screen", s.lockScreenSetting)
                        row("Notification Centre", s.notificationCenterSetting)
                        row("Sounds", s.soundSetting)
                        LabeledContent("Banner style", value: s.alertStyle == .alert ? "Persistent" : (s.alertStyle == .banner ? "Temporary" : "None"))
                        if s.scheduledDeliverySetting == .enabled {
                            Text("Scheduled Summary is on for this app, so notifications are held back and delivered in your summary. Turn it off for PR Weight and Fitness in the iPhone's Settings > Notifications.")
                                .font(.callout).foregroundStyle(Color.over)
                        }
                    }
                    if s.authorizationStatus == .notDetermined {
                        Button("Allow notifications") {
                            Task { _ = await Reminders.requestPermission(); await load() }
                        }
                    } else if s.authorizationStatus == .denied || s.alertSetting == .disabled {
                        Button("Open the iPhone's notification settings") {
                            if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                        }
                    }
                } else {
                    ProgressView()
                }
            } header: {
                Text("Can the app notify you?")
            }

            Section {
                Button { Task { await send(after: 1) } } label: { IconLabel("Send a test now", "bell") }
                Button { Task { await send(after: 10) } } label: {
                    IconLabel(countdown > 0 ? "Arriving in \(countdown) s… lock the phone" : "Send a test in 10 seconds", "lock")
                }
                .disabled(countdown > 0)
                if let status { Text(status).font(.callout) }
            } header: {
                Text("Send a test")
            } footer: {
                Text("\"Now\" shows as a banner while the app is open. Use the 10-second test and lock the phone to see it on the Lock Screen. If nothing arrives, check Focus (Do Not Disturb, Sleep) in Control Centre: Focus can silence the app.")
            }

            Section {
                if pending.isEmpty {
                    Text("Nothing scheduled. Turn on a reminder on the previous screen.").foregroundStyle(.secondary)
                } else {
                    ForEach(Array(pending.enumerated()), id: \.offset) { _, p in
                        LabeledContent(p.title) {
                            if let d = p.next { Text(d.formatted(.dateTime.weekday(.abbreviated).hour().minute())) }
                        }
                    }
                }
            } header: {
                Text("Scheduled (\(pending.count))")
            }
        }
        .navigationTitle("Test notifications")
        .task { await load() }
        .refreshable { await load() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            Task { await load() }
        }
    }

    private func load() async {
        let c = UNUserNotificationCenter.current()
        settings = await c.notificationSettings()
        let reqs = await c.pendingNotificationRequests()
        pending = reqs.map { r in
            let next = (r.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                ?? (r.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            return (r.content.title.isEmpty ? r.identifier : r.content.title, next)
        }
        .sorted { ($0.next ?? .distantFuture) < ($1.next ?? .distantFuture) }
    }

    private func send(after seconds: TimeInterval) async {
        let c = UNUserNotificationCenter.current()
        var s = await c.notificationSettings()
        if s.authorizationStatus == .notDetermined {
            _ = await Reminders.requestPermission()
            s = await c.notificationSettings()
        }
        settings = s
        guard s.authorizationStatus == .authorized || s.authorizationStatus == .provisional else {
            status = "Notifications aren't allowed for this app, so the test can't be shown. Use the button above to turn them on."
            return
        }
        let content = UNMutableNotificationContent()
        content.title = "Test notification"
        content.body = "Notifications from PR Weight and Fitness are working."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)
        do {
            try await c.add(UNNotificationRequest(identifier: "test-" + UUID().uuidString, content: content, trigger: trigger))
            status = seconds > 1 ? "Sent. Lock the phone now." : "Sent."
            if seconds > 1 {
                countdown = Int(seconds)
                while countdown > 0 {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    countdown -= 1
                }
            }
        } catch {
            status = "iOS refused the test: \(error.localizedDescription)"
        }
    }

    private func permissionText(_ a: UNAuthorizationStatus) -> String {
        switch a {
        case .authorized: return "Allowed"
        case .denied: return "Turned off"
        case .notDetermined: return "Not asked yet"
        case .provisional: return "Quiet (provisional)"
        case .ephemeral: return "Temporary"
        @unknown default: return "Unknown"
        }
    }

    private func row(_ label: String, _ v: UNNotificationSetting) -> some View {
        LabeledContent(label) {
            Text(v == .enabled ? "On" : (v == .disabled ? "Off" : "Not available"))
                .foregroundStyle(v == .disabled ? Color.over : .secondary)
        }
    }
}
