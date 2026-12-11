import SwiftUI
import SwiftData
import CoreBluetooth

// MARK: - Protocol of the Lefu "BodyFat Scale1" (INSMART / Team RH), decoded from captures
//
// 11-byte frame, sent on FFF0/FFF4 notifications and inside the advertisement's
// manufacturer data (bytes 8–18, after the 2-byte company ID and 6-byte address):
//
//   0     CF        frame marker (00 when the scale is idle)
//   1–2   uint16 LE impedance × 10 ohms (0 until the measurement finishes, connected only)
//   3–4   uint16 LE weight × 100 kg
//   5–7   Lefu's encoded impedance (only their library reads it; stored as-is)
//   8     01        unit (kg)
//   9     01 = settling, 00 = locked
//   10    XOR of bytes 0–9

struct ScaleFrame {
    let kg: Double
    let impedanceRaw: Int
    let encoded: String
    let locked: Bool

    var lbs: Double { round1(kg * 2.20462) }
    var impedanceOhms: Double? { impedanceRaw > 0 ? Double(impedanceRaw) / 10 : nil }
}

enum ScaleProtocol {
    static func frame(_ b: [UInt8]) -> ScaleFrame? {
        guard b.count >= 11, b[0] == 0xCF else { return nil }
        var x: UInt8 = 0
        for i in 0..<10 { x ^= b[i] }
        guard x == b[10] else { return nil }
        let kg = Double(UInt16(b[3]) | (UInt16(b[4]) << 8)) / 100
        let imp = Int(UInt16(b[1]) | (UInt16(b[2]) << 8))
        let enc = Data(b[5...7]).hex
        return ScaleFrame(kg: kg, impedanceRaw: imp, encoded: enc, locked: b[9] == 0)
    }

    /// Manufacturer data as iOS reports it: 2-byte company ID, 6-byte address, then the frame.
    static func fromAdvert(_ d: Data) -> (frame: ScaleFrame?, idle: Bool) {
        let b = [UInt8](d)
        guard b.count >= 19 else { return (nil, false) }
        if b[8] == 0 { return (nil, true) }
        return (frame(Array(b[8..<19])), false)
    }
}

// MARK: - Bluetooth

