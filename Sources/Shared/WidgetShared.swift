import Foundation
import AppIntents
import WidgetKit

/// Shared between the app and its widgets through the App Group.
/// The app writes today's numbers; widgets read them. Water added from a
/// widget is kept as "pending" until the app next opens and saves it.
enum SharedStore {
    static let group = "group.uk.teampr.fitness"
    static var defaults: UserDefaults? { UserDefaults(suiteName: group) }
    private static let snapshotKey = "widgetSnapshot"
    private static let pendingKey = "pendingWater"
    private static let pendingDateKey = "pendingWaterDate"

    static func isoDate(_ d: Date = Date()) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_GB_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    static func load() -> WidgetSnapshot? {
        guard let data = defaults?.data(forKey: snapshotKey) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }

    static func save(_ s: WidgetSnapshot) {
        if let data = try? JSONEncoder().encode(s) { defaults?.set(data, forKey: snapshotKey) }
    }

    /// Water added from a widget that the app hasn't saved yet.
    static var pending: (iso: String, ml: Int)? {
        guard let d = defaults, let iso = d.string(forKey: pendingDateKey) else { return nil }
        let ml = d.integer(forKey: pendingKey)
        return ml == 0 ? nil : (iso, ml)
    }

    static func addPending(_ ml: Int) {
        guard let d = defaults else { return }
        let today = isoDate()
        let current = d.string(forKey: pendingDateKey) == today ? d.integer(forKey: pendingKey) : 0
        d.set(today, forKey: pendingDateKey)
        d.set(current + ml, forKey: pendingKey)
        if var s = load(), s.iso == today {
            s.waterMl = max(0, s.waterMl + Double(ml))
            save(s)
        }
    }

    /// Hands the pending water to the app and clears it.
    static func takePending() -> (iso: String, ml: Int)? {
        guard let p = pending else { return nil }
        defaults?.set(0, forKey: pendingKey)
        return p
    }

    /// Puts water back if the app couldn't save it.
    static func restorePending(_ p: (iso: String, ml: Int)) {
        guard let d = defaults else { return }
        let current = d.string(forKey: pendingDateKey) == p.iso ? d.integer(forKey: pendingKey) : 0
        d.set(p.iso, forKey: pendingDateKey)
        d.set(current + p.ml, forKey: pendingKey)
    }
}

struct WidgetSnapshot: Codable {
    var iso: String
    var eaten: Double
    var target: Double
    var protein: Double
    var proteinTarget: Double
    var fibre: Double
    var fibreTarget: Double
    var waterMl: Double
    var waterTarget: Double
    var steps: Double
    var stepTarget: Double
    var weight: Double?
    var trend: Double?
    var updated: Date
    /// Calories saved (or over) so far this week, and what today could be with them spread out.
    var weekBanked: Double? = nil
    var weekTodayWithBank: Double? = nil
    var weekDaysLeft: Int? = nil

    var left: Double { target - eaten }

    /// The same targets with nothing logged, for after midnight before the app opens.
    func newDay(_ iso: String) -> WidgetSnapshot {
        var s = self
        s.iso = iso; s.eaten = 0; s.protein = 0; s.fibre = 0; s.waterMl = 0; s.steps = 0
        return s
    }

    static let placeholder = WidgetSnapshot(iso: SharedStore.isoDate(), eaten: 1240, target: 2100, protein: 112, proteinTarget: 170,
                                            fibre: 18, fibreTarget: 30, waterMl: 1500, waterTarget: 3000, steps: 6200, stepTarget: 8000,
                                            weight: nil, trend: nil, updated: Date())
}

/// The water buttons on the widgets.
struct AddWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Add water"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Millilitres") var ml: Int

    init() { ml = 250 }
    init(ml: Int) { self.ml = ml }

    func perform() async throws -> some IntentResult {
        SharedStore.addPending(ml)
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}
