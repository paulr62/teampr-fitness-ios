import SwiftUI
import WatchConnectivity
import WidgetKit

enum W {
    static let lime = Color(red: 232 / 255, green: 139 / 255, blue: 110 / 255)
    static let water = Color(red: 102 / 255, green: 196 / 255, blue: 200 / 255)
}

private func n(_ v: Double) -> String { Int(v.rounded()).formatted() }

@main
struct PRWatchApp: App {
    @StateObject private var model = WatchModel()

    var body: some Scene {
        WindowGroup {
            NavigationStack { WatchHome() }
                .environmentObject(model)
                .tint(W.lime)
        }
    }
}

// MARK: - Model

/// Today's numbers from the iPhone, and the requests the watch sends back.
final class WatchModel: NSObject, ObservableObject, WCSessionDelegate {
    @Published var s: WidgetSnapshot?
    @Published var status: String?
    @Published var busy = false
    @Published var recipes: [WatchFood] = []
    @Published var recents: [WatchFood] = []
    @Published var listsLoaded = false
    private let savedKey = "watchSnapshot"

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: savedKey) { s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) }
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    /// Today's figures; after midnight, the same targets with nothing logged yet.
    var today: WidgetSnapshot? {
        guard let s else { return nil }
        let iso = SharedStore.isoDate()
        return s.iso == iso ? s : s.newDay(iso)
    }

    func refresh() { send(["refresh": true], pending: nil) }

    func addWater(_ ml: Int) {
        if var t = today { t.waterMl += Double(ml); store(t) }
        send(["addWater": ml, "iso": SharedStore.isoDate()], pending: "Water will be added when your iPhone is nearby.")
    }

    func logWeight(_ lbs: Double) {
        let v = (lbs * 10).rounded() / 10
        if var t = today { t.weight = v; store(t) }
        send(["weight": v, "iso": SharedStore.isoDate()], pending: "Weigh-in will be saved when your iPhone is nearby.")
    }

    func loadLists() {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            status = "Your iPhone isn't nearby, so recipes can't load. You can still say what you ate."
            return
        }
        session.sendMessage(["list": true], replyHandler: { reply in
            func foods(_ key: String) -> [WatchFood] {
                ((reply[key] as? [[String: Any]]) ?? []).compactMap { d in
                    guard let n = d["name"] as? String else { return nil }
                    return WatchFood(name: n, cals: (d["cals"] as? Double) ?? Double((d["cals"] as? Int) ?? 0), dict: d)
                }
            }
            DispatchQueue.main.async {
                self.recipes = foods("recipes")
                self.recents = foods("recents")
                self.listsLoaded = true
            }
        }, errorHandler: { e in DispatchQueue.main.async { self.status = e.localizedDescription } })
    }

    func logItem(_ f: WatchFood, meal: String) {
        if var t = today { t.eaten += f.cals; store(t) }
        send(["logItem": f.dict, "meal": meal, "iso": SharedStore.isoDate()], pending: "\(f.name) will be logged when your iPhone is nearby.")
    }

    func logText(_ text: String, meal: String) {
        send(["logText": text, "meal": meal, "iso": SharedStore.isoDate()], pending: "That will be logged when your iPhone is nearby.")
    }

    private func send(_ msg: [String: Any], pending: String?) {
        let session = WCSession.default
        guard session.activationState == .activated else { status = "Open the app on your iPhone."; return }
        if session.isReachable {
            DispatchQueue.main.async { self.busy = true }
            session.sendMessage(msg, replyHandler: { reply in
                DispatchQueue.main.async {
                    self.busy = false
                    if let zones = reply["zones"] as? [String: Any] { WatchZoneInputs.save(zones) }
                    if let data = reply["snapshot"] as? Data, let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) {
                        self.store(s)
                        self.status = nil
                    } else if let e = reply["error"] as? String {
                        self.status = e
                    }
                }
            }, errorHandler: { _ in
                DispatchQueue.main.async { self.busy = false }
                if msg["refresh"] == nil { session.transferUserInfo(msg) }
                DispatchQueue.main.async { self.status = pending }
            })
        } else {
            if msg["refresh"] == nil { session.transferUserInfo(msg) }
            status = pending ?? "Your iPhone isn't nearby. Showing the last figures."
        }
    }

    private func store(_ s: WidgetSnapshot) {
        self.s = s
        if let data = try? JSONEncoder().encode(s) { UserDefaults.standard.set(data, forKey: savedKey) }
        SharedStore.save(s)                         // for the watch face complications
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: WCSessionDelegate

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        apply(session.receivedApplicationContext)
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        apply(context)
    }

    private func apply(_ context: [String: Any]) {
        if let zones = context["zones"] as? [String: Any] { WatchZoneInputs.save(zones) }
        guard let data = context["snapshot"] as? Data, let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return }
        DispatchQueue.main.async { self.store(s) }
    }
}

