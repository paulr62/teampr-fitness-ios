import SwiftUI
import PhotosUI

/// Brings in weigh-ins from screenshots of another app (a list, a table or a labelled chart).
/// Gemini reads them, you check them, then they're added to your weight history.
struct WeightImportView: View {
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var rows: [Row] = []
    @State private var existing: [String: Double] = [:]
    @State private var busy = false
    @State private var progress = ""
    @State private var error: String?
    @State private var notes: [String] = []
    @State private var done: String?

    struct Row: Identifiable {
        let id = UUID()
        var date: Date
        var weight: String
        var unit: String
        var include: Bool
        var iso: String { Parse.isoString(date) }
        var lbs: Double? { Parse.number(weight).map { unit == "kg" ? $0 * 2.20462 : $0 } }
    }

    struct Reading: Decodable { let date: String; let weight: Double; let unit: String; let lbs: Double }
    struct Result: Decodable { let readings: [Reading]; let notes: String? }
    struct History: Decodable { let points: [Point]; struct Point: Decodable { let iso: String; let weight: Double? } }

    private var chosen: [Row] { rows.filter { $0.include && ($0.lbs ?? 0) > 50 } }

    var body: some View {
        Form {
            Section {
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                    Label(rows.isEmpty ? "Choose screenshots" : "Add more screenshots", systemImage: "photo.on.rectangle")
                }
                .disabled(busy)
                if busy { HStack { ProgressView(); Text("Reading \(progress)…") } }
            } footer: {
                Text("Screenshots of another app's weight history: a list of weigh-ins, a table, or a chart where each point shows its value. Take as many as you need to cover the history (up to 10 at a time). Uses one Gemini request per screenshot.")
            }

            if let error { Section { Text(error).foregroundStyle(.red) } }
            ForEach(notes, id: \.self) { n in Section { Text(n).font(.caption).foregroundStyle(.secondary) } }

            if !rows.isEmpty {
                Section {
                    ForEach($rows) { $r in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Toggle("", isOn: $r.include).labelsHidden()
                                DatePicker("", selection: $r.date, in: ...Date(), displayedComponents: .date).labelsHidden()
                                Spacer()
                                TextField("Weight", text: $r.weight).keyboardType(.decimalPad)
                                    .multilineTextAlignment(.trailing).frame(width: 70)
                                Picker("", selection: $r.unit) { Text("kg").tag("kg"); Text("lb").tag("lb") }
                                    .labelsHidden().frame(width: 70)
                            }
                            if let had = existing[r.iso] {
                                Text("You already have \(String(format: "%.1f", had)) lb on this day. Turned on, this replaces it.")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                    .onDelete { rows.remove(atOffsets: $0) }
                } header: {
                    Text("Found \(rows.count) weigh-in\(rows.count == 1 ? "" : "s")")
                } footer: {
                    Text("Check each date and weight against the screenshot; fix any that were misread. Days you already have are switched off so your own weigh-ins win.")
                }

                Section {
                    Button("Add \(chosen.count) weigh-in\(chosen.count == 1 ? "" : "s") to my history") { save() }
                        .bold().disabled(chosen.isEmpty || busy)
                    if let done { Text(done).font(.callout) }
                }
            }
        }
        .navigationTitle("Import weight history")
        .task { await loadExisting() }
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            read(items)
        }
    }

    private func loadExisting() async {
        if let h = try? await API.call("getWeightHistory", [0], as: History.self) {
            existing = Dictionary(h.points.compactMap { p in p.weight.map { (p.iso, $0) } }, uniquingKeysWith: { a, _ in a })
        }
    }

    private func read(_ items: [PhotosPickerItem]) {
        busy = true
        error = nil
        done = nil
        Task {
            var found: [Reading] = []
            for (i, it) in items.enumerated() {
                progress = items.count > 1 ? "\(i + 1) of \(items.count)" : "screenshot"
                guard let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d),
                      let jpeg = img.resizedJPEG(maxSide: 2000, quality: 0.8) else { continue }
                do {
                    let r = try await API.call("readWeightImage", ["data:image/jpeg;base64," + jpeg.base64EncodedString(), "image/jpeg"],
                                               as: Result.self)
                    found += r.readings
                    if let n = r.notes, !n.isEmpty { notes.append("Screenshot \(i + 1): \(n)") }
                } catch {
                    self.error = "Screenshot \(i + 1): \(error.localizedDescription)"
                }
            }
            // Merge with what's already listed: one row per date (the latest read wins).
            var byIso = Dictionary(rows.map { ($0.iso, $0) }, uniquingKeysWith: { _, b in b })
            for r in found {
                guard let date = Parse.isoDate(r.date) else { continue }
                byIso[r.date] = Row(date: date, weight: String(format: "%g", r.weight), unit: r.unit,
                                    include: existing[r.date] == nil)
            }
            rows = byIso.values.sorted { $0.date > $1.date }
            if found.isEmpty && error == nil {
                error = "No dated weigh-ins found. Try a screenshot of a list or table where each row shows a date and a weight."
            }
            pickerItems = []
            busy = false
        }
    }

    private func save() {
        let weights: [[String: Any]] = chosen.map { ["date": $0.iso, "weight": Parse.number($0.weight) ?? 0, "unit": $0.unit] }
        busy = true
        Task {
            do {
                try await API.run("ingestHealth", [["weights": weights]])
                done = "✅ Added \(weights.count) weigh-in\(weights.count == 1 ? "" : "s"). Your trend and progress now include them."
                for w in chosen { existing[w.iso] = w.lbs }
                rows = []
                notes = []
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}
