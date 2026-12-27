import SwiftUI
import UIKit

// MARK: - Shapes returned by Plans.js

struct GuidedPlanSummary: Decodable, Identifiable {
    let id: String
    let title: String
    let summary: String
    let weeks: Int
    let perWeek: Int
    let kind: String
    let level: String
}

struct GuidedPlan: Decodable {
    let id: String
    let schedule: [GuidedWeek]
}

struct GuidedWeek: Decodable, Identifiable {
    let week: Int
    let sessions: [GuidedSession]
    var id: Int { week }
}

struct GuidedItem: Decodable {
    let exercise: String?
    let sets: Int?
    let reps: Int?
    let label: String?
    let minutes: Double?
    let effort: String?
}

struct GuidedSession: Decodable {
    let week: Int?
    let n: Int
    let title: String
    let items: [GuidedItem]
    let done: Bool?
    let iso: String?

    var totalMinutes: Double { items.reduce(0) { $0 + ($1.minutes ?? 0) } }
}

struct GuidedActivePlan: Decodable {
    let id: String
    let title: String
    let kind: String
    let week: Int
    let weeks: Int
    let finished: Bool
    let todaySession: GuidedSession?
    let nextSession: GuidedSession?
    let done: Int
    let total: Int
    let sessionsThisWeek: [GuidedSession]
    let upcoming: [GuidedSession]
}

// MARK: - Calls

@MainActor
enum GuidedPlanStore {
    /// The active plan's id, "" when there is none and "?" before the first check.
    static let idKey = "guidedPlanId"
    private static let cacheKey = "activePlan"

    static var cached: GuidedActivePlan? {
        API.cached(cacheKey, as: GuidedActivePlan?.self) ?? nil
    }

    static func load() async throws -> GuidedActivePlan? {
        try await fetch("getActivePlan", [Parse.isoString(Date())])
    }

    static func start(_ id: String) async throws -> GuidedActivePlan? {
        try await fetch("startPlan", [id])
    }

    static func stop() async throws -> GuidedActivePlan? {
        try await API.run("stopPlan")
        return try await load()
    }

    static func mark(_ session: GuidedSession, week: Int, done: Bool) async throws -> GuidedActivePlan? {
        try await fetch("markPlanSession", [week, session.n, done])
    }

    private static func fetch(_ fn: String, _ args: [Any]) async throws -> GuidedActivePlan? {
        let active = try await API.callCaching(cacheKey, fn, args, as: GuidedActivePlan?.self)
        UserDefaults.standard.set(active?.id ?? "", forKey: idKey)
        await PlanReminders.refresh(active: active)
        return active
    }
}

// MARK: - Wording

enum GuidedFormat {
    /// 25 -> "25 min", 1.5 -> "1 min 30 s".
    static func minutes(_ value: Double) -> String {
        let seconds = Int((value * 60).rounded())
        if seconds % 60 == 0 { return "\(seconds / 60) min" }
        return "\(seconds / 60) min \(seconds % 60) s"
    }

    static func effort(_ effort: String?) -> String {
        switch effort {
        case "easy": return "Easy"
        case "brisk": return "Brisk"
        case "run": return "Run"
        case "walk": return "Walk"
        default: return ""
        }
    }

    static func weekday(_ iso: String?) -> String {
        guard let iso, let date = Parse.isoDate(iso) else { return "" }
        return date.formatted(.dateTime.weekday(.wide))
    }

    static func symbol(kind: String) -> String {
        switch kind {
        case "strength": return "dumbbell"
        case "running": return "figure.run"
        default: return "figure.walk"
        }
    }
}

// MARK: - Shared pieces

struct GuidedItemRow: View {
    let item: GuidedItem

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(item.exercise ?? item.label ?? "")
                .font(.subheadline)
            Spacer(minLength: 12)
            Text(detail)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.brandMuted)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if let sets = item.sets, let reps = item.reps {
            // Plank and Dead bug count reps as seconds.
            let held = item.exercise == "Plank" || item.exercise == "Dead bug"
            return held ? "\(sets) × \(reps) s" : "\(sets) × \(reps)"
        }
        let time = GuidedFormat.minutes(item.minutes ?? 0)
        let effort = GuidedFormat.effort(item.effort)
        return effort.isEmpty ? time : "\(time) · \(effort)"
    }
}

struct GuidedItemList: View {
    let items: [GuidedItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                GuidedItemRow(item: item)
            }
        }
    }
}