/// Listens for the scale, connects automatically (impedance only arrives over the
/// connection) and hands over one finished reading per weigh-in.
final class ScaleService: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status = "Starting Bluetooth…"
    @Published var liveLbs: Double?
    @Published var locked = false
    @Published var connected = false

    /// Called on the main thread once per weigh-in.
    var onReading: (@MainActor (ScaleFrame) -> Void)?

    private var central: CBCentralManager!
    private var scale: CBPeripheral?
    private var pendingLocked: ScaleFrame?
    private var fallbackSave: DispatchWorkItem?
    private var savedThisWeighIn = false

    private let service = CBUUID(string: "FFF0")
    private let notifyChar = CBUUID(string: "FFF4")

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            status = "Step on the scale barefoot."
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .unauthorized: status = "Bluetooth permission is off. Turn it on in Settings > PR Weight and Fitness."
        case .poweredOff: status = "Bluetooth is turned off."
        default: status = "Bluetooth isn't ready yet."
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = ((ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? "").lowercased()
        guard name.contains("bodyfat"), let mfr = ad[CBAdvertisementDataManufacturerDataKey] as? Data else { return }

        let (frame, idle) = ScaleProtocol.fromAdvert(mfr)
        if idle {
            // Scale has gone back to sleep: the next weigh-in is a new one.
            if savedThisWeighIn || pendingLocked != nil { resetWeighIn() }
            return
        }
        if scale == nil, p.state == .disconnected {
            scale = p
            p.delegate = self
            c.connect(p)
        }
        if let frame { handle(frame) }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connected = true
        p.discoverServices([service])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        scale = nil
        connected = false
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        scale = nil
        connected = false
        // Connection dropped before the impedance arrived: keep the locked weight.
        if let f = pendingLocked, !savedThisWeighIn { commit(f) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] where s.uuid == service {
            p.discoverCharacteristics([notifyChar], for: s)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        for ch in s.characteristics ?? [] where ch.uuid == notifyChar {
            p.setNotifyValue(true, for: ch)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard ch.uuid == notifyChar, let v = ch.value, let f = ScaleProtocol.frame([UInt8](v)) else { return }
        handle(f)
    }

    private func handle(_ f: ScaleFrame) {
        guard !savedThisWeighIn, f.kg >= 20 else { return }
        liveLbs = f.lbs
        if !f.locked {
            locked = false
            status = "Measuring… stay still."
            return
        }
        locked = true
        if f.impedanceRaw > 0 {
            commit(f)
        } else {
            pendingLocked = f
            status = connected ? "Weight locked. Stay on for body fat…" : "Weight locked."
            if fallbackSave == nil {
                // No impedance (socks, stepped off, not connected): save the weight anyway.
                let work = DispatchWorkItem { [weak self] in
                    guard let self, let f = self.pendingLocked, !self.savedThisWeighIn else { return }
                    self.commit(f)
                }
                fallbackSave = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: work)
            }
        }
    }

    private func commit(_ f: ScaleFrame) {
        savedThisWeighIn = true
        fallbackSave?.cancel()
        fallbackSave = nil
        pendingLocked = nil
        liveLbs = f.lbs
        locked = true
        status = f.impedanceOhms == nil ? "Saved (weight only)." : "Saved. You can step off."
        MainActor.assumeIsolated { onReading?(f) }
    }

    private func resetWeighIn() {
        savedThisWeighIn = false
        pendingLocked = nil
        fallbackSave?.cancel()
        fallbackSave = nil
        locked = false
        liveLbs = nil
        status = "Step on the scale barefoot."
    }
}

// MARK: - Saving

