import SwiftUI

/// Your details, in the units you like; converted to what Code.gs uses (feet/inches, lb).
struct ProfileDraft {
    var name = ""
    var sex = "Male"
    var birthday = Calendar.current.date(byAdding: .year, value: -40, to: Date())!
    var metricHeight = true
    var heightCm = ""
    var feet = ""
    var inches = ""
    var weightUnit = "kg"   // kg, st, lb
    var weight = ""
    var weightLb = ""        // pounds part when weightUnit == st
    var goal = ""
    var goalLb = ""
    var activity = 1.2
    var mounjaro = false
    var plan = PlanChoice()

    var age: Int { Calendar.current.dateComponents([.year], from: birthday, to: Date()).year ?? 0 }

    var totalInches: Double? {
        if metricHeight { return Parse.number(heightCm).map { $0 / 2.54 } }
        guard let f = Parse.number(feet) else { return nil }
        return f * 12 + (Parse.number(inches) ?? 0)
    }

    private func lbs(_ main: String, _ extra: String) -> Double? {
        guard let v = Parse.number(main) else { return nil }
        switch weightUnit {
        case "kg": return v * 2.20462
        case "st": return v * 14 + (Parse.number(extra) ?? 0)
        default: return v
        }
    }
    var weightLbs: Double? { lbs(weight, weightLb) }
    var goalLbs: Double? { goal.isEmpty ? nil : lbs(goal, goalLb) }

    var problem: String? {
        guard let h = totalInches, h > 48, h < 96 else { return "Enter your height." }
        guard let w = weightLbs, w > 70, w < 700 else { return "Enter your current weight." }
        if let g = goalLbs, g < 70 || g > 700 { return "Check your goal weight." }
        if age < 16 || age > 100 { return "Check your date of birth." }
        return nil
    }

    /// The UserProfile row Code.gs reads.
    var sheetProfile: [String: Any] {
        let h = totalInches ?? 0
        var p: [String: Any] = ["feet": floor(h / 12), "inches": round1(h - floor(h / 12) * 12), "gender": sex,
                                "activity": activity, "age": age, "deficit": 500,
                                "plan": plan.plan, "pace": plan.pace]
        if let w = weightLbs { p["weightLbs"] = round1(w); p["startWeight"] = round1(w) }
        p["goalWeight"] = goalLbs.map { round1($0) } ?? NSNull()
        return p
    }

    func saveLocalPrefs() {
        AppPrefs.name = name
        AppPrefs.showMounjaro = mounjaro
        UserDefaults.standard.set(birthday.timeIntervalSince1970, forKey: "birthday")
        UserDefaults.standard.set(sex, forKey: "sex")
        UserDefaults.standard.set(weightUnit, forKey: "weightUnit")
        if let h = totalInches { BodyFat.setHeight(round1(h * 2.54)) }
    }
}

/// The fields for your details, shared by first-launch setup and Settings.
struct ProfileFields: View {
    @Binding var d: ProfileDraft
    var showName = true

    var body: some View {
        if showName {
            Section("About you") {
                TextField("First name", text: $d.name).textContentType(.givenName)
                Picker("Sex", selection: $d.sex) { Text("Male").tag("Male"); Text("Female").tag("Female") }
                DatePicker("Date of birth", selection: $d.birthday, in: ...Date(), displayedComponents: .date)
            }
        }
        Section {
            Picker("Units", selection: $d.metricHeight) { Text("cm").tag(true); Text("ft / in").tag(false) }
                .pickerStyle(.segmented)
            if d.metricHeight {
                LabeledContent("Height") {
                    TextField("cm", text: $d.heightCm).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            } else {
                HStack {
                    Text("Height")
                    TextField("ft", text: $d.feet).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    TextField("in", text: $d.inches).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                }
            }
        } header: { Text("Height") }

        Section {
            Picker("Units", selection: $d.weightUnit) {
                Text("kg").tag("kg"); Text("st & lb").tag("st"); Text("lb").tag("lb")
            }.pickerStyle(.segmented)
            weightRow("Current weight", $d.weight, $d.weightLb)
            weightRow("Goal weight (optional)", $d.goal, $d.goalLb)
        } header: { Text("Weight") } footer: {
            Text("The app shows weights in pounds and stone, like the scale screen.")
        }

        Section {
            Picker("Activity", selection: $d.activity) {
                Text("Mostly sitting").tag(1.2)
                Text("Lightly active").tag(1.375)
                Text("Active most days").tag(1.55)
                Text("Very active").tag(1.725)
            }
        } header: { Text("Everyday activity") } footer: {
            Text("Used for your starting calorie target. After a few weeks of logging food and weight, the app learns your real burn and adjusts.")
        }
    }

    @ViewBuilder
    private func weightRow(_ label: String, _ main: Binding<String>, _ extra: Binding<String>) -> some View {
        HStack {
            Text(label)
            Spacer()
            if d.weightUnit == "st" {
                TextField("st", text: main).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 60)
                TextField("lb", text: extra).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 60)
            } else {
                TextField(d.weightUnit, text: main).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 100)
            }
        }
    }
}

