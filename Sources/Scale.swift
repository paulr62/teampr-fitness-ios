import SwiftUI
import SwiftData
import CoreBluetooth
import UserNotifications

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
/// connection) and saves one finished reading per weigh-in.
///
/// One shared instance for the whole app. Once the scale has been used, the app keeps a
/// standing connection request open for it: iOS completes it whenever the scale wakes up,
/// even with the app in the background or closed by the system, so a weigh-in is saved
/// without opening the app. (Not after the app is swiped away in the app switcher.)
final class ScaleService: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = ScaleService()
    static let backgroundKey = "scaleBackground"
    static let knownScaleKey = "scaleID"
    /// Off unless the person turns it on, so other phones in the house don't pick up the scale.
    static var backgroundOn: Bool { UserDefaults.standard.object(forKey: backgroundKey) as? Bool ?? false }
    /// A weigh-in caught in the background must be this close to your last one (plus a little
    /// for each week since), so a phone ignores other people in the house.
    static let matchWindowLbs = 7.0
    /// True once a scale has connected, so the app sets up Bluetooth at launch.
    static var hasKnownScale: Bool { UserDefaults.standard.string(forKey: knownScaleKey) != nil }

    @Published var status = "Starting Bluetooth…"
    @Published var liveLbs: Double?
    @Published var locked = false
    @Published var connected = false
    /// The last reading saved, for the Weigh in screen.
    @Published var lastResult: BodyFatResult?

    private var central: CBCentralManager!
    private var scale: CBPeripheral?
    private var pendingLocked: ScaleFrame?
    private var fallbackSave: DispatchWorkItem?
    private var savedThisWeighIn = false
    private var lastCommit: Date?
    private var inForeground = true
    private var rejectedUntil: Date?
    private var rejectTask: UIBackgroundTaskIdentifier = .invalid
    private var lastCommitKg: Double?
    /// When the scale last sent a weight, over the connection or in an advert.
    private var lastFrameAt: Date?
    /// When the scale was first heard awake while a connection request was still waiting.
    private var awakeSince: Date?
    private var setupCheck: DispatchWorkItem?
    /// Until then, leave the scale for other apps such as INSMART. It only serves one at a time.
    private var handOffUntil: Date?
    private var delayRefused = false
    private var handingOff: Bool { (handOffUntil ?? .distantPast) > Date() }

    private let service = CBUUID(string: "FFF0")
    private let notifyChar = CBUUID(string: "FFF4")

    private override init() {
        super.init()
        inForeground = UIApplication.shared.applicationState != .background
        makeCentral()
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.enteredBackground()
        }
        nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            self?.inForeground = true
            ScaleLog.add("app opened")
            self?.takeBack()
            self?.refreshIfQuiet()
            self?.startScan()
        }
    }

    private func makeCentral() {
        central = CBCentralManager(delegate: self, queue: .main,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "uk.teampr.fitness.scale"])
    }

    private func enteredBackground() {
        // Timers stop once the phone sleeps, so don't leave a locked weight waiting for one:
        // it would be saved tomorrow with tomorrow's date.
        if let f = pendingLocked, !savedThisWeighIn { commit(f) }
        inForeground = false
        ScaleLog.add("app left, link \(linkText)")
        // You may be switching to INSMART, so leave the scale free for a few minutes.
        handOff(minutes: 3)
        startScan()
    }

    /// Lets go of the scale so another app can use it. Background capture starts again afterwards.
    private func handOff(minutes: Double) {
        let until = Date().addingTimeInterval(minutes * 60)
        handOffUntil = max(handOffUntil ?? until, until)
        guard central.state == .poweredOn else { return }
        if let p = scale {
            ScaleLog.add("let go of the scale for other apps")
            dropLink(p)
        }
        if !inForeground { reconnectKnown() }
    }

    /// The app is open again: stop leaving the scale to others.
    private func takeBack() {
        guard handOffUntil != nil else { return }
        handOffUntil = nil
        // Replace a delayed request with an immediate one.
        if central.state == .poweredOn, let p = scale, p.state != .connected { dropLink(p) }
        reconnectKnown()
    }

    /// A standing request to connect. While the scale is handed over, iOS itself waits before
    /// acting on it, which works even when the app is paused.
    private func request(_ p: CBPeripheral) {
        scale = p
        p.delegate = self
        let wait = (handOffUntil ?? .distantPast).timeIntervalSinceNow
        central.connect(p, options: wait > 0 && !delayRefused ? [CBConnectPeripheralOptionStartDelayKey: NSNumber(value: Int(wait.rounded(.up)))] : nil)
    }

    /// Clears anything left over from an earlier weigh-in. iOS pauses the app soon after the
    /// phone locks, so it can miss the scale going to sleep and then ignore the next weigh-in.
    /// Does nothing if the scale has sent a weight in the last 15 seconds.
    func refreshIfQuiet() {
        if let t = lastFrameAt, Date().timeIntervalSince(t) < 15 { return }
        if savedThisWeighIn || rejectedUntil != nil || scale != nil {
            ScaleLog.add("cleared old state: saved \(savedThisWeighIn), paused \(rejectedUntil != nil), link \(linkText)")
        }
        rejectedUntil = nil
        awakeSince = nil
        resetWeighIn()
        guard central.state == .poweredOn else { return }
        // A connected scale sends weights all the time, so a quiet connection is a dead one.
        // A request that's still waiting is kept only for background capture.
        if let p = scale, p.state == .connected || !Self.backgroundOn {
            dropLink(p)
        }
        reconnectKnown()
    }

    /// The same as closing and reopening the app, for the button on the Weigh in screen.
    func restart() {
        ScaleLog.add("start again tapped, link \(linkText)")
        if let p = scale, central.state == .poweredOn { central.cancelPeripheralConnection(p) }
        central.delegate = nil
        scale = nil
        connected = false
        rejectedUntil = nil
        handOffUntil = nil
        awakeSince = nil
        lastCommit = nil
        lastCommitKg = nil
        lastFrameAt = nil
        setupCheck?.cancel()
        resetWeighIn()
        status = "Starting Bluetooth…"
        central = nil
        makeCentral()
    }

    private func dropLink(_ p: CBPeripheral) {
        scale = nil
        connected = false
        setupCheck?.cancel()
        central.cancelPeripheralConnection(p)
    }

    private var linkText: String {
        switch scale?.state {
        case nil: return "none"
        case .connected?: return "connected"
        case .connecting?: return "waiting"
        default: return "down"
        }
    }

    /// In the foreground: listen to every advert (live weight on screen). In the background
    /// iOS only allows a scan for the scale's service, and the standing connection does the rest.
    private func startScan() {
        guard central.state == .poweredOn else { return }
        central.stopScan()
        if inForeground {
            central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        } else if Self.backgroundOn {
            central.scanForPeripherals(withServices: [service], options: nil)
        }
    }

    /// Keeps a connection request open for the scale used before (they never time out).
    private func reconnectKnown() {
        guard Self.backgroundOn, central.state == .poweredOn, scale == nil,
              let s = UserDefaults.standard.string(forKey: Self.knownScaleKey), let id = UUID(uuidString: s),
              let p = central.retrievePeripherals(withIdentifiers: [id]).first else { return }
        request(p)
    }

    /// Called when the setting changes.
    func backgroundSettingChanged() {
        if Self.backgroundOn {
            reconnectKnown()
        } else if let p = scale, !inForeground || p.state != .connected {
            central.cancelPeripheralConnection(p)
            scale = nil
        }
        startScan()
    }

    func centralManager(_ c: CBCentralManager, willRestoreState dict: [String: Any]) {
        if let p = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?.first {
            scale = p
            p.delegate = self
            ScaleLog.add("restored by iOS, link \(linkText)")
            if p.state == .connected { connected = true; p.discoverServices([service]) }
        }
    }

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        ScaleLog.add("Bluetooth state \(c.state.rawValue)")
        if c.state != .poweredOn {
            // iOS drops every connection here without telling us one by one.
            scale = nil
            connected = false
            awakeSince = nil
        }
        switch c.state {
        case .poweredOn:
            status = "Step on the scale barefoot."
            startScan()
            reconnectKnown()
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
            // (Leave "Saved" on screen for a moment after letting go of the scale.)
            if let t = lastCommit, Date().timeIntervalSince(t) < 15 { return }
            if savedThisWeighIn || pendingLocked != nil { resetWeighIn() }
            return
        }
        if handingOff {
            // In the background, another app has the scale. On screen, only the weigh-in that
            // was just saved is finished with; a new one takes the scale back.
            guard inForeground, let t = lastCommit, Date().timeIntervalSince(t) >= 90 else { return }
            handOffUntil = nil
        }
        // Just let go of someone else's weigh-in: give their phone the scale.
        if let r = rejectedUntil, r > Date() { return }
        if let s = scale, s.identifier != p.identifier || p.state == .disconnected {
            // The link we were holding has gone, or belongs to the scale's old address.
            ScaleLog.add("replaced an old link")
            dropLink(s)
        }
        if scale == nil {
            scale = p
            p.delegate = self
            awakeSince = Date()
            if p.state != .connected {
                ScaleLog.add("scale heard, connecting")
                c.connect(p)
            }
        } else if p.state == .connecting {
            // Awake and in range but the request isn't completing: ask again.
            if let t = awakeSince, let last = lastFrameAt, Date().timeIntervalSince(last) < 20 {
                if Date().timeIntervalSince(t) > 6 {
                    ScaleLog.add("connection stuck, trying again")
                    awakeSince = nil
                    dropLink(p)
                }
            } else {
                awakeSince = Date()
            }
        }
        if let frame { handle(frame) }
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        ScaleLog.add("connected")
        scale = p
        p.delegate = self
        connected = true
        awakeSince = nil
        UserDefaults.standard.set(p.identifier.uuidString, forKey: Self.knownScaleKey)
        p.discoverServices([service])
        // Connected but silent: let go, and the next advert connects again.
        let connectedAt = Date()
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.scale === p, p.state == .connected,
                  (self.lastFrameAt ?? .distantPast) < connectedAt else { return }
            ScaleLog.add("connected but nothing arrived, trying again")
            self.dropLink(p)
        }
        setupCheck?.cancel()
        setupCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: check)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        ScaleLog.add("connect failed: \(error?.localizedDescription ?? "no reason")")
        scale = nil
        connected = false
        // Some iOS versions refuse the delayed request. Ask without the delay rather than
        // lose background capture.
        if Self.backgroundOn, handingOff, !inForeground, !delayRefused {
            ScaleLog.add("delayed request refused")
            delayRefused = true
            scale = p
            p.delegate = self
            c.connect(p)
        }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        ScaleLog.add("disconnected\(error.map { ": " + $0.localizedDescription } ?? "")")
        setupCheck?.cancel()
        scale = nil
        connected = false
        // Connection dropped before the impedance arrived: keep the locked weight.
        if let f = pendingLocked, !savedThisWeighIn { commit(f) }
        // The scale has gone to sleep: the next time it connects is a new weigh-in.
        if savedThisWeighIn, !handingOff { resetWeighIn() }
        // After letting go of someone else's weigh-in, wait before listening again.
        if let r = rejectedUntil, r > Date() { return }
        // Wait for it to wake up again.
        if Self.backgroundOn, !(inForeground && handingOff) { request(p) }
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
        let gap = lastFrameAt.map { Date().timeIntervalSince($0) } ?? .infinity
        lastFrameAt = Date()
        guard f.kg >= 20 else { return }
        // Still showing the result that's already saved.
        if f.locked, gap < 20, let kg = lastCommitKg, abs(kg - f.kg) < 0.05 { return }
        if savedThisWeighIn, let t = lastCommit, Date().timeIntervalSince(t) >= 90 {
            // The scale going to sleep was missed, but this is clearly a new weigh-in.
            ScaleLog.add("new weigh-in without hearing the scale sleep")
            resetWeighIn()
        }
        guard !savedThisWeighIn else { return }
        // The scale keeps showing the last result for a while after you step off.
        if let t = lastCommit, Date().timeIntervalSince(t) < 90 { return }
        liveLbs = f.lbs
        if !f.locked {
            locked = false
            status = "Measuring… stay still."
            return
        }
        locked = true
        if !inForeground, !isProbablyMine(f) {
            letGo()
            return
        }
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
        lastCommit = Date()
        lastCommitKg = f.kg
        ScaleLog.add(f.impedanceOhms == nil ? "saved, weight only" : "saved with body fat")
        let background = !inForeground
        MainActor.assumeIsolated {
            let r = ScaleStore.save(f, AppData.container.mainContext)
            lastResult = r
            if background { Self.notifySaved(f, r) }
        }
        handOff(minutes: 10)
    }

    /// A notification when a weigh-in was saved without the app open.
    private static func notifySaved(_ f: ScaleFrame, _ r: BodyFatResult?) {
        let c = UNMutableNotificationContent()
        c.title = "Weigh-in saved"
        if UserDefaults.standard.bool(forKey: "hideWeightInNotifications") {
            c.body = "Open the app to see it."
        } else {
            var body = Units.w(f.lbs)
            if let r { body += String(format: " · %.1f%% body fat", r.percent) }
            c.body = body
        }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "scale-" + UUID().uuidString, content: c, trigger: nil))
    }

    /// True if a background weigh-in is close to this phone owner's latest weigh-in.
    private func isProbablyMine(_ f: ScaleFrame) -> Bool {
        MainActor.assumeIsolated {
            var d = FetchDescriptor<WeighIn>(sortBy: [SortDescriptor(\.iso, order: .reverse)])
            d.fetchLimit = 1
            guard let last = try? AppData.container.mainContext.fetch(d).first else { return true }
            let p = DateFormatter()
            p.calendar = Calendar(identifier: .gregorian)
            p.locale = Locale(identifier: "en_GB_POSIX")
            p.dateFormat = "yyyy-MM-dd"
            let days = p.date(from: last.iso).map { max(0, Date().timeIntervalSince($0) / 86400) } ?? 0
            let window = min(20, Self.matchWindowLbs + days / 7)
            return abs(f.lbs - last.lbs) <= window
        }
    }

    /// Someone else is on the scale: drop the connection so their phone can have it,
    /// and don't reconnect until their weigh-in is over.
    private func letGo() {
        ScaleLog.add("not a match for the last weigh-in, ignored")
        savedThisWeighIn = true
        pendingLocked = nil
        fallbackSave?.cancel()
        fallbackSave = nil
        let pause: TimeInterval = 25
        rejectedUntil = Date().addingTimeInterval(pause)
        if let p = scale { central.cancelPeripheralConnection(p) }
        if rejectTask == .invalid {
            rejectTask = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endRejectTask() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
            // Already cleared if the app was opened in the meantime.
            guard let self else { return }
            guard self.rejectedUntil != nil else { self.endRejectTask(); return }
            self.rejectedUntil = nil
            self.resetWeighIn()
            self.reconnectKnown()
            self.endRejectTask()
        }
    }

    private func endRejectTask() {
        if rejectTask != .invalid { UIApplication.shared.endBackgroundTask(rejectTask) }
        rejectTask = .invalid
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

/// The last 300 scale events, kept on the phone so a missed weigh-in can be explained.
/// Times and connection steps only, no weights.
enum ScaleLog {
    private static let key = "scaleLog"
    static func add(_ text: String) {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.dateFormat = "dd MMM HH:mm:ss"
        var lines = UserDefaults.standard.stringArray(forKey: key) ?? []
        lines.append("\(f.string(from: Date()))  \(text)")
        UserDefaults.standard.set(Array(lines.suffix(300)), forKey: key)
    }
    static var text: String {
        "PR Weight and Fitness scale history\n" + (UserDefaults.standard.stringArray(forKey: key) ?? []).joined(separator: "\n")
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
            #if DEBUG
            print("Couldn't save the weigh-in: \(error)")
            #endif
        }
        return result
    }
}