@MainActor
enum ScaleStore {
    @discardableResult
    static func save(_ f: ScaleFrame, _ ctx: ModelContext) -> BodyFatResult? {
        let iso = Parse.isoString(Date())
        var result: BodyFatResult?
        do {
            try HealthIngest.upsertWeight(iso, lbs: f.lbs, ctx, source: "scale")
            if let w = try ctx.fetch(FetchDescriptor<WeighIn>(predicate: #Predicate { $0.iso == iso })).first {
                if let z = f.impedanceOhms {
                    w.impedance = z
                    result = BodyFat.estimate(lbs: f.lbs, impedance: z, ctx)
                    w.bodyFat = result?.percent
                }
                w.impedanceEncoded = f.encoded
                w.measuredAt = Date()
            }
            try HealthIngest.syncProfileWeight(ctx)
            try ctx.save()
            let lbsForHealth = f.lbs, bfForHealth = result?.percent
            Task { @MainActor in HealthSync.shared.saveWeighIn(lbs: lbsForHealth, bodyFat: bfForHealth) }
            if API.isConfigured {
                let lbs = f.lbs
                let bf = BodyFat.sendToSheet ? result?.percent : nil
                Task {
                    try? await API.run("saveWeight", [lbs, iso])
                    if let bf { try? await API.run("ingestHealth", [["date": iso, "bodyFat": bf]]) }
                }
            }
        } catch {
            print("Couldn't save the weigh-in: \(error)")
        }
        return result
    }
}

// MARK: - Screen

struct WeighInView: View {
    @Environment(\.modelContext) private var ctx
    @StateObject private var scale = ScaleService()
    @Query(sort: \WeighIn.iso, order: .reverse) private var weights: [WeighIn]
    @State private var last: BodyFatResult?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 8) {
                        if let lbs = scale.liveLbs {
                            Text(String(format: "%.1f", lbs))
                                .font(.system(size: 72, weight: .bold, design: .rounded))
                                .foregroundStyle(scale.locked ? Color.brand : Color.primary)
                                .contentTransition(.numericText())
                            Text("lb · \(String(format: "%.1f", lbs / 2.20462)) kg · \(stone(lbs))")
                                .foregroundStyle(.secondary)
                        } else {
                            Image(systemName: "scalemass").font(.system(size: 56)).foregroundStyle(.secondary)
                        }
                        Text(scale.status).font(.headline)
                        Label(scale.connected ? "Connected to scale" : "Listening for the scale",
                              systemImage: scale.connected ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
                } footer: {
                    Text("Close INSMART first (it takes over the scale), keep this screen open, step on barefoot and stay on until it says Saved.")
                }

                if let r = last ?? todayResult {
                    let weight = r.fatLbs + r.leanLbs
                    let kg = weight / 2.20462, leanKg = r.leanLbs / 2.20462
                    let m = BodyFat.heightCm(ctx) / 100
                    Section {
                        HStack {
                            stat(String(format: "%.1f%%", r.percent), "Body fat", .brand)
                            stat(String(format: "%.1f", m > 0 ? kg / (m * m) : 0), "BMI", Color.protein)
                            stat("\(Int((370 + 21.6 * leanKg).rounded()).formatted())", "BMR kcal", Color.fibre)
                        }
                        .padding(.vertical, 4)
                        WeightRow(label: "Fat mass", lbs: r.fatLbs)
                        WeightRow(label: "Lean mass (everything that isn't fat)", lbs: r.leanLbs)
                        LabeledContent("Body water (estimate)", value: String(format: "%.1f L · %.0f%% of weight", leanKg * 0.73, leanKg * 0.73 / kg * 100))
                    } header: {
                        Text("Body composition")
                    } footer: {
                        Text("Body fat from the app's calibrated formula. BMI from your weight and height. BMR (calories your body uses at rest) from lean mass, using the Katch–McArdle formula. Body water is about 73% of lean mass. Estimates, not medical measurements.")
                    }
                }

                Section("Recent weigh-ins") {
                    ForEach(weights.prefix(10)) { w in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(w.iso)
                                Text(w.source).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Units.w(w.lbs)).bold()
                                HStack(spacing: 6) {
                                    if let bf = w.bodyFat { Text(String(format: "%.1f%% fat", bf)).foregroundStyle(Color.brand) }
                                    if let z = w.impedance { Text(String(format: "%.0f Ω", z)).foregroundStyle(.secondary) }
                                }.font(.caption)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink { WeightLogView() } label: {
                        Label("All weigh-ins: add, change or delete", systemImage: "list.bullet.rectangle")
                    }
                    NavigationLink { WeightImportView() } label: {
                        Label("Import weight history from screenshots", systemImage: "photo.badge.plus")
                    }
                    NavigationLink { CalibrationView() } label: {
                        Label("Body fat calibration", systemImage: "slider.horizontal.3")
                    }
                }
            }
            .navigationTitle("Weigh in")
            .toolbar {
                NavigationLink {
                    ScaleLabView()
                        .navigationTitle("Scale lab")
                } label: {
                    Label("Scale lab", systemImage: "waveform.path.ecg")
                }
            }
            .onAppear {
                BodyFat.seedIfNeeded(ctx)
                BodyFat.recalculateOnce(ctx, key: "height191")
                BodyFat.pairFromHealth(ctx)
                scale.onReading = { f in last = ScaleStore.save(f, ctx) }
            }
        }
    }

    private var todayResult: BodyFatResult? {
        guard let w = weights.first, w.iso == Parse.isoString(Date()), let bf = w.bodyFat else { return nil }
        let fat = round1(w.lbs * bf / 100)
        return BodyFatResult(percent: bf, fatLbs: fat, leanLbs: round1(w.lbs - fat))
    }

    private func stat(_ value: String, _ label: String, _ colour: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).foregroundStyle(colour)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func stone(_ lbs: Double) -> String {
        var st = Int(lbs / 14)
        var lb = Int((lbs - Double(st) * 14).rounded())
        if lb == 14 { st += 1; lb = 0 }
        return "\(st)st \(lb)lb"
    }
}
