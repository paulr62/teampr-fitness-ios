import SwiftUI
import PhotosUI

/// Settings > AI: which AI to use, whether each one is ready, and a side-by-side comparison.
struct AISettingsView: View {
    @AppStorage(AIMode.key) private var mode = AIMode.appleThenGemini.rawValue
    @State private var problems: [AIEngine: String] = [:]
    @State private var checked = false

    var body: some View {
        Form {
            Section {
                Picker("Use", selection: $mode) {
                    ForEach(AIMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline).labelsHidden()
            } header: { Text("Which AI to use") } footer: { Text(explanation) }

            Section {
                ForEach(AIEngine.allCases) { e in row(e) }
                NavigationLink { GeminiSetupView() } label: { Text(Gemini.key.isEmpty ? "Add a Gemini key" : "Change the Gemini key") }
            } header: { Text("What's ready") }

            Section {
                NavigationLink { AICompareView() } label: { IconLabel("Compare them on a meal", "arrow.left.arrow.right") }
            } footer: {
                Text("Runs the same meal through each AI so you can see how the calories differ.")
            }

            if !AppleAI.cloudApproved {
                Section {
                    Text("Apple has to approve this app before it can use the private cloud. Until then the app uses the other options above\(AppleAI.phoneSeesPhotos ? "" : ", and photos go to Gemini").")
                    Link(destination: URL(string: "https://developer.apple.com/private-cloud-compute/")!) {
                        Label("How to apply", systemImage: "safari")
                    }
                } header: { Text("Turning on the private cloud") }
            }

            Section {
                Text("**Apple on this device** works offline and nothing leaves the phone or iPad.")
                Text("**Apple private cloud** sends the request to Apple's servers. Apple says it isn't stored or seen by anyone, and there's a daily limit.")
                Text("**Google Gemini** sends the request to Google. On the free tier Google may use it to improve its products.")
            } header: { Text("Where your information goes") }
        }
        .brandedList()
        .navigationTitle("AI")
        .onAppear(perform: refresh)
    }

    private var explanation: String {
        switch AIMode(rawValue: mode) ?? .appleThenGemini {
        case .appleThenGemini:
            return "Tries Apple's private cloud first. For food, meal ideas and the coach the backup is Gemini, then this device. For weekly reviews and weight screenshots it's this device, then Gemini."
        case .appleOnly:
            return "Nothing is sent to Google. Without the private cloud, calorie estimates come from the smaller AI on this device and may be rougher. Medicine questions need the private cloud."
        case .geminiOnly:
            return "Uses your Gemini key for everything, as before."
        }
    }

    private func row(_ e: AIEngine) -> some View {
        HStack {
            Label(e.title, systemImage: e.symbol)
            Spacer()
            if checked {
                if let p = problems[e] {
                    Text(p).font(.callout).foregroundStyle(Color.brandMuted).multilineTextAlignment(.trailing)
                } else {
                    Label("Ready", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(Color.water)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func refresh() {
        var p: [AIEngine: String] = [:]
        for e in AIEngine.allCases { p[e] = AppleAI.problem(e) }
        problems = p
        checked = true
    }
}

/// The same meal through each AI that's ready, one after another.
struct AICompareView: View {
    private struct Outcome { var food: FoodResult?; var error: String?; var seconds: Double }

    @State private var text = ""
    @State private var item: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var results: [AIEngine: Outcome] = [:]
    @State private var running: AIEngine?
    @State private var note: String?

    private var engines: [AIEngine] {
        AIEngine.allCases.filter { AppleAI.isReady($0) && !($0 == .phone && photo != nil && !AppleAI.phoneSeesPhotos) && !($0 == .gemini && AIMode.current == .appleOnly) }
    }
    private var canRun: Bool { running == nil && (photo != nil || !text.trimmingCharacters(in: .whitespaces).isEmpty) }

    var body: some View {
        Form {
            Section {
                TextField("e.g. 2 slices wheaten bread with butter", text: $text, axis: .vertical).lineLimit(2...5)
                PhotosPicker(selection: $item, matching: .images) {
                    Label(photo == nil ? "Add a photo" : "Change the photo", systemImage: "photo")
                }
                if let photo {
                    Image(uiImage: photo).resizable().scaledToFit().frame(maxHeight: 160).accessibilityLabel("The meal photo")
                    Button("Remove the photo", role: .destructive) { self.photo = nil; item = nil }
                }
                Button("Compare") { compare() }.bold().disabled(!canRun)
                if let note { Text(note).foregroundStyle(Color.over) }
            } header: { Text("Meal") } footer: {
                Text("A meal you know the real figures for, such as something with a label, makes the best test. Nothing is logged, and your remembered foods aren't used.")
            }
            ForEach(AIEngine.allCases) { e in
                if running == e || results[e] != nil { Section { result(e) } header: { Text(e.title) } }
            }
        }
        .brandedList()
        .navigationTitle("Compare")
        .onChange(of: item) { _, i in
            Task {
                guard let d = try? await i?.loadTransferable(type: Data.self), let img = UIImage(data: d) else { return }
                photo = img
            }
        }
    }

    @ViewBuilder private func result(_ e: AIEngine) -> some View {
        if running == e {
            HStack { ProgressView(); Text("Working it out…").foregroundStyle(Color.brandMuted) }
        } else if let o = results[e] {
            if let food = o.food {
                LabeledContent("Total") {
                    Text("\(total(food) { $0.cals }) kcal · \(total(food) { $0.pro }) g protein · \(total(food) { $0.fib }) g fibre").bold()
                }
                ForEach(Array(food.items.enumerated()), id: \.offset) { _, it in
                    LabeledContent("\(it.name), \(Int(it.qty)) \(it.unit)",
                                   value: "\(Int(it.cals.rounded())) kcal")
                }
                if food.items.isEmpty { Text("It didn't find any food.") }
            }
            if let err = o.error { Text(err).foregroundStyle(Color.over) }
            Text("Took \(o.seconds.formatted(.number.precision(.fractionLength(1)))) seconds")
                .font(.footnote).foregroundStyle(Color.brandMuted)
        }
    }

    private func total(_ f: FoodResult, _ part: (FoodItem) -> Double) -> Int {
        Int(f.items.reduce(0) { $0 + part($1) }.rounded())
    }

    private func compare() {
        let list = engines
        results = [:]
        note = list.isEmpty ? "No AI is ready yet. Go back to see why." : nil
        let image = photo?.resizedJPEG(maxSide: 1280).map { "data:image/jpeg;base64," + $0.base64EncodedString() } ?? ""
        Task {
            for e in list {
                running = e
                let start = Date()
                do {
                    let r = try await API.call("aiTry", [e.rawValue, text, image], as: FoodResult.self)
                    results[e] = Outcome(food: r, seconds: Date().timeIntervalSince(start))
                } catch {
                    results[e] = Outcome(error: error.localizedDescription, seconds: Date().timeIntervalSince(start))
                }
            }
            running = nil
        }
    }
}