// MARK: - Screen

struct WeighInView: View {
    @Environment(\.modelContext) private var ctx
    @ObservedObject private var scale = ScaleService.shared
    @AppStorage(ScaleService.backgroundKey) private var background = false
    @Query(sort: \WeighIn.iso, order: .reverse) private var weights: [WeighIn]
    @State private var last: BodyFatResult?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 14) {
                        ScaleDial(lbs: scale.liveLbs, locked: scale.locked, stone: scale.liveLbs.map { stone($0) })
                        Text(scale.status)
                            .font(.system(.headline, design: .rounded))
                        Label(scale.connected ? "Connected to scale" : "Listening for the scale",
                              systemImage: scale.connected ? "dot.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(Color.brandMuted)
                        Button("Not picking up? Start again") { scale.restart() }
                            .font(.footnote)
                            .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical)
                } footer: {
                    Text("Keep this screen open, step on barefoot and stay on until it says Saved. The scale works with one app at a time. To use INSMART as well, wait for Saved, then open INSMART and step on again. The app uses INSMART's body fat to calibrate itself. If no reading arrives here, close INSMART and try again.")
                }

                if let r = scale.lastResult ?? last ?? todayResult {
                    BodyCompositionSection(result: r, heightM: BodyFat.heightCm(ctx) / 100)
                }

                Section("Recent weigh-ins") {
                    ForEach(weights.prefix(10)) { w in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(w.iso)
                                Text(w.source).font(.caption).foregroundStyle(Color.brandMuted)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(Units.w(w.lbs))
                                    .font(.system(.body, design: .rounded).weight(.semibold))
                                HStack(spacing: 6) {
                                    if let bf = w.bodyFat { Text(String(format: "%.1f%% fat", bf)).foregroundStyle(Color.brand) }
                                    if let z = w.impedance { Text(String(format: "%.0f Ω", z)).foregroundStyle(Color.brandMuted) }
                                }.font(.caption)
                            }
                        }
                    }
                }

                Section {
                    NavigationLink { WeightLogView() } label: {
                        IconLabel("All weigh-ins: add, change or delete", "list.bullet.rectangle")
                    }
                    NavigationLink { WeightImportView() } label: {
                        IconLabel("Import weight history from screenshots", "photo.badge.plus")
                    }
                    NavigationLink { CalibrationView() } label: {
                        IconLabel("Body fat calibration", "slider.horizontal.3")
                    }
                }

                Section {
                    Toggle("Save weigh-ins without opening the app", isOn: $background)
                        .onChange(of: background) { _, _ in ScaleService.shared.backgroundSettingChanged() }
                } footer: {
                    Text("After the scale has connected once, the phone keeps listening for it. Step on barefoot and the reading, with body fat, is saved and a notification confirms it, even with the app closed. Only weigh-ins within about 7 lb of your last one are saved this way, so someone else using the scale is ignored and their phone gets it instead. If two people in the house weigh within 7 lb of each other, only one of them should turn this on. It stops if you swipe the app away in the app switcher; opening the app starts it again. After a weigh-in, or when you leave the app, it leaves the scale free for a few minutes so INSMART can use it. If INSMART still can't find the scale, turn this off.")
                }
            }
            .brandedList()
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
                scale.refreshIfQuiet()
                BodyFat.seedIfNeeded(ctx)
                BodyFat.recalculateOnce(ctx, key: "height191")
                BodyFat.pairFromHealth(ctx)
            }
        }
    }

    private var todayResult: BodyFatResult? {
        guard let w = weights.first, w.iso == Parse.isoString(Date()), let bf = w.bodyFat else { return nil }
        let fat = round1(w.lbs * bf / 100)
        return BodyFatResult(percent: bf, fatLbs: fat, leanLbs: round1(w.lbs - fat))
    }

    private func stat(_ value: String, _ label: String, _ colour: Color) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(colour)
            Text(label).font(.caption).foregroundStyle(Color.brandMuted)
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


