import SwiftUI
import CoreBluetooth

/// Test screen: records everything the "BodyFat Scale1" scale sends, so its
/// protocol can be decoded. It logs every change in the advertisement, and once
/// connected, every service, characteristic and notification value.
final class ScaleLab: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {

    struct Seen: Identifiable {
        let id: UUID
        var name: String
        var rssi: Int
        var manufacturer: String
        var services: String
        var lastSeen: Date
        var packets: Int
    }

    struct LogLine: Identifiable {
        let id = UUID()
        let time: Date
        let text: String
    }

    @Published var state = "Starting Bluetooth…"
    @Published var devices: [UUID: Seen] = [:]
    @Published var log: [LogLine] = []
    @Published var connectedID: UUID?
    @Published var onlyScales = true

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var lastAdvert: [UUID: String] = [:]

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: Log

    func add(_ text: String) {
        log.append(LogLine(time: Date(), text: text))
        if log.count > 3000 { log.removeFirst(log.count - 3000) }
    }

    var exportText: String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return "PR Weight and Fitness scale lab log\n" + log.map { "\(f.string(from: $0.time))  \($0.text)" }.joined(separator: "\n")
    }

    // MARK: Scanning

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        switch c.state {
        case .poweredOn:
            state = "Scanning. Step on the scale to wake it."
            c.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .unauthorized:
            state = "Bluetooth permission is off. Turn it on in Settings > PR Weight and Fitness."
        case .poweredOff:
            state = "Bluetooth is turned off."
        default:
            state = "Bluetooth isn't ready yet."
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData ad: [String: Any], rssi: NSNumber) {
        let name = (ad[CBAdvertisementDataLocalNameKey] as? String) ?? p.name ?? ""
        let services = (ad[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]) ?? []
        let lower = name.lowercased()
        let looksLikeScale = lower.contains("scale") || lower.contains("bodyfat")
            || services.contains(CBUUID(string: "FFF0"))
        if onlyScales && !looksLikeScale { return }

        peripherals[p.identifier] = p
        let mfr = (ad[CBAdvertisementDataManufacturerDataKey] as? Data)?.hex ?? ""
        let serviceData = (ad[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?
            .map { "\($0.key.uuidString)=\($0.value.hex)" }.joined(separator: " ") ?? ""
        let svcText = services.map(\.uuidString).joined(separator: ", ")

        var s = devices[p.identifier] ?? Seen(id: p.identifier, name: name, rssi: rssi.intValue,
                                              manufacturer: mfr, services: svcText, lastSeen: Date(), packets: 0)
        if !name.isEmpty { s.name = name }
        s.rssi = rssi.intValue
        s.manufacturer = mfr
        s.services = svcText
        s.lastSeen = Date()
        s.packets += 1
        devices[p.identifier] = s

        // Only log adverts whose content changed, so a weigh-in stands out.
        let signature = mfr + "|" + serviceData
        if lastAdvert[p.identifier] != signature {
            lastAdvert[p.identifier] = signature
            add("ADV \(name.isEmpty ? "(no name)" : name) rssi \(rssi) mfr [\(mfr)]"
                + (serviceData.isEmpty ? "" : " svcdata [\(serviceData)]")
                + (svcText.isEmpty ? "" : " svc [\(svcText)]"))
        }
    }

    // MARK: Connecting

    func connect(_ id: UUID) {
        guard let p = peripherals[id] else { return }
        add("CONNECT → \(devices[id]?.name ?? id.uuidString)")
        central.connect(p)
    }

    func disconnect() {
        guard let id = connectedID, let p = peripherals[id] else { return }
        central.cancelPeripheralConnection(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        connectedID = p.identifier
        add("CONNECTED")
        p.delegate = self
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        add("CONNECT FAILED \(error?.localizedDescription ?? "")")
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        if connectedID == p.identifier { connectedID = nil }
        add("DISCONNECTED \(error?.localizedDescription ?? "")")
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { add("SERVICES ERROR \(error.localizedDescription)"); return }
        for s in p.services ?? [] {
            add("SERVICE \(s.uuid.uuidString)")
            p.discoverCharacteristics(nil, for: s)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if let error { add("CHAR ERROR \(s.uuid.uuidString) \(error.localizedDescription)"); return }
        for ch in s.characteristics ?? [] {
            add("CHAR \(s.uuid.uuidString)/\(ch.uuid.uuidString) [\(propertyText(ch.properties))]")
            if ch.properties.contains(.notify) || ch.properties.contains(.indicate) {
                p.setNotifyValue(true, for: ch)
            }
            if ch.properties.contains(.read) {
                p.readValue(for: ch)
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor ch: CBCharacteristic, error: Error?) {
        if let error {
            add("SUBSCRIBE FAILED \(ch.uuid.uuidString) \(error.localizedDescription)")
        } else {
            add("SUBSCRIBED \(ch.uuid.uuidString)")
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        if let error { add("VALUE ERROR \(ch.uuid.uuidString) \(error.localizedDescription)"); return }
        let svc = ch.service?.uuid.uuidString ?? "?"
        add("VALUE \(svc)/\(ch.uuid.uuidString) [\(ch.value?.hex ?? "")]")
    }

    private func propertyText(_ p: CBCharacteristicProperties) -> String {
        var out: [String] = []
        if p.contains(.read) { out.append("read") }
        if p.contains(.write) { out.append("write") }
        if p.contains(.writeWithoutResponse) { out.append("writeNoResp") }
        if p.contains(.notify) { out.append("notify") }
        if p.contains(.indicate) { out.append("indicate") }
        return out.joined(separator: ",")
    }
}

struct ScaleLabView: View {
    @StateObject private var lab = ScaleLab()
    @State private var note = ""

    private let timeFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    var body: some View {
            List {
                Section {
                    Text(lab.state)
                    Toggle("Only show scales", isOn: $lab.onlyScales)
                } footer: {
                    Text("Close the INSMART app first. Step on the scale, wait for the reading to lock, then add a note with what the scale's display shows. Do one weigh-in without connecting and one after tapping Connect. Then share the log.")
                }

                Section {
                    ShareLink(item: ScaleLog.text) { Label("Share connection history", systemImage: "square.and.arrow.up") }
                } footer: {
                    Text("What happened with the scale over recent weigh-ins: times and connection steps, no weights.")
                }

                Section("Devices") {
                    if lab.devices.isEmpty {
                        Text("Nothing yet. Step on the scale to wake it.").foregroundStyle(.secondary)
                    }
                    ForEach(lab.devices.values.sorted { $0.rssi > $1.rssi }) { d in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(d.name.isEmpty ? "(no name)" : d.name).font(.headline)
                                Spacer()
                                Text("\(d.rssi) dBm").font(.caption).foregroundStyle(.secondary)
                            }
                            if !d.manufacturer.isEmpty {
                                Text(d.manufacturer).font(.caption.monospaced())
                            }
                            if !d.services.isEmpty {
                                Text("Services: \(d.services)").font(.caption).foregroundStyle(.secondary)
                            }
                            if lab.connectedID == d.id {
                                Button("Disconnect", role: .destructive) { lab.disconnect() }
                            } else {
                                Button("Connect") { lab.connect(d.id) }
                                    .disabled(lab.connectedID != nil)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                Section("Add a note to the log") {
                    HStack {
                        TextField("e.g. display shows 101.2 kg, 31.5%", text: $note)
                        Button("Add") {
                            lab.add("NOTE \(note)")
                            note = ""
                        }
                        .disabled(note.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                Section("Log (\(lab.log.count) lines, newest first)") {
                    ForEach(lab.log.reversed()) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(timeFormat.string(from: line.time)).font(.caption2).foregroundStyle(.secondary)
                            Text(line.text).font(.caption.monospaced())
                        }
                    }
                }
            }
            .navigationTitle("Scale lab")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear") { lab.log.removeAll() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: lab.exportText) { Label("Share log", systemImage: "square.and.arrow.up") }
                }
            }
    }
}
