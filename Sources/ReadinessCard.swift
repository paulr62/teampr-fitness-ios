import SwiftUI

/// The result of getReadiness.
struct ReadinessReport: Decodable {
    let enough: Bool
    let level: String
    let score: Double
    let headline: String
    let detail: String
    let factors: [ReadinessFactor]
}

struct ReadinessFactor: Decodable {
    let key: String
    let label: String
    let value: Double?
    let usual: Double?
    let effect: Int

    var valueText: String? { value.map { text($0) } }
    var usualText: String? { usual.map { "usual " + text($0) } }

    private func text(_ n: Double) -> String {
        switch key {
        case "sleep": return Fmt.hoursMinutes(n)
        case "hrv": return "\(Int(n.rounded())) ms"
        case "rhr": return "\(Int(n.rounded())) bpm"
        default: return "\(Int(n.rounded())) min"
        }
    }
}

/// How ready the person is today. Shows nothing while loading, on error, or without any watch data.
struct ReadinessCard: View {
    let iso: String
    @State private var report: ReadinessReport?
    @State private var loadedIso = ""

    init(iso: String) {
        self.iso = iso
    }

    var body: some View {
        // A real container, not a Group, so the task still runs while there is nothing to show.
        VStack(spacing: 0) {
            if let report {
                if report.enough {
                    ReadinessSummary(report: report)
                } else if !report.factors.isEmpty {
                    Text(report.headline)
                        .font(.footnote)
                        .foregroundStyle(Color.brandMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            }
        }
        .task(id: iso) { await load() }
        .onReceive(NotificationCenter.default.publisher(for: HealthSync.syncedNotification)) { _ in
            Task { await load() }
        }
    }

    @MainActor private func load() async {
        let day = iso
        if loadedIso != day { report = nil }
        let fresh = try? await API.call("getReadiness", [day], as: ReadinessReport.self)
        if Task.isCancelled || day != iso { return }
        report = fresh
        loadedIso = day
    }
}

private struct ReadinessSummary: View {
    let report: ReadinessReport
    @ScaledMetric(relativeTo: .caption) private var chipWidth: CGFloat = 128

    private var tint: Color {
        switch report.level {
        case "go": return .brand
        case "easy": return .water
        default: return .fibre
        }
    }

    private var symbol: String {
        switch report.level {
        case "go": return "bolt.heart"
        case "easy": return "leaf"
        default: return "gauge.with.dots.needle.50percent"
        }
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: min(chipWidth, 260)), spacing: 8, alignment: .top)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .scaledFont(17, weight: .semibold, relativeTo: .headline, cap: 24)
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(tint.opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(report.headline)
                        .font(.system(.headline, design: .rounded))
                    Text(report.detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.brandMuted)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(report.factors, id: \.key) { ReadinessChip(factor: $0) }
            }
        }
        .card()
    }
}

private struct ReadinessChip: View {
    let factor: ReadinessFactor

    private var arrow: String {
        if factor.effect > 0 { return "arrow.up" }
        return factor.effect < 0 ? "arrow.down" : "minus"
    }

    private var arrowTint: Color {
        if factor.effect > 0 { return .brand }
        return factor.effect < 0 ? .fibre : .brandMuted
    }

    private var meaning: String {
        if factor.effect > 0 { return "helps today" }
        return factor.effect < 0 ? "holds you back today" : "no change"
    }

    private var title: String {
        guard let v = factor.valueText else { return factor.label }
        return "\(factor.label) \(v)"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: arrow)
                .font(.caption.weight(.bold))
                .foregroundStyle(arrowTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                if let usual = factor.usualText {
                    Text(usual)
                        .font(.caption2)
                        .foregroundStyle(Color.brandMuted)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(arrowTint.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title, factor.usualText, meaning].compactMap { $0 }.joined(separator: ", "))
    }
}
