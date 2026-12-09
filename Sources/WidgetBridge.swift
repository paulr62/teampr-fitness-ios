import Foundation
import WidgetKit

/// The app's side of the widgets: publish today's numbers, and save water
/// that was added from a widget.
enum WidgetBridge {
    static func publish(_ d: UserData, iso: String) {
        var water = d.water?.ml ?? 0
        if let p = SharedStore.pending, p.iso == iso { water += Double(p.ml) }
        let s = WidgetSnapshot(
            iso: iso, eaten: d.consumedCalories, target: d.dayTarget,
            protein: d.consumedProtein, proteinTarget: d.targetProtein ?? 0,
            fibre: d.consumedFiber, fibreTarget: d.targetFiber ?? 0,
            waterMl: water, waterTarget: d.water?.target ?? 2500,
            steps: d.health?.steps ?? 0, stepTarget: d.targetSteps ?? 8000,
            weight: d.weight?.latest, trend: d.trend?.value, updated: Date(),
            weekBanked: d.weekBudget.map { $0.loggedDays > 0 ? $0.banked : 0 },
            weekTodayWithBank: d.weekBudget?.todayWithBank,
            weekDaysLeft: d.weekBudget?.remainingDays)
        SharedStore.save(s)
        WidgetCenter.shared.reloadAllTimelines()
        WatchBridge.shared.send(s)
    }

    /// Saves widget water to the app's data. Returns true if anything was saved.
    @discardableResult
    static func flushPendingWater() async -> Bool {
        guard API.isConfigured, let p = SharedStore.takePending() else { return false }
        do {
            try await API.run("addWater", [p.ml, p.iso])
            return true
        } catch {
            SharedStore.restorePending(p)
            return false
        }
    }
}
