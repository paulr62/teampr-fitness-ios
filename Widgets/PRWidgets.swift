import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Colours (same as the app)

private enum W {
    static let lime = Color(red: 232 / 255, green: 139 / 255, blue: 110 / 255)
    static let bg = Color(red: 23 / 255, green: 20 / 255, blue: 18 / 255)
    static let card = Color(red: 36 / 255, green: 31 / 255, blue: 27 / 255)
    static let water = Color(red: 102 / 255, green: 196 / 255, blue: 200 / 255)
}

private func n(_ v: Double) -> String { Int(v.rounded()).formatted() }

// MARK: - Timeline

struct Entry: TimelineEntry {
    let date: Date
    let s: WidgetSnapshot
    /// False before the app has ever written anything.
    let hasData: Bool
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), s: .placeholder, hasData: true) }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(context.isPreview && SharedStore.load() == nil ? placeholder(in: context) : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let now = Date()
        var entries = [entry(at: now)]
        // A fresh, empty day at midnight, before the app has opened.
        if let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime) {
            entries.append(entry(at: midnight.addingTimeInterval(1)))
        }
        let refresh = now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    private func entry(at date: Date) -> Entry {
        guard let saved = SharedStore.load() else { return Entry(date: date, s: .placeholder.newDay(SharedStore.isoDate(date)), hasData: false) }
        let iso = SharedStore.isoDate(date)
        return Entry(date: date, s: saved.iso == iso ? saved : saved.newDay(iso), hasData: true)
    }
}

// MARK: - Pieces

private struct CalorieRing: View {
    let s: WidgetSnapshot
    var size: CGFloat = 86

    var body: some View {
        let over = s.left < 0
        ZStack {
            Circle().stroke(Color.white.opacity(0.12), lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: min(1, s.target > 0 ? s.eaten / s.target : 0))
                .stroke(over ? Color(red: 236 / 255, green: 122 / 255, blue: 122 / 255) : W.lime, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text(n(abs(s.left)))
                    .font(.system(size: size * 0.25, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.6).lineLimit(1)
                    .foregroundStyle(.white)
                Text(over ? "kcal over" : "kcal left")
                    .font(.system(size: size * 0.11, weight: .semibold))
                    .foregroundStyle(over ? .red : .secondary)
            }
            .padding(size * 0.14)
        }
        .frame(width: size, height: size)
    }
}

private struct Bar: View {
    let label: String
    let value: String
    let progress: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Text(value).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(color).frame(width: g.size.width * min(1, max(0, progress)))
                }
            }
            .frame(height: 5)
        }
    }
}

private struct WaterButton: View {
    let ml: Int
    var body: some View {
        Button(intent: AddWaterIntent(ml: ml)) {
            Text("+\(ml)")
                .font(.caption.weight(.bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(W.water.opacity(0.25), in: Capsule())
                .foregroundStyle(W.water)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Today widget

struct TodayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        let s = entry.s
        switch family {
        case .accessoryCircular:
            Gauge(value: min(s.eaten, max(1, s.target)), in: 0...max(1, s.target)) {
                Image(systemName: "flame")
            } currentValueLabel: {
                Text(n(max(0, s.left))).minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircular)
            .widgetAccentable()
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                Text("\(n(max(0, s.left))) kcal left").font(.headline).widgetAccentable()
                Text("Protein \(n(s.protein))/\(n(s.proteinTarget)) g")
                Text("Water \(String(format: "%.1f", s.waterMl / 1000)) L · \(n(s.steps)) steps")
            }
            .font(.caption)
        case .accessoryInline:
            Text(s.left >= 0 ? "\(n(s.left)) kcal left" : "\(n(-s.left)) kcal over")
        case .systemMedium:
            HStack(spacing: 14) {
                CalorieRing(s: s, size: 112)
                VStack(spacing: 7) {
                    Bar(label: "Protein", value: "\(n(s.protein))/\(n(s.proteinTarget)) g",
                        progress: s.proteinTarget > 0 ? s.protein / s.proteinTarget : 0, color: Color(red: 125 / 255, green: 174 / 255, blue: 224 / 255))
                    Bar(label: "Fibre", value: "\(n(s.fibre))/\(n(s.fibreTarget)) g",
                        progress: s.fibreTarget > 0 ? s.fibre / s.fibreTarget : 0, color: Color(red: 229 / 255, green: 176 / 255, blue: 92 / 255))
                    Bar(label: "Steps", value: n(s.steps),
                        progress: s.stepTarget > 0 ? s.steps / s.stepTarget : 0, color: Color(red: 182 / 255, green: 156 / 255, blue: 224 / 255))
                    Bar(label: "Water", value: String(format: "%.1f / %.1f L", s.waterMl / 1000, s.waterTarget / 1000),
                        progress: s.waterTarget > 0 ? s.waterMl / s.waterTarget : 0, color: W.water)
                    HStack(spacing: 6) { WaterButton(ml: 250); WaterButton(ml: 500) }
                }
            }
            .overlay(alignment: .topLeading) { if !entry.hasData { openPrompt } }
        default:
            VStack(spacing: 6) {
                CalorieRing(s: s, size: 92)
                Text("P \(n(s.protein))/\(n(s.proteinTarget)) g")
                    .font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
            .overlay(alignment: .topLeading) { if !entry.hasData { openPrompt } }
        }
    }

    private var openPrompt: some View {
        Text("Open the app once").font(.system(size: 9, weight: .semibold)).foregroundStyle(.orange)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PRToday", provider: Provider()) { entry in
            TodayWidgetView(entry: entry)
                .containerBackground(for: .widget) { W.bg }
        }
        .configurationDisplayName("Today")
        .description("Calories left, with protein, fibre, steps and water.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: - Water widget

struct WaterWidgetView: View {
    let entry: Entry

    var body: some View {
        let s = entry.s
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: min(1, s.waterTarget > 0 ? s.waterMl / s.waterTarget : 0))
                    .stroke(W.water, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Image(systemName: "drop.fill").font(.caption).foregroundStyle(W.water)
                    Text(String(format: "%.1f L", s.waterMl / 1000))
                        .font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(String(format: "of %.1f", s.waterTarget / 1000)).font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 78, height: 78)
            HStack(spacing: 6) { WaterButton(ml: 250); WaterButton(ml: 500) }
        }
    }
}

struct WaterWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "PRWater", provider: Provider()) { entry in
            WaterWidgetView(entry: entry)
                .containerBackground(for: .widget) { W.bg }
        }
        .configurationDisplayName("Water")
        .description("Today's water, with buttons to add a glass.")
        .supportedFamilies([.systemSmall])
    }
}

@main
struct PRWidgetBundle: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        WaterWidget()
    }
}
