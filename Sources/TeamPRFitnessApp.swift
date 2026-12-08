import SwiftUI
import SwiftData

@main
struct TeamPRFitnessApp: App {
    init() { Brand.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .preferredColorScheme(.dark)
                .tint(.brand)
        }
        .modelContainer(AppData.container)
    }
}

struct RootView: View {
    var body: some View {
        TabView {
            TodayView()
                .tabItem { Label("Today", systemImage: "sun.max") }
            WeighInView()
                .tabItem { Label("Weigh in", systemImage: "scalemass") }
            ProgressTab()
                .tabItem { Label("Progress", systemImage: "chart.line.downtrend.xyaxis") }
            MounjaroTab()
                .tabItem { Label("Mounjaro", systemImage: "syringe") }
            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
        }
    }
}

extension Data {
    var hex: String { map { String(format: "%02X", $0) }.joined(separator: " ") }
}
