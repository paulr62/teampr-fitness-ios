import SwiftUI
import UniformTypeIdentifiers
import BackgroundTasks
import SwiftData

/// Phone-only mode: a backup file once a day, written to a folder you choose
/// (normally in iCloud Drive). Runs when the app goes into the background and,
/// when iOS allows it, overnight. Keeps the newest 14 files.
enum AutoBackup {
    static let taskID = "uk.teampr.fitness.backup"
    static let enabledKey = "autoBackupOn"
    private static let folderKey = "autoBackupFolder"
    private static let lastKey = "lastPhoneBackup"
    private static let prefix = "PR Weight and Fitness backup "
    static let keep = 14

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    static var folderName: String? {
        guard let url = resolveFolder() else { return nil }
        return url.lastPathComponent
    }

    /// Remembers the folder the user picked, so the app can write there later.
    static func setFolder(_ url: URL) throws {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: folderKey)
    }

    private static func resolveFolder() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: folderKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: folderKey)
        }
        return url
    }

    /// Backs up if it's switched on and the last backup is more than 20 hours old.
    @discardableResult
    static func runIfDue(force: Bool = false) async -> String? {
        guard API.mode == .phone, enabled || force else { return nil }
        let last = UserDefaults.standard.double(forKey: lastKey)
        if !force && last > 0 && Date().timeIntervalSince1970 - last < 20 * 3600 { return nil }
        guard let folder = resolveFolder() else { return "Choose a folder for automatic backups." }
        do {
            let data = try BackupCrypto.sealIfOn(try await FullBackup.export())
            let ok = folder.startAccessingSecurityScopedResource()
            defer { if ok { folder.stopAccessingSecurityScopedResource() } }
            let file = folder.appendingPathComponent(prefix + Parse.isoString(Date()) + ".json")
            var coordError: NSError?
            var writeError: Error?
            NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordError) { url in
                do { try data.write(to: url, options: .atomic) } catch { writeError = error }
            }
            if let e = coordError ?? writeError { throw e }
            prune(folder)
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
            return "Backed up to \(folder.lastPathComponent)."
        } catch {
            return "Automatic backup failed: \(error.localizedDescription)"
        }
    }

    // MARK: Checking a backup

    struct CheckResult {
        struct Row: Identifiable { let name: String; let inBackup: Int; let onPhone: Int; var id: String { name } }
        let fileName: String
        let modified: Date?
        let bytes: Int
        let count: Int          // automatic backups in the folder
        let rows: [Row]
        let pairsInBackup: Int
        let pairsOnPhone: Int
        let encrypted: Bool
        let problems: [String]
        var ok: Bool { problems.isEmpty }
    }

    /// Opens the newest automatic backup and checks it would restore: it reads, it's a phone
    /// backup, and it holds about as much as the phone does. Changes nothing.
    @MainActor
    static func checkLatest() async throws -> CheckResult {
        guard let folder = resolveFolder() else { throw APIError.unreadable("Choose a folder for automatic backups first.") }
        let ok = folder.startAccessingSecurityScopedResource()
        defer { if ok { folder.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let files = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        guard let newest = files.first else { throw APIError.unreadable("There are no automatic backups in \(folder.lastPathComponent) yet.") }

        // A coordinated read downloads the file from iCloud first if it isn't on the phone.
        let url = newest
        let data: Data = try await Task.detached { () throws -> Data in
            try AutoBackup.coordinatedRead(url)
        }.value
        let values = try? newest.resourceValues(forKeys: [.contentModificationDateKey])

        var problems: [String] = []
        let encrypted = BackupCrypto.isEncrypted(data)
        var plain: Data? = data
        if encrypted {
            // Only with the key on this phone; the check never asks for the passphrase.
            plain = try? BackupCrypto.open(data)
            if plain == nil {
                problems.append("This backup is encrypted with a different passphrase from the one set on this phone, so its contents can't be checked here.")
            }
        }
        let backup = plain.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        let sheets = backup?["sheets"] as? [String: Any]
        if plain != nil && backup == nil { problems.append("The file isn't readable JSON. It may be damaged or still syncing.") }
        else if backup != nil && sheets == nil { problems.append("The file doesn't look like a PR Weight and Fitness backup.") }

        let live = (try? JSONSerialization.jsonObject(with: try await LocalBackend.shared.exportStore())) as? [String: Any]
        let liveSheets = live?["sheets"] as? [String: Any] ?? [:]
        func rows(_ s: [String: Any], _ name: String) -> Int { max(0, ((s[name] as? [Any])?.count ?? 0) - 1) }
        let names: [(String, String)] = [("WeightHistory", "Weigh-ins"), ("DailyLog", "Food diary entries"),
                                         ("HealthMetrics", "Health days"), ("Water", "Water entries"),
                                         ("Workouts", "Workouts"), ("SavedMeals", "Saved meals")]
        var out: [CheckResult.Row] = []
        for (key, label) in names {
            let b = sheets.map { rows($0, key) } ?? 0, p = rows(liveSheets, key)
            if b == 0 && p == 0 { continue }
            out.append(.init(name: label, inBackup: b, onPhone: p))
            // Anything added since the backup is expected; a backup with far less than the phone isn't.
            if sheets != nil, p >= 10, Double(b) < Double(p) * 0.8 {
                problems.append("\(label): the backup has \(b), the phone has \(p).")
            }
        }
        let ctx = AppData.container.mainContext
        let pairsPhone = ((try? ctx.fetch(FetchDescriptor<CalibrationPair>())) ?? []).count
        let pairsBackup = (backup?["calibration"] as? [Any])?.count ?? 0
        let age = Date().timeIntervalSince(values?.contentModificationDate ?? .distantPast)
        if age > 3 * 86400 { problems.append("The newest backup is \(Int(age / 86400)) days old.") }
        return CheckResult(fileName: newest.lastPathComponent, modified: values?.contentModificationDate, bytes: data.count,
                           count: files.count, rows: out, pairsInBackup: pairsBackup, pairsOnPhone: pairsPhone,
                           encrypted: encrypted, problems: problems)
    }

    nonisolated static func coordinatedRead(_ url: URL) throws -> Data {
        var data: Data?
        var readError: Error?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            do { data = try Data(contentsOf: u) } catch { readError = error }
        }
        if let e = coordError ?? readError { throw e }
        guard let data else { throw APIError.unreadable("The backup couldn't be read.") }
        return data
    }

    /// Deletes all but the newest `keep` automatic backups (only files this app named).
    private static func prune(_ folder: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        let ours = files.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
        for old in ours.dropFirst(keep) { try? fm.removeItem(at: old) }
    }

    /// Asks iOS to wake the app overnight for a backup. iOS decides the exact time.
    static func scheduleNightly() {
        guard enabled else { return }
        let req = BGAppRefreshTaskRequest(identifier: taskID)
        var c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        c.hour = 2
        let twoAM = Calendar.current.date(from: c) ?? Date()
        req.earliestBeginDate = twoAM > Date() ? twoAM : Calendar.current.date(byAdding: .day, value: 1, to: twoAM)
        try? BGTaskScheduler.shared.submit(req)
    }
}