/// First launch: choose where data lives, enter your details, optionally add a Gemini key.
struct OnboardingView: View {
    var onFinished: () -> Void
    @State private var step = 0
    @State private var draft = ProfileDraft()
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case 0: welcome
                case 1: details
                case 2: ai
                default: sheetSetup
                }
            }
            .brandedList()
        }
    }

    private var welcome: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    Image("Logo")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 148, height: 148)
                        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                        .shadow(color: .brandShadow, radius: 14, x: 0, y: 6)
                    (Text("PR ").foregroundStyle(.primary) + Text("Weight and Fitness").foregroundStyle(.brand))
                        .font(.system(.title2, design: .rounded).weight(.heavy))
                    Text("Track food, weight, activity and progress.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Color.brandMuted)
                }
                .frame(maxWidth: .infinity).padding(.vertical)
                .listRowBackground(Color.clear)
            }
            if LocalBackend.shared.hasUser {
                Section {
                    Button { API.mode = .phone; onFinished() } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Carry on with the data on this phone", systemImage: "arrow.uturn.forward")
                                .font(.system(.headline, design: .rounded))
                            Text("Everything you logged before is still here.").font(.callout).foregroundStyle(Color.brandMuted)
                        }
                    }
                }
            }
            Section {
                Button { step = 1 } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Start", systemImage: "iphone").font(.system(.headline, design: .rounded))
                        Text("Your data stays on this iPhone. Best for most people.").font(.callout).foregroundStyle(Color.brandMuted)
                    }
                }
                if AppPrefs.sheetModeAvailable {
                    Button { API.mode = .sheet; step = 9 } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("Use my Google Sheet", systemImage: "tablecells").font(.system(.headline, design: .rounded))
                            Text("For people who already run the Apps Script version.").font(.callout).foregroundStyle(Color.brandMuted)
                        }
                    }
                }
            }
        }
        .navigationTitle("Welcome")
    }

    private var details: some View {
        Form {
            ProfileFields(d: $draft)
            Section {
                PlanPicker(choice: $draft.plan)
            } header: { Text("Choose your plan") } footer: {
                Text("You can change plan at any time in Settings.")
            }
            Section {
                Toggle("Track Mounjaro injections", isOn: $draft.mounjaro)
            } footer: {
                Text("Adds Mounjaro under More: doses, side effects, pen costs and a report for your doctor. You can turn it on or off later in Settings.")
            }
            Section {
                if let error { Text(error).foregroundStyle(Color.fibre) }
                Button(busy ? "Setting up…" : "Continue") { create() }
                    .frame(maxWidth: .infinity)
                    .font(.system(.body, design: .rounded).weight(.bold))
                    .disabled(busy)
            }
        }
        .brandedList()
        .navigationTitle("Your details")
        .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Back") { step = 0 } } }
        .onChange(of: draft.plan.plan) { _, p in if p == "glp1" { draft.mounjaro = true } }
    }

    private var ai: some View {
        GeminiSetupView(onDone: { onFinished() })
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onFinished() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button("Skip for now, I'll do this later in Settings") { onFinished() }
                    .font(.callout).padding().frame(maxWidth: .infinity).background(.bar)
            }
    }

    private var sheetSetup: some View {
        SettingsView()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Back") { API.mode = nil; step = 0 } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { onFinished() }.disabled(!API.isConfigured) }
            }
    }

    private func create() {
        if let p = draft.problem { error = p; return }
        error = nil
        busy = true
        Task {
            do {
                API.mode = .phone
                draft.saveLocalPrefs()
                try await LocalBackend.shared.setupNewUser(draft.sheetProfile)
                busy = false
                step = 2
            } catch {
                API.mode = nil
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}

/// Edit your details later (phone-only mode).
struct ProfileEditView: View {
    @State private var draft = ProfileDraft()
    @State private var loaded = false
    @State private var status: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            ProfileFields(d: $draft)
            Section {
                if let status { Text(status).font(.callout) }
                Button("Save") { save() }
                    .font(.system(.body, design: .rounded).weight(.bold))
            }
        }
        .brandedList()
        .navigationTitle("Your details")
        .task { if !loaded { await load() } }
    }

    private func load() async {
        loaded = true
        var d = ProfileDraft()
        d.name = AppPrefs.name
        d.sex = UserDefaults.standard.string(forKey: "sex") ?? "Male"
        let b = UserDefaults.standard.double(forKey: "birthday")
        if b > 0 { d.birthday = Date(timeIntervalSince1970: b) }
        d.mounjaro = AppPrefs.showMounjaro
        d.weightUnit = UserDefaults.standard.string(forKey: "weightUnit") ?? "kg"
        if let p = try? await LocalBackend.shared.profile() {
            d.sex = p.gender.isEmpty ? d.sex : p.gender
            d.heightCm = String(format: "%.0f", p.heightCm)
            d.activity = [1.2, 1.375, 1.55, 1.725].min(by: { abs($0 - p.activity) < abs($1 - p.activity) }) ?? 1.2
            func show(_ lbs: Double?) -> (String, String) {
                guard let lbs, lbs > 0 else { return ("", "") }
                switch d.weightUnit {
                case "kg": return (String(format: "%.1f", lbs / 2.20462), "")
                case "st": return (String(Int(lbs / 14)), String(format: "%.1f", lbs - Double(Int(lbs / 14)) * 14))
                default: return (String(format: "%.1f", lbs), "")
                }
            }
            (d.weight, d.weightLb) = show(p.weightLbs)
            (d.goal, d.goalLb) = show(p.goalWeight)
        }
        draft = d
    }

    private func save() {
        if let p = draft.problem { status = p; return }
        draft.saveLocalPrefs()
        var p = draft.sheetProfile
        p.removeValue(forKey: "startWeight")
        p.removeValue(forKey: "deficit")
        p.removeValue(forKey: "plan")   // plan is changed in Settings
        p.removeValue(forKey: "pace")
        p.removeValue(forKey: "weightLbs") // weight comes from weigh-ins once you have them
        Task {
            do {
                try await LocalBackend.shared.saveProfile(p)
                status = "Saved. Targets recalculated."
            } catch {
                status = "\(error.localizedDescription)"
            }
        }
    }
}
