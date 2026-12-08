import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// Data tab: import from the Google Sheet, back up, restore.
struct DataView: View {
    @Environment(\.modelContext) private var ctx

    @Query private var foods: [FoodEntry]
    @Query private var weights: [WeighIn]
    @Query(sort: \HealthDay.iso, order: .reverse) private var health: [HealthDay]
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

    private var backupName: String { "PR Weight and Fitness backup \(Parse.isoString(Date()))" }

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
                    if let latest = health.max(by: { $0.updated < $1.updated }) {
                        LabeledContent("Last received", value: latest.updated.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                    } else {
                        Text("Nothing received from Shortcuts yet.").foregroundStyle(.secondary)
                    }
                    ForEach(health.prefix(7)) { d in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.iso).font(.subheadline.bold())
                            Text(healthLine(d)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Apple Health, via Shortcuts")
                } footer: {
                    Text("In your daily health Shortcut, add the action \"Send health data to PR Weight and Fitness\" and give it the same Dictionary you send to the web app. You can keep the web-app step too while you switch over.")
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

    private func healthLine(_ d: HealthDay) -> String {
        var p: [String] = []
        if let v = d.steps { p.append("\(Int(v)) steps") }
        if let v = d.activeEnergy { p.append("\(Int(v)) kcal active") }
        if let v = d.sleepHours { p.append(String(format: "%.1f h sleep", v)) }
        if let v = d.restingHR { p.append("RHR \(Int(v))") }
        if let v = d.hrv { p.append("HRV \(Int(v))") }
        if let v = d.bodyFat { p.append(String(format: "%.1f%% fat", v)) }
        return p.isEmpty ? "no values" : p.joined(separator: " · ")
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