/// Settings for automatic backups, shown on the Data on this phone screen.
struct AutoBackupSection: View {
    @AppStorage(AutoBackup.enabledKey) private var enabled = false
    @AppStorage("lastPhoneBackup") private var lastBackup: Double = 0
    @State private var picking = false
    @State private var folder = AutoBackup.folderName
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        Section {
            Toggle("Back up every day", isOn: $enabled)
                .onChange(of: enabled) { _, on in
                    if on && folder == nil { picking = true }
                    if on { AutoBackup.scheduleNightly() }
                }
            if enabled {
                LabeledContent("Folder", value: folder ?? "Not chosen")
                Button(folder == nil ? "Choose folder…" : "Change folder…") { picking = true }
                Button {
                    busy = true
                    Task { status = await AutoBackup.runIfDue(force: true); busy = false }
                } label: {
                    HStack { Text("Back up to this folder now"); if busy { Spacer(); ProgressView() } }
                }
                .disabled(busy || folder == nil)
            }
            if let status { Text(status).font(.callout) }
            if enabled {
                LabeledContent("Last backup") {
                    if lastBackup > 0 {
                        let d = Date(timeIntervalSince1970: lastBackup)
                        Text(d, format: .relative(presentation: .named))
                            .foregroundStyle(Date().timeIntervalSince(d) > 2 * 86400 ? Color.over : .secondary)
                    } else {
                        Text("Not yet").foregroundStyle(Color.over)
                    }
                }
                if folder != nil {
                    NavigationLink { BackupCheckView() } label: { IconLabel("Check the latest backup", "checkmark.shield") }
                }
            }
        } header: {
            Text("Automatic backup")
        } footer: {
            Text("Choose a folder in iCloud Drive, e.g. iCloud Drive > PR Fitness Backups (tap the folder icon with a + to make one). A backup is saved once a day, when you leave the app or overnight, and the newest \(AutoBackup.keep) are kept. To restore after a new phone or reinstall, use Restore from a backup and pick the newest file.")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let url):
                do {
                    try AutoBackup.setFolder(url)
                    folder = AutoBackup.folderName
                    busy = true
                    Task { status = await AutoBackup.runIfDue(force: true); busy = false }
                } catch { status = "\(error.localizedDescription)" }
            case .failure:
                if folder == nil { enabled = false }
            }
        }
    }
}


/// Reads the newest automatic backup and shows what's in it, compared with the phone.
struct BackupCheckView: View {
    @State private var result: AutoBackup.CheckResult?
    @State private var error: String?

