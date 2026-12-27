import SwiftUI
import SwiftData
import HealthKit

/// Reads Apple Health directly (needs the paid-account build with the HealthKit
/// entitlement) and sends each day to the app's data, the same as the Shortcut did.
/// Can also save weigh-ins from the scale back to Apple Health.
@MainActor
final class HealthSync: ObservableObject {
    static let shared = HealthSync()
    static let syncedNotification = Notification.Name("healthSynced")

    static let enabledKey = "healthSyncOn"
    static let writeWeightKey = "healthWriteWeight"
    static let importWeightKey = "healthImportWeight"
    private static let lastSyncKey = "healthLastSync"

    @Published var busy = false
    @Published var status: String?
    @Published var progress: String?

    private let store = HKHealthStore()
    private var observing = false

    static var enabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static var writeWeight: Bool { UserDefaults.standard.bool(forKey: writeWeightKey) }
    static var importWeight: Bool { UserDefaults.standard.object(forKey: importWeightKey) as? Bool ?? true }
    var lastSync: Date? {
        let t = UserDefaults.standard.double(forKey: Self.lastSyncKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    private let qtyReads: [HKQuantityTypeIdentifier] = [
        .stepCount, .activeEnergyBurned, .appleExerciseTime, .restingHeartRate,
        .heartRateVariabilitySDNN, .bodyMass, .bodyFatPercentage
    ]

    /// Asks iOS for permission. Returns false if Health refused (e.g. a free sideloaded build).
    func authorise() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { status = "Apple Health isn't available on this device."; return false }
        var read: Set<HKObjectType> = [HKObjectType.workoutType(), HKCategoryType(.sleepAnalysis), HKQuantityType(.vo2Max)]
        qtyReads.forEach { read.insert(HKQuantityType($0)) }
        let write: Set<HKSampleType> = [HKQuantityType(.bodyMass), HKQuantityType(.bodyFatPercentage)]
        do {
            try await store.requestAuthorization(toShare: write, read: read)
            return true
        } catch {
            status = "Apple Health refused: \(error.localizedDescription). This needs the TestFlight build; sideloaded builds can't use Health."
            return false
        }
    }

    /// Called when the app opens: syncs at most every 15 minutes.
    func syncIfDue() async {
        guard Self.enabled, API.isConfigured, !busy else { return }
        if let l = lastSync, Date().timeIntervalSince(l) < 15 * 60 { return }
        await sync(days: lastSync == nil ? 30 : 3)
    }

    /// Sends the last `days` days (including today).
    func sync(days: Int) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var sent = 0
        defer { progress = nil }
        for back in stride(from: days - 1, through: 0, by: -1) {
            if days > 7 { progress = "Day \(days - back) of \(days)…" }
            guard let day = cal.date(byAdding: .day, value: -back, to: today) else { continue }
            do {
                let p = try await payload(for: day)
                if p.count > 1 {
                    try await API.run("ingestHealth", [p])
                    sent += 1
                }
            } catch {
                // A day with nothing usable is fine; keep going.
            }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastSyncKey)
        let paired = await pairCalibration()
        if paired > 0 { status = (status ?? "") + " Added \(paired) body fat calibration pair\(paired == 1 ? "" : "s") from INSMART." }
        // Keep the widgets current even when the app was only woken in the background.
        await WidgetBridge.flushPendingWater()
        let todayIso = Parse.isoString(Date())
        if let d = try? await API.call("getUserData", [todayIso], as: UserData.self) {
            WidgetBridge.publish(d, iso: todayIso)
            StepNudge.check(steps: d.health?.steps ?? 0, target: d.targetSteps ?? 8000)
        }
        status = "Synced \(sent) day\(sent == 1 ? "" : "s") from Apple Health."
        NotificationCenter.default.post(name: Self.syncedNotification, object: nil)
    }

    // MARK: Body fat calibration from INSMART

