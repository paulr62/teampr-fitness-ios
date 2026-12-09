import SwiftUI

/// Nutrient density: how much protein and fibre a food gives for its calories.
/// Score 0–100: protein per 100 kcal (10 g or more = 60 points) plus
/// fibre per 100 kcal (4 g or more = 40 points). The app only knows calories,
/// protein and fibre, so sugar, salt, fat and vitamins don't count.
enum Density {
    static func score(cals: Double, pro: Double, fib: Double) -> Int? {
        guard cals >= 5 else { return nil }
        let p = min(1, max(0, pro / cals * 100 / 10))
        let f = min(1, max(0, fib / cals * 100 / 4))
        return Int((p * 60 + f * 40).rounded())
    }

    static func grade(_ score: Int) -> String {
        switch score {
        case 70...: return "A"
        case 50..<70: return "B"
        case 30..<50: return "C"
        case 15..<30: return "D"
        default: return "E"
        }
    }

    static func color(_ grade: String) -> Color {
        switch grade {
        case "A": return .protein
        case "B": return .brand
        case "C": return .fibre
        case "D": return .over
        default: return Color(red: 0.79, green: 0.42, blue: 0.42)
        }
    }

    static func meaning(_ grade: String) -> String {
        switch grade {
        case "A": return "Very filling for the calories"
        case "B": return "Good protein or fibre for the calories"
        case "C": return "Average"
        case "D": return "Low in protein and fibre for the calories"
        default: return "Mostly energy: enjoy, but count it"
        }
    }
}

/// A small coloured grade letter.
struct DensityChip: View {
    let cals: Double, pro: Double, fib: Double
    var showScore = false

    var body: some View {
        if let s = Density.score(cals: cals, pro: pro, fib: fib) {
            let g = Density.grade(s)
            Text(showScore ? "\(g) · \(s)" : g)
                .font(.caption2.weight(.heavy))
                .foregroundStyle(.black)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Density.color(g), in: RoundedRectangle(cornerRadius: 4))
                .accessibilityLabel("Nutrient density \(g)")
        }
    }
}

/// Plan choice, shared by first-launch setup and Settings.
struct PlanChoice: Equatable {
    var plan = "lose"      // lose, maintain, glp1, "" (custom)
    var pace = "moderate"  // moderate, intense

    static let options: [(key: String, title: String, icon: String, detail: String)] = [
        ("lose", "Lose weight", "arrow.down.right.circle",
         "A daily calorie deficit. Moderate (500 kcal, about 1 lb a week) or intense (750 kcal, about 1½ lb a week)."),
        ("maintain", "Maintain weight", "equal.circle",
         "Eat at maintenance and stay within 3 lb of your goal weight. Good after you reach your goal."),
        ("glp1", "Support GLP-1", "syringe",
         "For Mounjaro, Wegovy or Ozempic. A small deficit, with the focus on protein, fibre and eating enough to keep muscle."),
        ("", "Custom", "slider.horizontal.3",
         "Set your own daily deficit."),
    ]
}

struct PlanPicker: View {
    @Binding var choice: PlanChoice

    var body: some View {
        ForEach(PlanChoice.options, id: \.key) { o in
            Button { choice.plan = o.key } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: choice.plan == o.key ? "checkmark.circle.fill" : o.icon)
                        .font(.title2)
                        .foregroundStyle(choice.plan == o.key ? Color.brand : .secondary)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(o.title).font(.headline).foregroundStyle(.primary)
                        Text(o.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
        }
        if choice.plan == "lose" {
            Picker("Speed", selection: $choice.pace) {
                Text("Moderate").tag("moderate")
                Text("Intense").tag("intense")
            }
            .pickerStyle(.segmented)
        }
    }
}
