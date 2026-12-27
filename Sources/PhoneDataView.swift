import SwiftUI
import UniformTypeIdentifiers

/// Phone-only mode: back up, restore, bring in a Google Sheet, or start again.
struct PhoneDataView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var doc: BackupDocument?
    @State private var importing = false
    @State private var importKind = Kind.backup
    @State private var pending: Data?
    @State private var confirmReplace = false
    @State private var confirmErase = false
    @State private var status: String?
    @State private var busy = false
    @State private var encryptedPending: Data?
    @State private var passphrase = ""
    @AppStorage("lastPhoneBackup") private var lastBackup: Double = 0

    enum Kind { case backup, workbook }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { backup() } label: { Label("Back up now", systemImage: "square.and.arrow.up") }
                        .disabled(busy)
                    LabeledContent("Last backup", value: lastBackup > 0
                        ? Date(timeIntervalSince1970: lastBackup).formatted(.dateTime.day().month(.abbreviated).year().hour().minute())
                        : "Never")
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Saves everything (food diary, weigh-ins, health, recipes, favourites, Mounjaro, body fat calibration) as one file. Choose iCloud Drive in the save screen so it's safe if you lose your phone. Do this every week or two.")
                }

                AutoBackupSection()

                BackupEncryptionSection()

                Section {
                    Button { importKind = .backup; importing = true } label: {
                        Label("Restore from a backup", systemImage: "arrow.counterclockwise")
                    }
                    Button { importKind = .workbook; importing = true } label: {
                        Label("Bring in a Google Sheet (.xlsx)", systemImage: "tablecells")
                    }
                } header: {
                    Text("Restore")
                } footer: {
                    Text("Both replace everything on this phone. For a Google Sheet from the Apps Script version: in Google Sheets choose File > Download > Microsoft Excel (.xlsx), save it to Files, then pick it here.")
                }

                if let status { Section { Text(status).font(.callout) } }

                Section {
                    Button("Erase all data on this phone", role: .destructive) { confirmErase = true }
                }
            }
            .navigationTitle("Data on this phone")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileExporter(isPresented: $exporting, document: doc, contentType: .json,
                          defaultFilename: "PR Weight and Fitness backup \(Parse.isoString(Date()))") { result in
                if case .success = result {
                    lastBackup = Date().timeIntervalSince1970
                    status = "Backup saved."
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: importKind == .backup ? [.json] : [UTType(filenameExtension: "xlsx") ?? .data]) { result in
                guard case .success(let url) = result else { return }
                let ok = url.startAccessingSecurityScopedResource()
                defer { if ok { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    if importKind == .backup && BackupCrypto.isEncrypted(data) {
                        // Try this phone's key first; ask for the passphrase only if it doesn't fit.
                        if let plain = try? BackupCrypto.open(data) {
                            pending = plain
                            confirmReplace = true
                        } else {
                            passphrase = ""
                            encryptedPending = data
                        }
                        return
                    }
                    pending = importKind == .backup ? data : try PhoneStoreImport.fromWorkbook(WorkbookReader.xlsx(data))
                    confirmReplace = true
                } catch {
                    status = "\(error.localizedDescription)"
                }
            }
            .alert("Encrypted backup", isPresented: Binding(get: { encryptedPending != nil }, set: { if !$0 { encryptedPending = nil } })) {
                SecureField("Passphrase", text: $passphrase)
                Button("Open") { unlock() }
                Button("Cancel", role: .cancel) { encryptedPending = nil }
            } message: {
                Text("Enter the passphrase this backup was saved with.")
            }
            .confirmationDialog("Replace everything on this phone?", isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { replace() }
            } message: {
                Text("What's on the phone now is overwritten. Back up first if you might want it.")
            }
            .confirmationDialog("Erase all data?", isPresented: $confirmErase, titleVisibility: .visible) {
                Button("Erase", role: .destructive) { erase() }
            } message: {
                Text("This deletes your diary, weigh-ins and everything else on this phone and can't be undone. You'll go back to the welcome screen.")
            }
        }
    }

    private func backup() {
        busy = true
        Task {
            defer { busy = false }
            do {
                doc = BackupDocument(data: try BackupCrypto.sealIfOn(try await FullBackup.export()))
                exporting = true
            } catch {
                status = "\(error.localizedDescription)"
            }
        }
    }

    private func unlock() {
        guard let data = encryptedPending else { return }
        let pass = passphrase
        encryptedPending = nil
        passphrase = ""
        busy = true
        Task {
            defer { busy = false }
            do {
                pending = try await Task.detached { try BackupCrypto.open(data, passphrase: pass) }.value
                confirmReplace = true
            } catch {
                status = "\(error.localizedDescription)"
            }
        }
    }

    private func replace() {
        guard let pending else { return }
        Task {
            do {
                if importKind == .backup { try await FullBackup.restore(pending) }
                else { try await LocalBackend.shared.replaceStore(pending) }
                status = "Done. Pull down on Today to refresh."
            } catch {
                status = "\(error.localizedDescription)"
            }
        }
    }

    private func erase() {
        Task {
            await LocalBackend.shared.eraseAll()
            API.mode = nil
            UserDefaults.standard.set(false, forKey: "onboardingDone")
            dismiss()
        }
    }
}

/// Turns a downloaded Google Sheet into the phone store, cell for cell.
enum PhoneStoreImport {
    static func fromWorkbook(_ book: Workbook) throws -> Data {
        guard book["UserProfile"] != nil, book["DailyLog"] != nil else {
            throw ImportError.unreadable("it doesn't look like MyFitnessApp_Database (no UserProfile or DailyLog tab)")
        }
        var sheets: [String: [[Any]]] = [:]
        for (name, rows) in book {
            let header = (rows.first ?? []).map { $0.lowercased() }
            sheets[name] = rows.enumerated().map { r, row in
                row.enumerated().map { c, text -> Any in
                    if r == 0 { return text }
                    return convert(text, header: c < header.count ? header[c] : "")
                }
            }
        }
        let order = ["UserProfile", "DailyLog", "WeightHistory", "HealthMetrics", "SavedMeals", "Favourites",
                     "FoodMemory", "Workouts", "Mounjaro", "SideEffects", "MounjaroPens", "MealPlan"]
        let names = order.filter { sheets[$0] != nil } + sheets.keys.filter { !order.contains($0) }.sorted()
        let store: [String: Any] = ["sheets": sheets, "order": names, "meta": [:], "format": "pr-fitness-phone-store", "version": 1]
        return try JSONSerialization.data(withJSONObject: store)
    }

    /// Excel keeps dates as day counts from 30 Dec 1899 and times as fractions of a day.
    private static func convert(_ text: String, header: String) -> Any {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return "" }
        guard let n = Double(t) else { return t }
        let dateLike = header == "date" || header.contains("date") || ["updated", "added", "created", "start"].contains(header)
        if dateLike && n > 20000 && n < 80000 {
            var comps = DateComponents(year: 1899, month: 12, day: 30)
            comps.day! += Int(n.rounded(.down))
            let secs = Int(((n - n.rounded(.down)) * 86400).rounded())
            comps.hour = secs / 3600; comps.minute = (secs % 3600) / 60; comps.second = secs % 60
            let d = Calendar.current.date(from: comps) ?? Date()
            return ["$d": d.timeIntervalSince1970 * 1000]
        }
        if (header == "time" || header == "start") && n >= 0 && n < 1 {
            let mins = Int((n * 1440).rounded())
            return String(format: "%02d:%02d", mins / 60, mins % 60)
        }
        return n
    }
}