    var body: some View {
        List {
            if let r = result {
                Section {
                    IconLabel(r.ok ? "This backup looks good" : "Something needs a look",
                              r.ok ? "checkmark.shield" : "exclamationmark.triangle",
                              tint: r.ok ? Color.brand : Color.over)
                        .font(.headline)
                    ForEach(r.problems, id: \.self) { Text($0).font(.callout) }
                    if r.ok {
                        Text("It opened, it's a complete phone backup, and it holds about the same as the phone. Restoring from it would bring all of this back.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                Section("File") {
                    LabeledContent("Name", value: r.fileName)
                    if let m = r.modified { LabeledContent("Saved", value: m.formatted(date: .abbreviated, time: .shortened)) }
                    LabeledContent("Size", value: ByteCountFormatter.string(fromByteCount: Int64(r.bytes), countStyle: .file))
                    LabeledContent("Backups in the folder", value: "\(r.count)")
                    LabeledContent("Encrypted", value: r.encrypted ? "Yes" : "No")
                }
                Section {
                    ForEach(r.rows) { row in
                        LabeledContent(row.name) {
                            Text("\(row.inBackup.formatted()) · \(row.onPhone.formatted())").monospacedDigit()
                        }
                    }
                    LabeledContent("Body fat calibration pairs") {
                        Text("\(r.pairsInBackup) · \(r.pairsOnPhone)").monospacedDigit()
                    }
                } header: {
                    Text("In the backup · on the phone")
                } footer: {
                    Text("The phone can have a few more than the backup: anything added since it was saved goes into tonight's backup.")
                }
            } else if let error {
                Section {
                    IconLabel("Couldn't check the backup", "exclamationmark.triangle", tint: Color.over)
                    Text(error).font(.callout)
                }
            } else {
                HStack { ProgressView(); Text("Opening the newest backup…").foregroundStyle(.secondary) }
            }
            Section {
                Text("This only reads the backup. Nothing on the phone is changed.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Backup check")
        .task {
            do { result = try await AutoBackup.checkLatest() }
            catch { self.error = error.localizedDescription }
        }
    }
}


// MARK: - Encryption settings

/// Turn passphrase encryption of backup files on or off, or change the passphrase.
struct BackupEncryptionSection: View {
    @State private var on = BackupCrypto.isOn
    @State private var settingUp = false
    @State private var confirmOff = false

    var body: some View {
        Section {
            if on {
                IconLabel("Backups are encrypted", "lock.fill", tint: .brand)
                Button("Change passphrase…") { settingUp = true }
                Button("Stop encrypting backups", role: .destructive) { confirmOff = true }
            } else {
                Button { settingUp = true } label: { IconLabel("Encrypt backups with a passphrase…", "lock") }
            }
        } header: {
            Text("Encryption")
        } footer: {
            Text(on
                 ? "New backups, automatic and manual, are locked with your passphrase. This phone keeps the key, so nightly backups need nothing from you; restoring on another phone asks for the passphrase. Older backups saved before you turned this on stay unencrypted until they're replaced."
                 : "Lock backup files with a passphrase so nobody who gets hold of them can read your data. If you forget the passphrase, encrypted backups can't be opened by anyone, including you.")
        }
        .sheet(isPresented: $settingUp, onDismiss: { on = BackupCrypto.isOn }) {
            PassphraseSetupView(changing: on)
        }
        .confirmationDialog("Stop encrypting backups?", isPresented: $confirmOff, titleVisibility: .visible) {
            Button("Stop encrypting", role: .destructive) { BackupCrypto.disable(); on = BackupCrypto.isOn }
        } message: {
            Text("New backups will be saved unencrypted. Backups already encrypted still need the passphrase to open, so keep a note of it.")
        }
    }
}

/// Choose a passphrase, twice, and confirm you understand it can't be recovered.
struct PassphraseSetupView: View {
    var changing: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var first = ""
    @State private var second = ""
    @State private var understood = false
    @State private var busy = false
    @State private var error: String?

    private var problem: String? {
        if first.count < BackupCrypto.minimumLength { return "At least \(BackupCrypto.minimumLength) characters. A few unrelated words work well." }
        if second != first { return "The two passphrases don't match." }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField("Passphrase", text: $first)
                        .textContentType(.newPassword)
                    SecureField("Type it again", text: $second)
                        .textContentType(.newPassword)
                } footer: {
                    if let problem, !first.isEmpty { Text(problem) }
                }
                Section {
                    Toggle("I understand that if I forget this passphrase, encrypted backups can't be opened by anyone, including me.", isOn: $understood)
                } footer: {
                    Text("Keep it somewhere safe, such as your password manager. The app never stores the passphrase itself.")
                }
                if let error { Section { Text(error).foregroundStyle(Color.over) } }
            }
            .brandedList()
            .navigationTitle(changing ? "Change passphrase" : "Encrypt backups")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(busy ? "Saving…" : "Save") { save() }
                        .disabled(busy || problem != nil || !understood)
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func save() {
        busy = true
        error = nil
        let pass = first
        Task {
            do {
                try await Task.detached { try BackupCrypto.enable(passphrase: pass) }.value
                busy = false
                dismiss()
            } catch {
                self.error = error.localizedDescription
                busy = false
            }
        }
    }
}
