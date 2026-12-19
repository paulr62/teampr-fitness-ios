import WidgetKit
import SwiftUI

// Watch face complications. The Watch app saves today's figures in the shared
// App Group whenever the iPhone sends them; these read that.

private let lime = Color(red: 232 / 255, green: 139 / 255, blue: 110 / 255)
private let waterBlue = Color(red: 102 / 255, green: 196 / 255, blue: 200 / 255)
private func n(_ v: Double) -> String { Int(v.rounded()).formatted() }

struct CEntry: TimelineEntry {
    let date: Date
    let s: WidgetSnapshot
}

struct CProvider: TimelineProvider {
    func placeholder(in context: Context) -> CEntry { CEntry(date: Date(), s: .placeholder) }
    func getSnapshot(in context: Context, completion: @escaping (CEntry) -> Void) { completion(entry(Date())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CEntry>) -> Void) {
        let now = Date()
        var entries = [entry(now)]
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) {
            entries.append(entry(midnight.addingTimeInterval(1)))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(30 * 60))))
    }
    private func entry(_ date: Date) -> CEntry {
        let iso = SharedStore.isoDate(date)
        guard let s = SharedStore.load() else { return CEntry(date: date, s: .placeholder.newDay(iso)) }
        return CEntry(date: date, s: s.iso == iso ? s : s.newDay(iso))
    }
}

struct CaloriesComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CEntry

    var body: some View {
        let s = entry.s
        let left = max(0, s.left)
        switch family {
        case .accessoryCorner:
            Text(n(left))
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .widgetLabel {
                    Gauge(value: min(s.eaten, max(1, s.target)), in: 0...max(1, s.target)) { Text("kcal") }
                        .tint(lime)
                }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("\(n(left)) kcal left").font(.headline).widgetAccentable()
                Text("Protein \(n(s.protein))/\(n(s.proteinTarget)) g").font(.caption)
                Text(String(format: "Water %.1f/%.1f L", s.waterMl / 1000, s.waterTarget / 1000)).font(.caption)
            }
        case .accessoryInline:
            Text(s.left >= 0 ? "\(n(s.left)) kcal left" : "\(n(-s.left)) kcal over")
        default:
            Gauge(value: min(s.eaten, max(1, s.target)), in: 0...max(1, s.target)) {
                Image(systemName: "flame")
            } currentValueLabel: {
                Text(n(left)).minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircular)
            .tint(lime)
            .widgetAccentable()
        }
    }
}

struct WaterComplicationView: View {
    let entry: CEntry
    var body: some View {
        let s = entry.s
        Gauge(value: min(s.waterMl, max(1, s.waterTarget)), in: 0...max(1, s.waterTarget)) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Text(String(format: "%.1f", s.waterMl / 1000)).minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircular)
        .tint(waterBlue)
        .widgetAccentable()
    }
}

struct CaloriesComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PRCalories", provider: CProvider()) { e in
            CaloriesComplicationView(entry: e).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Calories left")
        .description("Calories left today.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

struct WaterComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PRWaterWatch", provider: CProvider()) { e in
            WaterComplicationView(entry: e).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Water")
        .description("Water so far today, in litres.")
        .supportedFamilies([.accessoryCircular])
    }
}

struct ProteinComplicationView: View {
    let entry: CEntry
    var body: some View {
        let s = entry.s
        Gauge(value: min(s.protein, max(1, s.proteinTarget)), in: 0...max(1, s.proteinTarget)) {
            Text("P")
        } currentValueLabel: {
            Text(n(s.protein)).minimumScaleFactor(0.5)
        }
        .gaugeStyle(.accessoryCircular)
        .tint(lime)
        .widgetAccentable()
    }
}

struct ProteinComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PRProtein", provider: CProvider()) { e in
            ProteinComplicationView(entry: e).containerBackground(for: .widget) { Color.clear }
        }
        .configurationDisplayName("Protein")
        .description("Protein so far today, in grams.")
        .supportedFamilies([.accessoryCircular])
    }
}

@main
struct PRComplicationBundle: WidgetBundle {
    var body: some Widget {
        CaloriesComplication()
        WaterComplication()
        ProteinComplication()
    }
}
