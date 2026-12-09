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
            HStack(alignment: .firstTextBaseline) {
                Text("\(a.weekScore)").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(Color.brand)
                Text("of \(a.weekMax) goals hit in the last 7 days").foregroundStyle(.secondary)
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 8) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    ForEach(a.week) { d in
                        Text(dayLetter(d.iso)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                ForEach(Self.goals, id: \.key) { g in
                    GridRow {
                        Image(systemName: g.icon).foregroundStyle(.secondary).frame(width: 24)
                        ForEach(a.week) { d in
                            Circle()
                                .fill(d.hit(g.key) ? Color.brand : Color.secondary.opacity(0.18))
                                .frame(width: 18, height: 18)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity)
            NavigationLink {
                BadgesView(badges: a.badges)
            } label: {
                Label("Badges: \(a.earned) of \(a.badges.count) earned", systemImage: "medal")
            }
        } header: {
            Text("This week")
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
    private let cols = [GridItem(.adaptive(minimum: 100), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: cols, spacing: 12) {
                ForEach(badges.sorted { $0.earned && !$1.earned }) { b in
                    VStack(spacing: 6) {
                        Text(b.icon).font(.system(size: 38))
                            .grayscale(b.earned ? 0 : 1).opacity(b.earned ? 1 : 0.35)
                        Text(b.title).font(.caption.weight(.bold)).multilineTextAlignment(.center)
                        Text(b.detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 130)
                    .padding(8)
                    .background(Color.brandCard, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(b.earned ? Color.brand : .clear, lineWidth: 1.5))
                }
            }
            .padding()
        }
        .background(Color.brandBackground)
        .navigationTitle("Badges")
    }
}