    /// Pairs the app's own scale readings (which have impedance) with a body fat reading another
    /// app, such as INSMART, wrote to Health within 20 minutes. Each pair sharpens the formula.
    /// Returns how many pairs were added.
    func pairCalibration() async -> Int {
        let ctx = AppData.container.mainContext
        let since = Date().addingTimeInterval(-15 * 86400)
        let all: [WeighIn] = (try? ctx.fetch(FetchDescriptor<WeighIn>())) ?? []
        var readings: [WeighIn] = []
        for w in all {
            guard w.impedance != nil, let t = w.measuredAt, t > since else { continue }
            readings.append(w)
        }
        guard !readings.isEmpty else { return 0 }
        let pairs: [CalibrationPair] = (try? ctx.fetch(FetchDescriptor<CalibrationPair>())) ?? []
        let existing: Set<String> = Set(pairs.map { $0.iso })
        let d = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyFatPercentage), predicate: pred(since.addingTimeInterval(-3600), Date()))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        guard let samples = try? await d.result(for: store) else { return 0 }
        let mine = Bundle.main.bundleIdentifier ?? ""
        let others = samples.filter { $0.sourceRevision.source.bundleIdentifier != mine }
        var added = 0
        for w in readings where !existing.contains(w.iso) {
            guard let t = w.measuredAt, let z = w.impedance else { continue }
            let near = others.filter { abs($0.startDate.timeIntervalSince(t)) <= 20 * 60 }
            guard let s = near.min(by: { abs($0.startDate.timeIntervalSince(t)) < abs($1.startDate.timeIntervalSince(t)) }) else { continue }
            let bf = s.quantity.doubleValue(for: .percent()) * 100
            guard bf > 3, bf < 70 else { continue }
            let when = s.startDate.formatted(date: .omitted, time: .shortened)
            ctx.insert(CalibrationPair(iso: w.iso, lbs: w.lbs, impedance: z, bodyFat: (bf * 10).rounded() / 10,
                                       note: "Automatic: \(s.sourceRevision.source.name) at \(when)"))
            added += 1
        }
        if added > 0 {
            try? ctx.save()
            BodyFat.recalculateAll(ctx)
        }
        return added
    }

    // MARK: Background

    /// Asks Health to wake the app when new steps, weigh-ins, sleep or workouts arrive,
    /// then sends the last two days. Needs Background Delivery ticked on the App ID;
    /// without it this quietly only works while the app is open.
    func startBackgroundObservers() {
        guard Self.enabled, !observing, HKHealthStore.isHealthDataAvailable() else { return }
        observing = true
        let types: [(HKSampleType, HKUpdateFrequency)] = [
            (HKQuantityType(.stepCount), .hourly),
            (HKQuantityType(.activeEnergyBurned), .hourly),
            (HKQuantityType(.bodyMass), .immediate),
            (HKCategoryType(.sleepAnalysis), .immediate),
            (HKObjectType.workoutType(), .immediate),
        ]
        for (type, freq) in types {
            store.enableBackgroundDelivery(for: type, frequency: freq) { _, _ in }
            let q = HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                guard error == nil else { done(); return }
                Task { @MainActor in
                    await HealthSync.shared.syncRecent()
                    done()
                }
            }
            store.execute(q)
        }
    }

    /// The last two days, at most every 10 minutes (several types can fire at once).
    func syncRecent() async {
        guard Self.enabled, API.isConfigured, !busy else { return }
        if let l = lastSync, Date().timeIntervalSince(l) < 10 * 60 { return }
        await sync(days: 2)
    }

    // MARK: One day

    private func payload(for day: Date) async throws -> [String: Any] {
        let cal = Calendar.current
        let end = cal.date(byAdding: .day, value: 1, to: day)!
        var p: [String: Any] = ["date": Parse.isoString(day)]

        if let v = try await sum(.stepCount, .count(), day, end), v > 0 { p["steps"] = Int(v.rounded()) }
        if let v = try await sum(.activeEnergyBurned, .kilocalorie(), day, end), v > 0 { p["activeEnergy"] = Int(v.rounded()) }
        if let v = try await sum(.appleExerciseTime, .minute(), day, end), v > 0 { p["exerciseMinutes"] = Int(v.rounded()) }
        if let v = try await average(.restingHeartRate, HKUnit.count().unitDivided(by: .minute()), day, end) { p["restingHR"] = Int(v.rounded()) }
        if let v = try await average(.heartRateVariabilitySDNN, .secondUnit(with: .milli), day, end) { p["hrv"] = Int(v.rounded()) }
        let sleep = try await sleepHours(endingOn: day)
        if sleep > 0 { p["sleepHours"] = (sleep * 100).rounded() / 100 }

        if Self.importWeight {
            if let s = try await latestFromOthers(.bodyMass, day, end) {
                p["weight"] = (s.quantity.doubleValue(for: .pound()) * 10).rounded() / 10
                p["weightUnit"] = "lb"
            }
            if let s = try await latestFromOthers(.bodyFatPercentage, day, end) {
                p["bodyFat"] = (s.quantity.doubleValue(for: .percent()) * 1000).rounded() / 10
            }
        }

        let workouts = try await workouts(day, end)
        if !workouts.isEmpty {
            p["workouts"] = workouts.map { w -> [String: Any] in
                var o: [String: Any] = [
                    "start": ISO8601DateFormatter().string(from: w.startDate),
                    "end": ISO8601DateFormatter().string(from: w.endDate),
                    "type": w.workoutActivityType.name,
                    "durationMin": Int((w.duration / 60).rounded()),
                    "source": w.sourceRevision.source.name,
                ]
                if let kcal = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) {
                    o["calories"] = Int(kcal.rounded())
                }
                let distTypes: [HKQuantityTypeIdentifier] = [.distanceWalkingRunning, .distanceCycling, .distanceSwimming]
                for t in distTypes {
                    if let km = w.statistics(for: HKQuantityType(t))?.sumQuantity()?.doubleValue(for: .meterUnit(with: .kilo)), km > 0 {
                        o["distanceKm"] = (km * 100).rounded() / 100
                        break
                    }
                }
                if let hr = w.statistics(for: HKQuantityType(.heartRate))?.averageQuantity()?
                    .doubleValue(for: HKUnit.count().unitDivided(by: .minute())) {
                    o["avgHR"] = Int(hr.rounded())
                }
                return o
            }
        }
        return p
    }

    private func pred(_ from: Date, _ to: Date) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: from, end: to, options: .strictStartDate)
    }

    private func sum(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ from: Date, _ to: Date) async throws -> Double? {
        let d = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: pred(from, to)),
                                            options: .cumulativeSum)
        return try await d.result(for: store)?.sumQuantity()?.doubleValue(for: unit)
    }

    private func average(_ id: HKQuantityTypeIdentifier, _ unit: HKUnit, _ from: Date, _ to: Date) async throws -> Double? {
        let d = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: pred(from, to)),
                                            options: .discreteAverage)
        return try await d.result(for: store)?.averageQuantity()?.doubleValue(for: unit)
    }

    /// Latest sample of the day that this app didn't write (so our own weigh-ins don't echo back).
    private func latestFromOthers(_ id: HKQuantityTypeIdentifier, _ from: Date, _ to: Date) async throws -> HKQuantitySample? {
        let d = HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: pred(from, to))],
                                        sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)], limit: 20)
        let mine = Bundle.main.bundleIdentifier ?? ""
        return try await d.result(for: store).first { $0.sourceRevision.source.bundleIdentifier != mine }
    }

    private func workouts(_ from: Date, _ to: Date) async throws -> [HKWorkout] {
        let d = HKSampleQueryDescriptor(predicates: [.workout(pred(from, to))],
                                        sortDescriptors: [SortDescriptor(\.startDate)])
        return try await d.result(for: store)
    }

    /// Sleep for the night before `day`: samples starting between 6pm the day before and
    /// midday, awake / in bed dropped, overlaps merged (the same rule as Code.gs).
    private func sleepHours(endingOn day: Date) async throws -> Double {
        let cal = Calendar.current
        let from = cal.date(byAdding: .hour, value: -6, to: day)!
        let to = cal.date(byAdding: .hour, value: 12, to: day)!
        let d = HKSampleQueryDescriptor(
            predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: HKQuery.predicateForSamples(withStart: from, end: to))],
            sortDescriptors: [SortDescriptor(\.startDate)])
        let asleep = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let intervals = try await d.result(for: store)
            .filter { asleep.contains($0.value) && $0.startDate >= from && $0.startDate < to }
            .map { ($0.startDate, $0.endDate) }
        var merged: [(Date, Date)] = []
        for iv in intervals.sorted(by: { $0.0 < $1.0 }) {
            if let last = merged.last, iv.0 <= last.1 { merged[merged.count - 1].1 = max(last.1, iv.1) }
            else { merged.append(iv) }
        }
        return merged.reduce(0) { $0 + $1.1.timeIntervalSince($1.0) } / 3600
    }

    // MARK: Writing weigh-ins

    /// Saves a weigh-in (and body fat, if known) to Apple Health when that's switched on.
    func saveWeighIn(lbs: Double, bodyFat: Double?, at date: Date = Date()) {
        guard Self.writeWeight, HKHealthStore.isHealthDataAvailable() else { return }
        var samples: [HKQuantitySample] = [
            HKQuantitySample(type: HKQuantityType(.bodyMass), quantity: HKQuantity(unit: .pound(), doubleValue: lbs), start: date, end: date)
        ]
        if let bf = bodyFat, bf > 0, bf < 80 {
            samples.append(HKQuantitySample(type: HKQuantityType(.bodyFatPercentage),
                                            quantity: HKQuantity(unit: .percent(), doubleValue: bf / 100), start: date, end: date))
        }
        store.save(samples) { _, error in
            #if DEBUG
            if let error { print("Couldn't save to Apple Health: \(error)") }
            #endif
        }
    }
}

