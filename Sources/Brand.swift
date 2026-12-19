import SwiftUI
import UIKit

private func dynamicColor(light: UInt32, dark: UInt32) -> Color {
    Color(UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
    })
}

private func dynamicUIColor(light: UInt32, dark: UInt32) -> UIColor {
    UIColor { traits in
        let hex = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
/// The app's warm and friendly palette. One warm accent (terracotta coral) plus
/// distinct, softened colours per measure, adapting to both light and dark mode.
extension ShapeStyle where Self == Color {
    /// Terracotta coral: the main accent, success, selected tab.
    static var brand: Color { dynamicColor(light: 0xD46B4C, dark: 0xE88B6E) }
    /// App background: soft cream in light mode, warm charcoal in dark mode.
    static var brandBackground: Color { dynamicColor(light: 0xFAF6F0, dark: 0x171412) }
    /// Cards and list rows: warm white in light mode, warm umber in dark mode.
    static var brandCard: Color { dynamicColor(light: 0xFFFFFF, dark: 0x241F1B) }
    /// Hairlines and empty tracks.
    static var brandLine: Color { dynamicColor(light: 0xEAE1D6, dark: 0x38312B) }
    /// Secondary text on cards.
    static var brandMuted: Color { dynamicColor(light: 0x7D7268, dark: 0xB5A99D) }
    /// Measures
    static var protein: Color { dynamicColor(light: 0x4A7FB5, dark: 0x7DAEE0) }
    static var fibre: Color { dynamicColor(light: 0xC7882A, dark: 0xE5B05C) }
    static var water: Color { dynamicColor(light: 0x2E969C, dark: 0x66C4C8) }
    static var steps: Color { dynamicColor(light: 0x8369B8, dark: 0xB69CE0) }
    /// Over target, heart.
    static var over: Color { dynamicColor(light: 0xC94A4A, dark: 0xEC7A7A) }
    /// Soft warm shadow for cards (subtle in light mode, clear in dark mode).
    static var brandShadow: Color {
        Color(UIColor { traits in
                traits.userInterfaceStyle == .dark
                    ? UIColor(white: 0, alpha: 0.25)
                    : UIColor(red: 0x5A / 255, green: 0x42 / 255, blue: 0x30 / 255, alpha: 0.06)
        })
}

}
/// A list row icon on a soft tinted tile, with rounded corners.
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
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(colour)
                    .frame(width: 34, height: 34)
                    .background(colour.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
        }
    }
}

/// A card: generous rounded panel with a soft warm shadow.
struct CardStyle: ViewModifier {
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.brandCard)
                    .shadow(color: .brandShadow, radius: 10, x: 0, y: 4)
            )
    }
}

extension View {
    func card(padding: CGFloat = 18) -> some View { modifier(CardStyle(padding: padding)) }
}

enum Brand {
    static let name = "PR Weight and Fitness"

/// Adaptive warm navigation and tab bars with rounded titles, applied once at launch.
    static func applyAppearance() {

let bg = dynamicUIColor(light: 0xFAF6F0, dark: 0x171412)
let bar = dynamicUIColor(light: 0xFFFFFF, dark: 0x1F1B18)
let accent = dynamicUIColor(light: 0xD46B4C, dark: 0xE88B6E)
let muted = dynamicUIColor(light: 0x7D7268, dark: 0xB5A99D)
let hairline = dynamicUIColor(light: 0xEAE1D6, dark: 0x38312B)
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = bg
        nav.shadowColor = .clear
        nav.titleTextAttributes = [
                .foregroundColor: UIColor.label,
                .font: UIFont.rounded(size: 18, weight: .semibold)
        ]
        nav.largeTitleTextAttributes = [
                .foregroundColor: UIColor.label,
                .font: UIFont.rounded(size: 32, weight: .bold)
        ]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = bar
        tab.shadowColor = hairline
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.selected.iconColor = accent
            item.selected.titleTextAttributes = [
                    .foregroundColor: accent,
                    .font: UIFont.rounded(size: 10, weight: .semibold)
            ]
            item.normal.iconColor = muted
            item.normal.titleTextAttributes = [
                    .foregroundColor: muted,
                    .font: UIFont.rounded(size: 10, weight: .medium)
            ]
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        UITableViewCell.appearance().backgroundColor = dynamicUIColor(light: 0xFFFFFF, dark: 0x241F1B)
    }
}

private extension UIFont {
    static func rounded(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        guard let desc = base.fontDescriptor.withDesign(.rounded) else { return base }
        return UIFont(descriptor: desc, size: size)
    }
}

/// Warm list background adapting to light and dark mode.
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
        HStack(spacing: 14) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(width: 52, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                (Text("PR ").foregroundStyle(.primary) + Text("Weight and Fitness").foregroundStyle(.brand))
                    .font(.system(.headline, design: .rounded).weight(.heavy))
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.brandMuted)
            }
            Spacer()
        }
        .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4))
    }
}
