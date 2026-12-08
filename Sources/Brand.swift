import SwiftUI
import UIKit

/// Colours taken from the PR Weight and Fitness logo.
extension ShapeStyle where Self == Color {
    /// The lime green of the logo.
    static var brand: Color { Color(red: 148 / 255, green: 233 / 255, blue: 44 / 255) }
    /// Near-black background behind the logo.
    static var brandBackground: Color { Color(red: 11 / 255, green: 13 / 255, blue: 16 / 255) }
    /// Slightly lighter panel colour for cards and list rows.
    static var brandCard: Color { Color(red: 24 / 255, green: 27 / 255, blue: 33 / 255) }
}

enum Brand {
    static let name = "PR Weight and Fitness"

    /// Dark bars with the brand green, applied once at launch.
    static func applyAppearance() {
        let bg = UIColor(red: 11 / 255, green: 13 / 255, blue: 16 / 255, alpha: 1)
        let green = UIColor(red: 148 / 255, green: 233 / 255, blue: 44 / 255, alpha: 1)

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = bg
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white,
                                        .font: UIFont.systemFont(ofSize: 32, weight: .heavy).italic()]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = bg
        tab.shadowColor = UIColor(white: 1, alpha: 0.08)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.selected.iconColor = green
            item.selected.titleTextAttributes = [.foregroundColor: green]
            item.normal.iconColor = UIColor(white: 1, alpha: 0.55)
            item.normal.titleTextAttributes = [.foregroundColor: UIColor(white: 1, alpha: 0.55)]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

private extension UIFont {
    func italic() -> UIFont {
        guard let d = fontDescriptor.withSymbolicTraits([.traitItalic, .traitBold]) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}

/// Dark list background with slightly lighter rows, matching the logo tile.
struct BrandedList: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(Color.brandBackground)
    }
}

extension View {
    func brandedList() -> some View { modifier(BrandedList()) }
}

/// Logo header shown at the top of the Today screen.
struct BrandHeader: View {
    var subtitle: String
    var body: some View {
        HStack(spacing: 12) {
            Image("Logo").resizable().scaledToFit().frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                (Text("PR ").foregroundStyle(.white) + Text("Weight and Fitness").foregroundStyle(.brand))
                    .font(.headline.weight(.heavy).italic())
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 4))
    }
}