/// Today's session with a "Mark done" button, or a rest day and what comes next.
struct GuidedTodayContent: View {
    let active: GuidedActivePlan
    let busy: Bool
    let onMark: (GuidedSession, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let session = active.todaySession {
                today(session)
            } else if active.finished {
                Text("Plan finished")
                    .font(.system(.headline, design: .rounded))
                Text("You ticked off \(active.done) of \(active.total) sessions. Start another when you're ready.")
                    .font(.subheadline)
                    .foregroundStyle(Color.brandMuted)
            } else {
                rest
            }
        }
    }

    @ViewBuilder private func today(_ session: GuidedSession) -> some View {
        Text(session.title)
            .font(.system(.headline, design: .rounded))
        GuidedItemList(items: session.items)
        if session.done == true {
            HStack {
                Label("Done", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.brand)
                Spacer()
                Button("Undo") { onMark(session, false) }
                    .buttonStyle(.borderless)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(busy)
            }
        } else {
            Button { onMark(session, true) } label: {
                Text("Mark done")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onBrand)
            .controlSize(.large)
            .disabled(busy)
        }
    }

    @ViewBuilder private var rest: some View {
        Text("Rest day")
            .font(.system(.headline, design: .rounded))
        if let next = active.nextSession {
            Text("Next: \(next.title), \(GuidedFormat.weekday(next.iso))")
                .font(.subheadline)
                .foregroundStyle(Color.brandMuted)
        }
    }
}

// MARK: - Card for Today

