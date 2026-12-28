import SwiftUI

struct SettingsView: View {
    @State private var url = API.url
    @State private var token = API.token
    @State private var status: String?
    @State private var server: ServerSettings?
    @State private var goal = ""
    @State private var deficit = ""
    @State private var exerciseMode = "sedentary"
    @State private var exercisePct = 100.0
    @State private var plan = PlanChoice(plan: "", pace: "moderate")
    @State private var steps = ""
    @State private var water = ""
    @State private var stepGoalMode = "fixed"
    @State private var stepGoalMax = ""
    @State private var defaultWater = 2500.0
    @AppStorage(Units.key) private var weightUnit = "all"
    @AppStorage(AIMode.key) private var aiMode = AIMode.appleThenGemini.rawValue
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("hideWeightInNotifications") private var hideWeight = false
    @State private var busy = false
    @AppStorage(AppPrefs.showMounjaroKey) private var showMounjaro = AppPrefs.showMounjaro
    @AppStorage("onboardingDone") private var onboarded = true
    @State private var confirmSwitch = false

    var body: some View {
        Form {
            if API.mode == .phone {
                Section("You") {
                    NavigationLink { ProfileEditView() } label: { IconLabel("Your details", "person.crop.circle") }
                }
            }
            if API.mode == .sheet {
            Section {
                TextField("https://script.google.com/macros/s/…/exec", text: $url, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("API token", text: $token)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Save and test") { saveConnection() }.disabled(busy)
                if let status { Text(status).font(.callout) }
            } header: {
                Text("Google Sheet connection")
            } footer: {
                Text("The URL is your web app's /exec address, the same one your health Shortcut uses. The token comes from running createApiToken() in the Apps Script editor. The token is stored in the iPhone's keychain.")
            }
            }

            if server != nil {
                Section {
                    PlanPicker(choice: $plan)
                } header: { Text("Your plan") } footer: {
                    Text("Changing plan recalculates your calorie, protein and fibre targets straight away. Press Save targets below.")
                }
                Section("Targets") {
                    HStack {
                        Text(plan.plan == "maintain" ? "Weight to maintain" : "Goal weight")
                        TextField("lb", text: $goal).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if plan.plan.isEmpty {
                        HStack {
                            Text("Daily deficit")
                            TextField("kcal", text: $deficit).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                    HStack {
                        Text("Daily steps")
                        TextField("8000", text: $steps).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Step target", selection: $stepGoalMode) {
                        Text("Fixed").tag("fixed")
                        Text("Grow each week").tag("grow")
                    }
                    if stepGoalMode == "grow" {
                        HStack {
                            Text("Grow up to")
                            TextField("12000", text: $stepGoalMax).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                    HStack {
                        Text("Water (ml)")
                        TextField("\(Int(defaultWater))", text: $water).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Exercise calories", selection: $exerciseMode) {
                        Text("Sofa-day base + all activity").tag("sedentary")
                        Text("Only above a usual day").tag("above")
                        Text("Off").tag("off")
                    }
                    if exerciseMode != "off" {
                        VStack(alignment: .leading) {
                            Text("Add back \(Int(exercisePct))% of active calories")
                            Slider(value: $exercisePct, in: 0...100, step: 5)
                        }
                    }
                    Button("Save targets") { saveTargets() }.disabled(busy)
                }
            }
            Section("AI") {
                if API.mode == .phone {
                    NavigationLink { AISettingsView() } label: { LabeledContent("AI", value: (AIMode(rawValue: aiMode) ?? .appleThenGemini).title) }
                } else {
                    LabeledContent("Gemini key", value: (server?.geminiConfigured ?? false) ? "Set in Apps Script" : "Missing")
                }
                if let m = server?.geminiModel { LabeledContent("Gemini model", value: m) }
            }
            Section {
                Picker("Show weights in", selection: $weightUnit) {
                    ForEach(WeightUnit.allCases) { Text($0.label).tag($0.rawValue) }
                }
            } header: { Text("Units") }
            Section {
                Picker("Appearance", selection: $appearance) {
                    Text("Match iPhone").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
            } header: { Text("Appearance") } footer: {
                Text("Match iPhone follows the phone's light or dark setting.")
            }
            Section {
                Toggle("Hide weight in notifications", isOn: $hideWeight)
            } header: { Text("Privacy") } footer: {
                Text("Weigh-ins saved in the background show only \"Weigh-in saved\" on the Lock Screen.")
            }
            HealthSyncSettings()
            Section {
                Toggle("Mounjaro", isOn: $showMounjaro)
            } header: { Text("Features") } footer: {
                Text("Shows Mounjaro under More: doses, side effects, pen costs and a report for your doctor. Turning it off only hides it; nothing is deleted.")
            }
            Section {
                LabeledContent("Your data is kept", value: API.mode == .phone ? "On this iPhone" : "In your Google Sheet")
                if AppPrefs.sheetModeAvailable || API.mode == .sheet {
                    Button("Change where data is kept…") { confirmSwitch = true }
                }
            } footer: {
                Text(API.mode == .phone ? "Back up regularly from More > Data on this phone, so you can restore if you lose or replace your iPhone." : "")
            }
        }
        .brandedList()
        .confirmationDialog("Change where data is kept?", isPresented: $confirmSwitch, titleVisibility: .visible) {
            Button("Change") { API.mode = nil; onboarded = false }
        } message: {
            Text("You'll go back to the welcome screen. Nothing is deleted: data on this phone stays, and switching back shows it again.")
        }
        .navigationTitle("Settings")
        .task { if API.isConfigured { await load() } }
    }

    private func saveConnection() {
        API.url = url
        API.token = token
        status = "Testing…"
        Task { await load() }
    }

    private func load() async {
        busy = true
        defer { busy = false }
        do {
            let s = try await API.call("getSettings", as: ServerSettings.self)
            apply(s)
            status = "Connected to your Google Sheet."
        } catch {
            status = "\(error.localizedDescription)"
        }
    }

    private func apply(_ s: ServerSettings) {
        server = s
        goal = s.goalWeight.map { String(format: "%g", $0) } ?? ""
        deficit = s.deficit.map { String(Int($0)) } ?? "500"
        exerciseMode = s.exerciseMode ?? "sedentary"
        exercisePct = s.exercisePct ?? 100
        plan = PlanChoice(plan: s.plan ?? "", pace: s.pace ?? "moderate")
        steps = s.stepTarget.map { String(Int($0)) } ?? ""
        stepGoalMode = s.stepGoalMode ?? "fixed"
        stepGoalMax = s.stepGoalMax.map { String(Int($0)) } ?? ""
        water = s.waterTarget.map { String(Int($0)) } ?? ""
        defaultWater = s.defaultWater ?? 2500
    }

    private func saveTargets() {
        busy = true
        let body: [String: Any] = ["goalWeight": goal, "deficit": deficit, "exerciseMode": exerciseMode,
                                   "exercisePct": exercisePct, "plan": plan.plan, "pace": plan.pace,
                                   "stepTarget": steps, "stepGoalMode": stepGoalMode, "stepGoalMax": stepGoalMax,
                                   "waterTarget": water]
        Task {
            defer { busy = false }
            do {
                let s = try await API.call("saveSettings", [body], as: ServerSettings.self)
                apply(s)
                status = "Targets saved and recalculated."
            } catch {
                status = "\(error.localizedDescription)"
            }
        }
    }
}

/// Everything that isn't a main tab.
struct MoreView: View {
    @State private var sheet: Sheet?
    @AppStorage(AppPrefs.showMounjaroKey) private var showMounjaro = AppPrefs.showMounjaro
    enum Sheet: String, Identifiable { case data, health, lab, coach; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            List {
                Section("Get fit and learn") {
                    NavigationLink { StrengthHomeView() } label: { IconLabel("Strength log", "dumbbell.fill") }
                    NavigationLink { PlansHomeView() } label: { IconLabel("Guided plans", "calendar.badge.checkmark") }
                    NavigationLink { RoutinesView() } label: { IconLabel("Stretch and mobility", "figure.flexibility") }
                    NavigationLink { WorkoutPlanView() } label: { IconLabel("Workouts", "dumbbell") }
                    NavigationLink { LearnView() } label: { IconLabel("Learn", "graduationcap") }
                    Button { sheet = .coach } label: { IconLabel("Ask my coach", "bubble.left.and.text.bubble.right") }
                }
                if showMounjaro {
                    Section("Health") {
                        NavigationLink { MounjaroTab(embedded: true) } label: { IconLabel("Mounjaro", "syringe") }
                    }
                }
                Section("App") {
                NavigationLink { SettingsView() } label: { IconLabel("Settings", "gearshape") }
                NavigationLink { RemindersView() } label: { IconLabel("Reminders", "bell") }
                Button { UserDefaults.standard.set(false, forKey: "tourDone") } label: { IconLabel("Show the tour again", "questionmark.circle") }
                Button { sheet = .data } label: { IconLabel("Data on this phone", "externaldrive") }
                Button { sheet = .health } label: { IconLabel("HealthKit check", "heart.text.square") }
                Button { sheet = .lab } label: { IconLabel("Scale lab", "waveform.path.ecg") }
                }
            }
            .brandedList()
            .navigationTitle("More")
            .sheet(item: $sheet) { s in
                switch s {
                case .data:
                    if API.mode == .phone { PhoneDataView() } else { DataView() }
                case .health: HealthCheckView()
                case .lab: NavigationStack { ScaleLabView().navigationTitle("Scale lab") }
                case .coach:
                    ChatView(title: "Ask my coach",
                             intro: "Ask about your eating, weight, activity or sleep. Answers use your last 4–12 weeks of data.", job: "askCoach") { q, history in
                        try await API.call("askCoach", [q, history, Parse.isoString(Date())], as: String.self)
                    }
                }
            }
        }
    }
}