/// Settings section for Apple Health.
struct HealthSyncSettings: View {
    @ObservedObject private var sync = HealthSync.shared
    @AppStorage(HealthSync.enabledKey) private var enabled = false
    @AppStorage(HealthSync.writeWeightKey) private var writeWeight = false
    @AppStorage(HealthSync.importWeightKey) private var importWeight = true

    var body: some View {
        Section {
            Toggle("Read from Apple Health", isOn: $enabled)
                .onChange(of: enabled) { _, on in
                    guard on else { return }
                    Task {
                        if await sync.authorise() {
                            sync.startBackgroundObservers()
                            await sync.sync(days: 30)
                        } else { enabled = false }
                    }
                }
            if enabled {
                Toggle("Include weight and body fat from Health", isOn: $importWeight)
                Menu {
                    Button("Last 30 days") { Task { await sync.sync(days: 30) } }
                    Button("Last 90 days") { Task { await sync.sync(days: 90) } }
                    Button("Last year") { Task { await sync.sync(days: 365) } }
                    Button("Last 2 years") { Task { await sync.sync(days: 730) } }
                    Button("Last 5 years") { Task { await sync.sync(days: 1826) } }
                } label: {
                    HStack {
                        Text("Sync history now…")
                        if sync.busy { Spacer(); Text(sync.progress ?? "").font(.caption).foregroundStyle(.secondary); ProgressView() }
                    }
                }
                .disabled(sync.busy)
                if let l = sync.lastSync {
                    LabeledContent("Last sync", value: l.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                }
            }
            Toggle("Save scale weigh-ins to Apple Health", isOn: $writeWeight)
                .onChange(of: writeWeight) { _, on in
                    if on { Task { if !(await sync.authorise()) { writeWeight = false } } }
                }
            if let s = sync.status { Text(s).font(.callout) }
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Reads steps, active energy, exercise minutes, resting heart rate, HRV, sleep, workouts, and (if switched on) weight and body fat whenever you open the app. This replaces the Shortcut, so you can turn its automation off. Syncing history again is safe: each day is replaced, not added twice. Keep the app open while a long sync runs. If INSMART already puts your weight in Health, don't also save scale weigh-ins to Health, or you'll get duplicates.")
        }
    }
}
