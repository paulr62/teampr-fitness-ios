import SwiftUI
import UniformTypeIdentifiers
import BackgroundTasks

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
            let data = try await LocalBackend.shared.exportStore()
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
            return "✅ Backed up to \(folder.lastPathComponent)."
        } catch {
            return "❌ Automatic backup failed: \(error.localizedDescription)"
        }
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
                } catch { status = "❌ \(error.localizedDescription)" }
            case .failure:
                if folder == nil { enabled = false }
            }
        }
    }
}
