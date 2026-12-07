import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Data tab: import from the Google Sheet, back up, restore.
struct DataView: View {
    @Environment(\.modelContext) private var ctx

    @Query private var foods: [FoodEntry]
    @Query private var weights: [WeighIn]
    @Query private var health: [HealthDay]
    @Query private var doses: [Dose]
    @Query private var workouts: [Workout]

    @State private var importing = false
    @State private var importKind: ImportKind = .sheet
    @State private var confirmReplace = false
    @State private var pendingURL: URL?
    @State private var summary: ImportSummary?
    @State private var errorText: String?
    @State private var exporting = false
    @State private var backupDoc: BackupDocument?
    @State private var busy = false

    enum ImportKind { case sheet, backup }

    private var backupName: String { "TeamPR backup \(Parse.isoString(Date()))" }

    var body: some View {
        NavigationStack {
            List {
                Section("On this phone") {
                    LabeledContent("Food diary entries", value: "\(foods.count)")
                    LabeledContent("Weigh-ins", value: "\(weights.count)")
                    if let last = weights.max(by: { $0.iso < $1.iso }) {
                        LabeledContent("Latest weigh-in", value: "\(String(format: "%.1f", last.lbs)) lb on \(last.iso)")
                    }
                    LabeledContent("Health days", value: "\(health.count)")
                    LabeledContent("Workouts", value: "\(workouts.count)")
                    LabeledContent("Mounjaro doses", value: "\(doses.count)")
                }

                Section {
                    Button {
                        importKind = .sheet
                        importing = true
                    } label: {
                        Label("Import from Google Sheet (.xlsx)", systemImage: "tablecells")
                    }
                } header: {
                    Text("Move your history across")
                } footer: {
                    Text("In Google Sheets, open MyFitnessApp_Database and choose File > Download > Microsoft Excel (.xlsx). Save it to Files, then pick it here. Importing replaces everything currently on the phone; your Google Sheet isn't changed.")
                }

                Section {
                    Button {
                        makeBackup()
                    } label: {
                        Label("Back up now", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        importKind = .backup
                        importing = true
                    } label: {
                        Label("Restore from a backup", systemImage: "clock.arrow.circlepath")
                    }
                } header: {
                    Text("Backups")
                } footer: {
                    Text("Your data only lives on this phone until iCloud sync arrives with the developer account. Save a backup to Files or Google Drive regularly. Restoring replaces everything on the phone.")
                }

                if let summary {
                    Section("Last import") {
                        ForEach(summary.counts.indices, id: \.self) { i in
                            LabeledContent(summary.counts[i].0, value: "\(summary.counts[i].1)")
                        }
                        ForEach(summary.warnings, id: \.self) { w in
                            Label(w, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        }
                    }
                }

                if let errorText {
                    Section {
                        Label(errorText, systemImage: "xmark.octagon").foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Your data")
            .overlay { if busy { ProgressView().controlSize(.large) } }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: importKind == .sheet
                              ? [UTType(filenameExtension: "xlsx") ?? .data]
                              : [.json]) { result in
                switch result {
                case .success(let url):
                    pendingURL = url
                    confirmReplace = true
                case .failure(let e):
                    errorText = e.localizedDescription
                }
            }
            .confirmationDialog("Replace everything on this phone with this file?",
                                isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace", role: .destructive) { runImport() }
                Button("Cancel", role: .cancel) { pendingURL = nil }
            }
            .fileExporter(isPresented: $exporting, document: backupDoc,
                          contentType: .json, defaultFilename: backupName) { result in
                if case .failure(let e) = result { errorText = e.localizedDescription }
            }
        }
    }

    private func runImport() {
        guard let url = pendingURL else { return }
        pendingURL = nil
        errorText = nil
        busy = true
        defer { busy = false }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let book = importKind == .sheet ? try WorkbookReader.xlsx(data) : try Backup.decode(data)
            summary = try SheetImporter.importAll(book, into: ctx)
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func makeBackup() {
        errorText = nil
        do {
            backupDoc = BackupDocument(data: try Backup.encode(ctx))
            exporting = true
        } catch {
            errorText = "Backup failed: \(error.localizedDescription)"
        }
    }
}