/// The live weight inside a ring: an arc circles while the scale measures, and the ring
/// fills when the weight locks.
struct ScaleDial: View {
    let lbs: Double?
    let locked: Bool
    let stone: String?
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.brandLine, lineWidth: 14)
            if let _ = lbs {
                if locked {
                    Circle().stroke(Color.brand, lineWidth: 14)
                        .transition(.opacity)
                } else {
                    Circle()
                        .trim(from: 0, to: 0.28)
                        .stroke(Color.brand, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                        .rotationEffect(.degrees(spin ? 360 : 0))
                        .animation(.linear(duration: 1.1).repeatForever(autoreverses: false), value: spin)
                        .onAppear { spin = true }
                        .onDisappear { spin = false }
                }
            }
            VStack(spacing: 4) {
                if let lbs {
                    Text(String(format: "%.1f", lbs))
                        .scaledFont(56, weight: .bold, design: .rounded, relativeTo: .largeTitle, cap: 70).monospacedDigit()
                        .foregroundStyle(locked ? Color.brand : Color.primary)
                        .contentTransition(.numericText())
                    Text("lb").font(.system(.headline, design: .rounded)).foregroundStyle(Color.brandMuted)
                    Text("\(String(format: "%.1f", lbs / 2.20462)) kg · \(stone ?? "")")
                        .font(.system(.subheadline, design: .rounded).weight(.medium))
                        .foregroundStyle(Color.brandMuted)
                } else {
                    Image(systemName: "scalemass")
                        .scaledFont(52, weight: .medium, design: .rounded, relativeTo: .largeTitle, cap: 65)
                        .foregroundStyle(Color.brand)
                    Text("Ready").font(.system(.headline, design: .rounded)).foregroundStyle(Color.brandMuted)
                }
            }
        }
        .frame(width: 230, height: 230)
        .padding(.top, 6)
        .animation(.easeInOut(duration: 0.3), value: locked)
        .sensoryFeedback(.success, trigger: locked) { _, now in now }
    }
}