/// Place directly inside a List: it brings its own Section, and shows nothing
/// when no plan is active.
struct ActivePlanCard: View {
    @AppStorage(GuidedPlanStore.idKey) private var planId = "?"
    @State private var active: GuidedActivePlan?
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        if !planId.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    content
                }
                .task(id: planId) { await load() }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                    Task { await load() }
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let active {
            Label("\(active.title) · week \(active.week) of \(active.weeks)",
                  systemImage: GuidedFormat.symbol(kind: active.kind))
                .font(.caption)
                .foregroundStyle(Color.brandMuted)
            GuidedTodayContent(active: active, busy: busy) { session, done in
                Task { await mark(session, done: done) }
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(Color.over)
            }
        } else {
            Color.clear.frame(height: 0)
        }
    }

    private func load() async {
        if active == nil { active = GuidedPlanStore.cached }
        do {
            active = try await GuidedPlanStore.load()
            error = nil
        } catch {
            // Keep what was last saved; the next appearance tries again.
        }
    }

    private func mark(_ session: GuidedSession, done: Bool) async {
        guard let week = session.week ?? active?.week else { return }
        busy = true
        defer { busy = false }
        do {
            active = try await GuidedPlanStore.mark(session, week: week, done: done)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Plans home

struct PlansHomeView: View {
    @State private var plans: [GuidedPlanSummary] = []
    @State private var active: GuidedActivePlan?
    @State private var busy = false
    @State private var confirmStop = false
    @State private var error: String?

    var body: some View {
        List {
            if let error {
                Section {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Color.over)
                }
            }
            if let active {
                progressSection(active)
                todaySection(active)
                weekSection(active)
                stopSection
            }
            plansSection
        }
        .brandedList()
        .navigationTitle("Plans")
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("Stop this plan?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop plan", role: .destructive) { Task { await stop() } }
        } message: {
            Text("Its ticks are cleared. Your workouts and strength sets are kept.")
        }
    }

    private func progressSection(_ plan: GuidedActivePlan) -> some View {
        Section {
            HStack(spacing: 16) {
                GuidedProgressRing(done: plan.done, total: plan.total)
                VStack(alignment: .leading, spacing: 4) {
                    Text(plan.title)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Text("Week \(plan.week) of \(plan.weeks)")
                        .foregroundStyle(Color.brandMuted)
                    Text("\(plan.done) of \(plan.total) sessions done")
                        .font(.subheadline)
                        .foregroundStyle(Color.brandMuted)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private func todaySection(_ plan: GuidedActivePlan) -> some View {
        Section("Today") {
            GuidedTodayContent(active: plan, busy: busy) { session, done in
                Task { await mark(session, done: done) }
            }
        }
    }

    private func weekSection(_ plan: GuidedActivePlan) -> some View {
        Section {
            ForEach(plan.sessionsThisWeek, id: \.n) { session in
                GuidedWeekRow(session: session, busy: busy) {
                    Task { await mark(session, done: session.done != true) }
                }
            }
        } header: {
            Text("This week")
        } footer: {
            Text("Sessions tick themselves from your strength sets or your walking and running workouts. If notifications are allowed, you get a reminder at 6pm on session days.")
        }
    }

    private var stopSection: some View {
        Section {
            Button("Stop plan", role: .destructive) { confirmStop = true }
                .disabled(busy)
        }
    }

    private var plansSection: some View {
        Section(active == nil ? "Choose a plan" : "All plans") {
            ForEach(plans) { plan in
                NavigationLink {
                    GuidedPlanDetailView(plan: plan, activeTitle: active?.title) { active = $0 }
                } label: {
                    GuidedPlanRow(plan: plan, isActive: plan.id == active?.id)
                }
            }
            if plans.isEmpty && error == nil { ProgressView() }
        }
    }

    private func load() async {
        do {
            plans = try await API.call("getPlans", as: [GuidedPlanSummary].self)
            active = try await GuidedPlanStore.load()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func mark(_ session: GuidedSession, done: Bool) async {
        guard let week = session.week ?? active?.week else { return }
        busy = true
        defer { busy = false }
        do {
            active = try await GuidedPlanStore.mark(session, week: week, done: done)
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func stop() async {
        busy = true
        defer { busy = false }
        do {
            active = try await GuidedPlanStore.stop()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct GuidedPlanRow: View {
    let plan: GuidedPlanSummary
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            IconLabel(plan.title, GuidedFormat.symbol(kind: plan.kind))
            Text(plan.summary)
                .font(.subheadline)
                .foregroundStyle(Color.brandMuted)
            Text("\(plan.level) · \(plan.weeks) weeks · \(plan.perWeek) a week")
                .font(.caption)
                .foregroundStyle(Color.brandMuted)
            if isActive {
                Label("Current plan", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Color.brand)
            }
        }
        .padding(.vertical, 2)
    }
}

struct GuidedProgressRing: View {
    let done: Int
    let total: Int
    @ScaledMetric private var size: CGFloat = 76

    private var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    var body: some View {
        ZStack {
            Circle().stroke(Color.brandLine, lineWidth: 8)
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(Color.brand, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int((fraction * 100).rounded()))%")
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .minimumScaleFactor(0.6)
                .padding(10)
        }
        .frame(width: min(size, 120), height: min(size, 120))
        .accessibilityHidden(true)
    }
}

/// One session in the current week: a tick button, and a link to what's in it.
struct GuidedWeekRow: View {
    let session: GuidedSession
    let busy: Bool
    let onToggle: () -> Void

    private var isDone: Bool { session.done == true }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onToggle) {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(isDone ? Color.brand : Color.brandMuted)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(busy)
            .accessibilityLabel(isDone ? "\(session.title), done. Mark as not done" : "Mark \(session.title) as done")

            NavigationLink {
                GuidedSessionView(session: session)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title)
                    Text(GuidedFormat.weekday(session.iso))
                        .font(.caption)
                        .foregroundStyle(Color.brandMuted)
                }
            }
        }
    }
}

struct GuidedSessionView: View {
    let session: GuidedSession

    var body: some View {
        List {
            Section(session.title) {
                ForEach(Array(session.items.enumerated()), id: \.offset) { _, item in
                    GuidedItemRow(item: item)
                }
            }
        }
        .brandedList()
        .navigationTitle(GuidedFormat.weekday(session.iso))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - One plan, week by week

struct GuidedPlanDetailView: View {
    let plan: GuidedPlanSummary
    let activeTitle: String?
    let onStarted: (GuidedActivePlan?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var full: GuidedPlan?
    @State private var busy = false
    @State private var confirmReplace = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Text(plan.summary)
                Text("\(plan.level) · \(plan.weeks) weeks · \(plan.perWeek) a week")
                    .font(.subheadline)
                    .foregroundStyle(Color.brandMuted)
            }
            startSection
            scheduleSection
        }
        .brandedList()
        .navigationTitle(plan.title)
        .task { await load() }
        .confirmationDialog("Replace your current plan?", isPresented: $confirmReplace, titleVisibility: .visible) {
            Button("Start \(plan.title)", role: .destructive) { Task { await start() } }
        } message: {
            Text("This replaces \(activeTitle ?? "your current plan") and clears its ticks.")
        }
    }

    private var startSection: some View {
        Section {
            Button {
                if activeTitle == nil { Task { await start() } } else { confirmReplace = true }
            } label: {
                Text("Start this plan")
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .foregroundStyle(Color.onBrand)
            .controlSize(.large)
            .disabled(busy)
            if let error {
                Text(error).foregroundStyle(Color.over)
            }
        } footer: {
            Text("Week 1 starts today. Stop if anything hurts, and check with a professional first if you're unsure about exercising.")
        }
    }

    private var scheduleSection: some View {
        Section("Week by week") {
            if let full {
                ForEach(full.schedule) { week in
                    GuidedWeekDisclosure(week: week)
                }
            } else if error == nil {
                ProgressView()
            }
        }
    }

    private func load() async {
        do {
            full = try await API.call("getPlan", [plan.id], as: GuidedPlan.self)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func start() async {
        busy = true
        defer { busy = false }
        do {
            let active = try await GuidedPlanStore.start(plan.id)
            onStarted(active)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

struct GuidedWeekDisclosure: View {
    let week: GuidedWeek

    var body: some View {
        DisclosureGroup("Week \(week.week)") {
            ForEach(week.sessions, id: \.n) { session in
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(session.n). \(session.title)")
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    GuidedItemList(items: session.items)
                }
                .padding(.vertical, 4)
            }
        }
    }
}
