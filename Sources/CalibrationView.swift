import SwiftUI
import SwiftData

/// Shows the body fat formula, the INSMART pairs it is fitted to, and lets you add or leave out pairs.
struct CalibrationView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \CalibrationPair.iso, order: .reverse) private var pairs: [CalibrationPair]
    @Query(sort: \WeighIn.iso, order: .reverse) private var weights: [WeighIn]
    @State private var sendToSheet = BodyFat.sendToSheet
    @State private var adding = false
    @State private var height = ""

    var body: some View {
        let f = BodyFat.fit(ctx)
        let h = BodyFat.heightCm(ctx)
        List {
            Section {
                LabeledContent("Pairs used", value: "\(f.pairs)")
                if let e = f.error { LabeledContent("Typical difference from INSMART", value: String(format: "%.1f points", e)) }
                HStack {
                    Text("Height (cm)")
                    TextField(String(format: "%.0f", h), text: $height)
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        .onSubmit(saveHeight)
                    if !height.isEmpty { Button("Save", action: saveHeight).buttonStyle(.borderless) }
                }
                Text(String(format: "Lean kg = %.3f × height² ÷ Ω + %.3f × kg %@ %.2f", f.a, f.b, f.c < 0 ? "−" : "+", abs(f.c)))
                    .font(.footnote.monospaced()).foregroundStyle(.secondary)
            } header: {
                Text("Formula")
            } footer: {
                Text("Starts from a published bioimpedance formula and is tuned to match INSMART on the pairs below. Each new pair makes it closer. Recalculate updates the body fat on past weigh-ins.")
            }

            Section {
                Toggle(API.mode == .phone ? "Add body fat to my daily health data" : "Send body fat to my Google Sheet", isOn: $sendToSheet)
                    .onChange(of: sendToSheet) { _, v in BodyFat.sendToSheet = v }
                Button("Recalculate past weigh-ins") { recalculate() }
            }

            Section {
                ForEach(pairs) { p in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.iso)
                            Text(String(format: "%.1f lb · %.0f Ω%@", p.lbs, p.impedance, p.note.isEmpty ? "" : " · " + p.note))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing) {
                            Text(String(format: "INSMART %.1f%%", p.bodyFat)).font(.subheadline)
                            if let r = BodyFat.estimate(lbs: p.lbs, impedance: p.impedance, heightCm: h, fit: f) {
                                Text(String(format: "App %.1f%%", r.percent)).font(.caption).foregroundStyle(Color.brand)
                            }
                        }
                        Toggle("", isOn: Binding(get: { p.included }, set: { p.included = $0; try? ctx.save() }))
                            .labelsHidden()
                    }
                }
                .onDelete { idx in idx.forEach { ctx.delete(pairs[$0]) }; try? ctx.save() }
                Button { adding = true } label: { Label("Add INSMART reading for a weigh-in", systemImage: "plus") }
                    .disabled(weights.first(where: { $0.impedance != nil }) == nil)
            } header: {
                Text("INSMART pairs")
            } footer: {
                Text("Turn a pair off to leave it out (for example a clothed or evening weigh-in). Best pairs: morning, barefoot, INSMART weighed straight after this app.")
            }
        }
        .navigationTitle("Body fat calibration")
        .sheet(isPresented: $adding) {
            AddPairView(weighIns: weights.filter { $0.impedance != nil })
        }
    }

    private func saveHeight() {
        guard let cm = Parse.number(height), cm >= 100, cm <= 250 else { return }
        BodyFat.setHeight(cm)
        height = ""
        recalculate()
    }

    private func recalculate() {
        let h = BodyFat.heightCm(ctx)
        let f = BodyFat.fit(ctx)
        for w in weights {
            guard let z = w.impedance else { continue }
            w.bodyFat = BodyFat.estimate(lbs: w.lbs, impedance: z, heightCm: h, fit: f)?.percent
        }
        try? ctx.save()
    }
}

private struct AddPairView: View {
    let weighIns: [WeighIn]
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var choice = 0
    @State private var bf = ""

    var body: some View {
        NavigationStack {
            Form {
                Picker("Weigh-in", selection: $choice) {
                    ForEach(weighIns.indices, id: \.self) { i in
                        Text(String(format: "%@ · %.1f lb · %.0f Ω", weighIns[i].iso, weighIns[i].lbs, weighIns[i].impedance ?? 0)).tag(i)
                    }
                }
                TextField("INSMART body fat %", text: $bf).keyboardType(.decimalPad)
            }
            .navigationTitle("Add pair")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard weighIns.indices.contains(choice), let v = Parse.number(bf), v > 3, v < 70,
                              let z = weighIns[choice].impedance else { return }
                        let w = weighIns[choice]
                        ctx.insert(CalibrationPair(iso: w.iso, lbs: w.lbs, impedance: z, bodyFat: v, note: "Added by hand"))
                        try? ctx.save()
                        dismiss()
                    }
                    .disabled(Parse.number(bf) == nil)
                }
            }
        }
    }
}
