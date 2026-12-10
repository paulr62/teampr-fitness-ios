import SwiftUI
import SwiftData

/// Every weigh-in, newest first: tap to change, swipe to delete, + to add one.
struct WeightLogView: View {
    @Environment(\.modelContext) private var ctx
    @State private var points: [WeightHistory.Point] = []
    @State private var editing: WeightEdit?
    @State private var error: String?
    @State private var loading = false
    @State private var confirmDelete: WeightHistory.Point?
    @State private var undo: WeightHistory.Point?

    var body: some View {
        List {
            if let error { Section { Text(error).foregroundStyle(.red) } }
            if points.isEmpty && !loading {
                Section { Text("No weigh-ins yet.").foregroundStyle(.secondary) }
            }
            ForEach(groupedByMonth, id: \.month) { group in
                Section(group.month) {
                    ForEach(group.items) { p in
                        Button { editing = WeightEdit(originalIso: p.iso, date: p.date, lbs: p.weight ?? 0) } label: {
                            HStack {
                                Text(p.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                                    .foregroundStyle(.primary)
                                Spacer()
                                if let t = p.trend {
                                    Text("trend \(Units.w(t))").font(.caption).foregroundStyle(.secondary)
                                }
                                Text(Units.w(p.weight)).monospacedDigit().foregroundStyle(.primary)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) { confirmDelete = p } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
        .overlay { if loading && points.isEmpty { ProgressView() } }
        .overlay(alignment: .bottom) {
            if let u = undo {
                HStack(spacing: 12) {
                    Text("Deleted \(Units.w(u.weight))")
                    Button("Undo") { restore(u) }.bold()
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.thinMaterial, in: Capsule()).padding(.bottom, 12)
                .task(id: u.iso) { try? await Task.sleep(for: .seconds(6)); if undo?.iso == u.iso { undo = nil } }
            }
        }
        .navigationTitle("Weigh-ins")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = WeightEdit(originalIso: nil, date: Date(), lbs: points.first?.weight ?? 0) } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(item: $editing) { e in
            WeightEditSheet(edit: e) { await load() }
        }
        .confirmationDialog("Delete this weigh-in?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: confirmDelete) { p in
            Button("Delete \(Units.w(p.weight))", role: .destructive) { delete(p) }
        } message: { p in
            Text(p.date.formatted(date: .complete, time: .omitted))
        }
    }

    private var groupedByMonth: [(month: String, items: [WeightHistory.Point])] {
        var order: [String] = []
        var map: [String: [WeightHistory.Point]] = [:]
        for p in points {
            let m = p.date.formatted(.dateTime.month(.wide).year())
            if map[m] == nil { order.append(m) }
            map[m, default: []].append(p)
        }
        return order.map { ($0, map[$0] ?? []) }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let h = try await API.call("getWeightHistory", [0], as: WeightHistory.self)
            points = h.points.filter { $0.weight != nil }.reversed()
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func restore(_ p: WeightHistory.Point) {
        undo = nil
        guard let w = p.weight else { return }
        Task {
            do {
                try await API.run("saveWeight", [w, p.iso])
                try? HealthIngest.upsertWeight(p.iso, lbs: w, ctx, source: "manual")
                try? ctx.save()
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }

    private func delete(_ p: WeightHistory.Point) {
        Task {
            do {
                try await API.run("deleteWeight", [p.iso])
                WeightEditSheet.removeLocal(p.iso, ctx)
                undo = p
                await load()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct WeightEdit: Identifiable {
    let id = UUID()
    let originalIso: String?
    var date: Date
    var lbs: Double
}

struct WeightEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    let edit: WeightEdit
    var onSaved: () async -> Void
    @State private var date = Date()
    @State private var text = ""
    @State private var unit = Units.weight == .all ? WeightUnit.lb : Units.weight
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                HStack {
                    TextField(unit == .st ? "st lb, e.g. 15 6.5" : "Weight", text: $text)
                        .keyboardType(unit == .st ? .numbersAndPunctuation : .decimalPad)
                    Picker("", selection: $unit) { ForEach(WeightUnit.entry) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented).frame(width: 140)
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(edit.originalIso == nil ? "Add weigh-in" : "Change weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(busy || lbs == nil) }
            }
            .onAppear {
                date = edit.date
                if edit.lbs > 0 { text = Self.typed(edit.lbs, unit) }
            }
        }
        .presentationDetents([.medium])
    }

    private var lbs: Double? { Units.parse(text, unit) }

    /// A weight as you'd type it in this unit.
    static func typed(_ lbs: Double, _ unit: WeightUnit) -> String {
        switch unit {
        case .lb, .all: return String(format: "%.1f", lbs)
        case .kg: return String(format: "%.1f", lbs / 2.20462)
        case .st: let s = Int(lbs / 14); return String(format: "%d %.1f", s, lbs - Double(s) * 14)
        }
    }

    private func save() {
        guard let lbs else { return }
        busy = true
        let newIso = Parse.isoString(date)
        Task {
            defer { busy = false }
            do {
                if let old = edit.originalIso, old != newIso {
                    try await API.run("deleteWeight", [old])
                    Self.removeLocal(old, ctx)
                }
                try await API.run("saveWeight", [lbs, newIso])
                try? HealthIngest.upsertWeight(newIso, lbs: lbs, ctx, source: "manual")
                try? ctx.save()
                await onSaved()
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }

    /// Keeps the phone's own list of weigh-ins (Weigh in tab) in step.
    static func removeLocal(_ iso: String, _ ctx: ModelContext) {
        if let rows = try? ctx.fetch(FetchDescriptor<WeighIn>(predicate: #Predicate { $0.iso == iso })) {
            rows.forEach { ctx.delete($0) }
            try? ctx.save()
        }
    }
}
