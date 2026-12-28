import SwiftUI

/// The Gemini API key for phone-only mode, kept in the iPhone's keychain.
/// (In Google Sheet mode the key lives in Apps Script's script properties instead.)
enum Gemini {
    /// In-memory copy of the keychain item; safe from any thread (views and the JavaScript host).
    private static let cache = Keychain.Cached("geminiKey")

    static var key: String {
        get { cache.value }
        set { cache.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    /// Call once at launch: loads the Gemini key and the Sheet API token off the main thread,
    /// so later reads on the main thread come from memory.
    static func preload() async {
        await Task.detached(priority: .userInitiated) {
            _ = Gemini.key
            _ = API.token
        }.value
    }

    /// Asks Google which models the key can use: a quick, free check that the key works.
    static func test(_ key: String) async -> String {
        guard !key.isEmpty, let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=5") else {
            return "Paste your key first."
        }
        var req = URLRequest(url: url)
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        req.timeoutInterval = 30
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 { return "Key works. Food photos, descriptions, the coach and meal plans are ready." }
            let msg = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }?["message"] as? String
            if code == 400 || code == 403 { return "Google didn't accept that key. Check you copied all of it (it starts with AIza). \(msg ?? "")" }
            return "Error \(code). \(msg ?? "")"
        } catch {
            return "Couldn't reach Google: \(error.localizedDescription)"
        }
    }
}

/// Step-by-step instructions for getting a free Gemini key, plus somewhere to paste it.
struct GeminiSetupView: View {
    @State private var key = Gemini.key
    @State private var status: String?
    @State private var testing = false
    var onDone: (() -> Void)?

    var body: some View {
        Form {
            Section {
                if AppleAI.isReady(.phone) {
                    Text("This device can use Apple's own AI, so this step is optional. Google's Gemini is the backup, and estimates food better than the AI on the device alone. It needs your own free key, which takes about 3 minutes and a Google account (a Gmail address).")
                } else {
                    Text("The AI features (log food from a photo or a description, Ask my coach, What can I eat?, meal plans, importing recipes) use Google's Gemini on this device. You need your own free key. It takes about 3 minutes and needs a Google account (a Gmail address).")
                }
            }

            Section("1. Get the key") {
                step(1, "Tap the button below. It opens Google AI Studio in Safari.")
                Link(destination: URL(string: "https://aistudio.google.com/apikey")!) {
                    Label("Open aistudio.google.com/apikey", systemImage: "safari")
                }
                step(2, "Sign in with your Google account. If it asks, accept the terms (tick the box and tap Continue).")
                step(3, "Tap **Create API key** (top right, or in the middle of the page the first time).")
                step(4, "If it asks you to choose a project, pick the one it suggests, or tap **Create API key in new project**.")
                step(5, "Your key appears: a long code starting with **AIza**. Tap the copy icon next to it.")
                step(6, "Come back to this app (swipe up from the bottom of the screen and pick PR Weight and Fitness).")
            }

            Section {
                SecureField("Paste the key here (AIza…)", text: $key)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                HStack {
                    Button {
                        if let s = UIPasteboard.general.string { key = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                    } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Save and test") { save() }
                        .buttonStyle(.borderedProminent)
                        .foregroundStyle(Color.onBrand)
                        .disabled(testing || key.isEmpty)
                }
                if let status { Text(status).font(.callout) }
            } header: {
                Text("2. Paste it here")
            } footer: {
                Text("The key is stored only in this iPhone's keychain. It's never sent anywhere except to Google.")
            }

            Section("Good to know") {
                Text("**It's free.** No card is needed, and Google won't charge you unless you turn on billing yourself in AI Studio. Don't turn billing on.")
                Text("**Daily allowance.** Google's free tier is small for its main Flash model (about 20 requests a day at the end of 2026) and much bigger for Flash-Lite (about 500 a day). When the main model's allowance runs out, the app moves to Flash-Lite automatically, so you can keep logging. Allowances reset at 8am UK time (midnight in California). You can see yours in AI Studio under Rate limit.")
                Text("**Busy times.** If you see \"quota\" or \"overloaded\", wait a minute and try again.")
                Text("**Privacy.** On the free tier Google may use what you send (food photos and descriptions) to improve its products. Don't put anything private in food notes.")
                Text("**Lost or leaked key?** In AI Studio, open API keys, delete the old key, create a new one and paste it here.")
            }

            if !Gemini.key.isEmpty {
                Section {
                    Button("Remove the key from this phone", role: .destructive) {
                        Gemini.key = ""; key = ""; status = "Key removed."
                    }
                }
            }
        }
        .navigationTitle("Gemini AI key")
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.callout.weight(.bold)).foregroundStyle(.black)
                .frame(width: 22, height: 22).background(Circle().fill(Color.brand))
            Text(text).font(.callout)
        }
    }

    private func save() {
        testing = true
        status = "Testing…"
        Task {
            let result = await Gemini.test(key)
            if result.hasPrefix("Key works") {
                Gemini.key = key
                onDone?()
            }
            status = result
            testing = false
        }
    }
}