// MARK: - Screens

struct WatchHome: View {
    @EnvironmentObject private var m: WatchModel

    var body: some View {
        ScrollView {
            if let s = m.today {
                VStack(spacing: 10) {
                    ring(s)
                    row("Protein", "\(n(s.protein))/\(n(s.proteinTarget)) g", s.proteinTarget > 0 ? s.protein / s.proteinTarget : 0, Color(red: 125 / 255, green: 174 / 255, blue: 224 / 255))
                    row("Fibre", "\(n(s.fibre))/\(n(s.fibreTarget)) g", s.fibreTarget > 0 ? s.fibre / s.fibreTarget : 0, Color(red: 229 / 255, green: 176 / 255, blue: 92 / 255))
                    row("Steps", n(s.steps), s.stepTarget > 0 ? s.steps / s.stepTarget : 0, Color(red: 182 / 255, green: 156 / 255, blue: 224 / 255))
                    row("Water", String(format: "%.1f / %.1f L", s.waterMl / 1000, s.waterTarget / 1000),
                        s.waterTarget > 0 ? s.waterMl / s.waterTarget : 0, W.water)
                    HStack {
                        Button("+250") { m.addWater(250) }.tint(W.water)
                        Button("+500") { m.addWater(500) }.tint(W.water)
                    }
                    if let banked = s.weekBanked, let todayBank = s.weekTodayWithBank, abs(banked) > 50 {
                        Text(banked > 0 ? "Saved \(n(banked)) this week · today could be \(n(todayBank))"
                                        : "\(n(-banked)) over this week · aim for \(n(todayBank)) today")
                            .font(.caption2).foregroundStyle(banked > 0 ? W.lime : .orange).multilineTextAlignment(.center)
                    }
                    NavigationLink { WatchLogFood() } label: {
                        Label("Log food", systemImage: "fork.knife")
                    }
                    NavigationLink { WeightEntry() } label: {
                        Label("Log weight", systemImage: "scalemass")
                    }
                    TrainingLinks()
                    if let st = m.status { Text(st).font(.footnote).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Text("Updated \(s.updated.formatted(date: .omitted, time: .shortened))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "iphone").font(.title2)
                    Text("Open PR Weight and Fitness on your iPhone to see today here.")
                        .font(.footnote).multilineTextAlignment(.center)
                    if let st = m.status { Text(st).font(.footnote).foregroundStyle(.orange) }
                    TrainingLinks()
                }
                .padding(.top, 20)
            }
        }
        .navigationTitle("Today")
        .onAppear { m.refresh() }
    }

    private func ring(_ s: WidgetSnapshot) -> some View {
        let over = s.left < 0
        return ZStack {
            Circle().stroke(Color.white.opacity(0.15), lineWidth: 10)
            Circle()
                .trim(from: 0, to: min(1, s.target > 0 ? s.eaten / s.target : 0))
                .stroke(over ? Color(red: 236 / 255, green: 122 / 255, blue: 122 / 255) : W.lime, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(n(abs(s.left))).font(.system(size: 26, weight: .bold, design: .rounded))
                Text(over ? "kcal over" : "kcal left").font(.caption2).foregroundStyle(over ? .red : .secondary)
            }
        }
        .frame(width: 110, height: 110)
        .overlay(alignment: .topTrailing) { if m.busy { ProgressView().scaleEffect(0.6) } }
    }

    private func row(_ label: String, _ value: String, _ p: Double, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.caption2.weight(.semibold)).monospacedDigit()
            }
            ProgressView(value: min(1, max(0, p))).tint(c)
        }
    }
}

