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
    @State private var busy = false
    @AppStorage(AppPrefs.showMounjaroKey) private var showMounjaro = AppPrefs.showMounjaro
    @AppStorage("onboardingDone") private var onboarded = true
    @State private var confirmSwitch = false

    var body: some View {
        Form {
            if API.mode == .phone {
                Section("You") {
                    NavigationLink { ProfileEditView() } label: { Label("Your details", systemImage: "person.crop.circle") }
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
                Section("Targets") {
                    HStack {
                        Text("Goal weight")
                        TextField("lb", text: $goal).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    HStack {
                        Text("Daily deficit")
                        TextField("kcal", text: $deficit).keyboardType(.numberPad).multilineTextAlignment(.trailing)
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
                    NavigationLink { GeminiSetupView() } label: {
                        LabeledContent("Gemini key", value: Gemini.key.isEmpty ? "Not set up" : "Set")
                    }
                } else {
                    LabeledContent("Gemini key", value: (server?.geminiConfigured ?? false) ? "Set in Apps Script" : "Missing")
                }
                if let m = server?.geminiModel { LabeledContent("Model", value: m) }
            }
            Section {
                Toggle("Mounjaro tab", isOn: $showMounjaro)
            } header: { Text("Features") } footer: {
                Text("Doses, side effects, pen costs and a report for your doctor. Turning it off only hides the tab; nothing is deleted.")
            }
            Section {
                LabeledContent("Your data is kept", value: API.mode == .phone ? "On this iPhone" : "In your Google Sheet")
                Button("Change where data is kept…") { confirmSwitch = true }
            } footer: {
                Text(API.mode == .phone ? "Back up regularly from More > Data on this phone, so you can restore if you lose or replace your iPhone." : "")
            }
        }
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
            status = "✅ Connected to your Google Sheet."
        } catch {
            status = "❌ \(error.localizedDescription)"
        }
    }

    private func apply(_ s: ServerSettings) {
        server = s
        goal = s.goalWeight.map { String(format: "%g", $0) } ?? ""
        deficit = s.deficit.map { String(Int($0)) } ?? "500"
        exerciseMode = s.exerciseMode ?? "sedentary"
        exercisePct = s.exercisePct ?? 100
    }

    private func saveTargets() {
        busy = true
        let body: [String: Any] = ["goalWeight": goal, "deficit": deficit, "exerciseMode": exerciseMode,
                                   "exercisePct": exercisePct]
        Task {
            defer { busy = false }
            do {
                let s = try await API.call("saveSettings", [body], as: ServerSettings.self)
                apply(s)
                status = "✅ Targets saved and recalculated."
            } catch {
                status = "❌ \(error.localizedDescription)"
            }
        }
    }
}

/// Everything that isn't a main tab.
struct MoreView: View {
    @State private var sheet: Sheet?
    enum Sheet: String, Identifiable { case data, health, lab, coach; var id: String { rawValue } }

    var body: some View {
        NavigationStack {
            List {
                Section("Food") {
                    Button { sheet = .coach } label: { Label("Ask my coach", systemImage: "bubble.left.and.text.bubble.right") }
                    NavigationLink { SuggestView() } label: { Label("What can I eat?", systemImage: "fork.knife") }
                    NavigationLink { MealPlanView() } label: { Label("Meal plan & shopping list", systemImage: "cart") }
                    NavigationLink { RecipeImportView() } label: { Label("Import a recipe", systemImage: "link") }
                    NavigationLink { SavedMealsView() } label: { Label("Saved meals", systemImage: "takeoutbag.and.cup.and.straw") }
                    NavigationLink { FoodListsView() } label: { Label("Favourites & remembered foods", systemImage: "star") }
                }
                Section("App") {
                NavigationLink { SettingsView() } label: { Label("Settings", systemImage: "gearshape") }
                Button { sheet = .data } label: { Label("Data on this phone", systemImage: "externaldrive") }
                Button { sheet = .health } label: { Label("HealthKit check", systemImage: "heart.text.square") }
                Button { sheet = .lab } label: { Label("Scale lab", systemImage: "waveform.path.ecg") }
                }
            }
            .navigationTitle("More")
            .sheet(item: $sheet) { s in
                switch s {
                case .data:
                    if API.mode == .phone { PhoneDataView() } else { DataView() }
                case .health: HealthCheckView()
                case .lab: NavigationStack { ScaleLabView().navigationTitle("Scale lab") }
                case .coach:
                    ChatView(title: "Ask my coach",
                             intro: "Ask about your eating, weight, activity or sleep. Answers use your last 4–12 weeks of data.") { q, history in
                        try await API.call("askCoach", [q, history, Parse.isoString(Date())], as: String.self)
                    }
                }
            }
        }
    }
}
