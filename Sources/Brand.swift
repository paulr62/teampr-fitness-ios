import SwiftUI
import UIKit

private func rgb(_ hex: UInt32) -> Color {
    Color(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
}

/// The app's calmer palette. One accent (sage) plus one fixed colour per measure,
/// used the same way on every screen.
extension ShapeStyle where Self == Color {
    /// Sage: the main accent, success, selected tab.
    static var brand: Color { rgb(0xA8C97F) }
    /// App background.
    static var brandBackground: Color { rgb(0x0E1114) }
    /// Cards and list rows.
    static var brandCard: Color { rgb(0x161A1F) }
    /// Hairlines and empty tracks.
    static var brandLine: Color { rgb(0x262C33) }
    /// Secondary text on cards.
    static var brandMuted: Color { rgb(0x9AA3AD) }
    /// Measures
    static var protein: Color { rgb(0x7FA7E0) }
    static var fibre: Color { rgb(0xD9A55B) }
    static var water: Color { rgb(0x5FB8C2) }
    static var steps: Color { rgb(0xB39DDB) }
    /// Over target, heart.
    static var over: Color { rgb(0xE0876A) }
}

/// A list row icon on a soft tinted tile, as in the restyle.
struct IconLabel: View {
    let title: String
    let symbol: String
    var tint: Color? = nil

    init(_ title: String, _ symbol: String, tint: Color? = nil) {
        self.title = title; self.symbol = symbol; self.tint = tint
    }

    private var colour: Color {
        if let tint { return tint }
        let s = symbol
        if s.contains("heart") { return .over }
        if s.contains("pause") || s.contains("cart") || s.contains("trophy") { return .fibre }
        if s.contains("drop") || s.contains("snowflake") || s.contains("water") { return .water }
        if s.contains("chart") || s.contains("doc") || s.contains("bolt") { return .protein }
        if s.contains("figure") || s.contains("dumbbell") || s.contains("graduation") { return .steps }
        return .brand
    }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(colour)
                .frame(width: 32, height: 32)
                .background(colour.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).foregroundStyle(.primary)
        }
    }
}

/// A card: rounded panel on the dark background.
struct CardStyle: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.brandCard, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(CardStyle(padding: padding)) }
}

enum Brand {
    static let name = "PR Weight and Fitness"

    /// Dark bars with the brand green, applied once at launch.
    static func applyAppearance() {
        let bg = UIColor(red: 14 / 255, green: 17 / 255, blue: 20 / 255, alpha: 1)
        let bar = UIColor(red: 18 / 255, green: 22 / 255, blue: 26 / 255, alpha: 1)
        let green = UIColor(red: 168 / 255, green: 201 / 255, blue: 127 / 255, alpha: 1)

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = bg
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 17, weight: .semibold)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white,
                                        .font: UIFont.systemFont(ofSize: 32, weight: .bold)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = bar
        tab.shadowColor = UIColor(white: 1, alpha: 0.06)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.selected.iconColor = green
            item.selected.titleTextAttributes = [.foregroundColor: green]
            item.normal.iconColor = UIColor(red: 125 / 255, green: 135 / 255, blue: 146 / 255, alpha: 1)
            item.normal.titleTextAttributes = [.foregroundColor: UIColor(red: 125 / 255, green: 135 / 255, blue: 146 / 255, alpha: 1)]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        // List rows as cards on the dark background.
        UITableViewCell.appearance().backgroundColor = UIColor(red: 22 / 255, green: 26 / 255, blue: 31 / 255, alpha: 1)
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