/// Workout and timer screens. They work before the iPhone has sent anything.
private struct TrainingLinks: View {
    var body: some View {
        NavigationLink { WorkoutStart() } label: {
            Label("Workout", systemImage: "figure.run")
        }
        NavigationLink { WatchStrength() } label: {
            Label("Strength", systemImage: "figure.strengthtraining.traditional")
        }
        NavigationLink { WatchIntervals() } label: {
            Label("Interval timer", systemImage: "timer")
        }
    }
}

struct WeightEntry: View {
    @EnvironmentObject private var m: WatchModel
    @Environment(\.dismiss) private var dismiss
    @State private var lbs = 200.0
    @State private var kg = false

    var body: some View {
        VStack(spacing: 8) {
            Text(kg ? String(format: "%.1f kg", lbs / 2.20462) : String(format: "%.1f lb", lbs))
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .monospacedDigit()
                .focusable()
                .digitalCrownRotation($lbs, from: 50, through: 700, by: kg ? 0.22046 : 0.1,
                                      sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            Text("Turn the Digital Crown").font(.caption2).foregroundStyle(.secondary)
            Toggle("kg", isOn: $kg).font(.caption)
            Button("Save") {
                m.logWeight(lbs)
                dismiss()
            }
            .tint(W.lime)
        }
        .navigationTitle("Weight")
        .onAppear { if let w = m.today?.weight { lbs = w } }
    }
}

// MARK: - Log food

struct WatchFood: Identifiable {
    let id = UUID()
    let name: String
    let cals: Double
    let dict: [String: Any]
}

private let watchMeals = ["Breakfast", "Lunch", "Dinner", "Snacks"]
private func mealNow() -> String {
    switch Calendar.current.component(.hour, from: Date()) {
    case ..<11: return "Breakfast"
    case 11..<15: return "Lunch"
    case 17..<22: return "Dinner"
    default: return "Snacks"
    }
}

struct WatchLogFood: View {
    @EnvironmentObject private var m: WatchModel
    @Environment(\.dismiss) private var dismiss
    @State private var meal = mealNow()
    @State private var text = ""

    var body: some View {
        List {
            Picker("Meal", selection: $meal) { ForEach(watchMeals, id: \.self) { Text($0) } }
            Section {
                TextField("Say what you ate", text: $text)
                Button("Log it") {
                    m.logText(text, meal: meal)
                    dismiss()
                }
                .disabled(text.trimmingCharacters(in: .whitespaces).count < 2)
            } footer: { Text("e.g. two eggs and toast. The AI works out the calories.") }
            if !m.recipes.isEmpty {
                Section("Recipes") { ForEach(m.recipes) { f in row(f) } }
            }
            if !m.recents.isEmpty {
                Section("Recent") { ForEach(m.recents) { f in row(f) } }
            }
            if !m.listsLoaded { HStack { ProgressView(); Text("Loading…").font(.caption2) } }
        }
        .navigationTitle("Log food")
        .onAppear { if !m.listsLoaded { m.loadLists() } }
    }

    private func row(_ f: WatchFood) -> some View {
        Button {
            m.logItem(f, meal: meal)
            dismiss()
        } label: {
            HStack {
                Text(f.name).lineLimit(2)
                Spacer()
                Text(n(f.cals)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
