import SwiftUI

/// This week's goals as a grid, with a link to badges.
struct RewardsSection: View {
    let a: ProgressData.Achievements

    static let goals: [(key: String, title: String, icon: String)] = [
        ("calories", "Calories on target", "flame"),
        ("protein", "Protein", "bolt.heart"),
        ("fibre", "Fibre", "leaf"),
        ("steps", "Steps", "figure.walk"),
        ("water", "Water", "drop"),
        ("workout", "Workout", "dumbbell"),
    ]

    var body: some View {
        Section {
            let _ = { UserDefaults.standard.set(a.weekScore, forKey: "weekScore"); UserDefaults.standard.set(a.weekMax, forKey: "weekMax") }()
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(a.weekScore)")
                    .scaledFont(36, weight: .bold, design: .rounded, relativeTo: .largeTitle)
                    .foregroundStyle(Color.brand)
                Text("of \(a.weekMax) goals hit in the last 7 days")
                    .foregroundStyle(Color.brandMuted)
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 10) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(a.week) { d in
                        Text(dayLetter(d.iso))
                            .font(.system(.caption2, design: .rounded).weight(.semibold))
                            .foregroundStyle(Color.brandMuted)
                    }
                }
                ForEach(Self.goals, id: \.key) { g in
                    GridRow {
                        Image(systemName: g.icon)
                            .foregroundStyle(Color.brandMuted)
                            .frame(width: 24)
                        ForEach(a.week) { d in
                            Circle()
                                .fill(d.hit(g.key) ? Color.brand : Color.brandLine)
                                .frame(width: 18, height: 18)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            NavigationLink {
                BadgesView(badges: a.badges)
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Badges · \(a.earned) of \(a.badges.count)")
                        .font(.system(.subheadline, design: .rounded).weight(.semibold))
                    HStack(spacing: 10) {
                        ForEach(Array(a.badges.sorted { $0.earned && !$1.earned }.prefix(5))) { b in BadgeMedal(badge: b, size: 44) }
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("This week")
                .font(.system(.footnote, design: .rounded).weight(.semibold))
        } footer: {
            Text("Rows: calories on target, protein, fibre, steps, water, workout. Protein and fibre count when you reach 90% of the target, on days with at least 800 kcal logged.")
        }
    }

    private func dayLetter(_ iso: String) -> String {
        guard let d = Parse.isoDate(iso) else { return "" }
        return String(d.formatted(.dateTime.weekday(.narrow)))
    }
}

struct BadgesView: View {
    let badges: [ProgressData.Achievements.Badge]
    private let cols = [GridItem(.adaptive(minimum: 100), spacing: 14)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 14) {
                ForEach(badges.sorted { $0.earned && !$1.earned }) { b in
                    VStack(spacing: 8) {
                        BadgeMedal(badge: b, size: 60)
                        Text(b.title)
                            .font(.system(.caption, design: .rounded).weight(.semibold))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(b.earned ? Color.primary : Color.brandMuted)
                        Text(b.detail)
                            .font(.caption2)
                            .foregroundStyle(Color.brandMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 138)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Color.brandCard)
                            .shadow(color: .brandShadow, radius: 8, x: 0, y: 3)
                    )
                }
            }
            .padding()
        }
        .background(Color.brandBackground)
        .navigationTitle("Badges")
    }
}

/// A badge as a line icon in a ring: terracotta when earned, soft sand when not.
struct BadgeMedal: View {
    let badge: ProgressData.Achievements.Badge
    var size: CGFloat = 56

    static func symbol(_ id: String) -> String {
        switch id {
        case "first-weigh": return "scalemass"
        case "weigh-7": return "calendar.badge.checkmark"
        case "log-7": return "list.bullet.clipboard"
        case "log-30": return "calendar"
        case "log-100": return "rosette"
        case "cal-7": return "target"
        case "protein-7": return "bolt.fill"
        case "fibre-7": return "leaf.fill"
        case "steps-10k": return "shoeprints.fill"
        case "steps-7": return "figure.walk"
        case "water-7": return "drop.fill"
        case "water-30": return "drop.circle"
        case "workouts-10": return "dumbbell.fill"
        case "workouts-50": return "trophy.fill"
        case "lost-5": return "star.fill"
        case "lost-14": return "medal.fill"
        case "lost-28": return "flame.fill"
        case "lost-42": return "arrow.down.circle.fill"
        case "goal": return "flag.checkered"
        default: return "seal"
        }
    }

    var body: some View {
        let tint: Color = badge.earned ? .brand : Color.brandMuted.opacity(0.6)
        Image(systemName: Self.symbol(badge.id))
            .scaledFont(size * 0.38, weight: .semibold, design: .rounded, relativeTo: .body, cap: size * 0.5)
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(badge.earned ? Color.brand.opacity(0.14) : Color.brandBackground, in: Circle())
            .overlay(Circle().stroke(badge.earned ? Color.brand : Color.brandLine, lineWidth: 2))
            .accessibilityLabel("\(badge.title)\(badge.earned ? ", earned" : ", not yet")")
    }
}
