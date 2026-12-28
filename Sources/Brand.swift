import SwiftUI
import UIKit

/// A colour with light, dark and increased-contrast versions (Apple's colour guidance asks
/// for all four). Every light-mode text colour here reaches at least 4.5:1 on the card colour.
private func dynamicUIColor(light: UInt32, dark: UInt32, lightHC: UInt32? = nil, darkHC: UInt32? = nil) -> UIColor {
    UIColor { traits in
        let high = traits.accessibilityContrast == .high
        let isDark = traits.userInterfaceStyle == .dark
        let hex = isDark ? (high ? (darkHC ?? dark) : dark) : (high ? (lightHC ?? light) : light)
        return UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

private func dynamicColor(light: UInt32, dark: UInt32, lightHC: UInt32? = nil, darkHC: UInt32? = nil) -> Color {
    Color(dynamicUIColor(light: light, dark: dark, lightHC: lightHC, darkHC: darkHC))
}

/// The app's warm and friendly palette. One warm accent (terracotta) plus a distinct
/// colour per measure, adapting to light, dark and Increase Contrast.
extension ShapeStyle where Self == Color {
    /// Terracotta: the accent, success, selected tab.
    static var brand: Color { dynamicColor(light: 0xB9532F, dark: 0xE88B6E, lightHC: 0xA9482A, darkHC: 0xF2A588) }
    /// Text and symbols placed on a solid brand-coloured fill.
    static var onBrand: Color { dynamicColor(light: 0xFFFFFF, dark: 0x1B1410) }
    /// App background: soft cream in light mode, warm charcoal in dark mode.
    static var brandBackground: Color { dynamicColor(light: 0xFAF6F0, dark: 0x171412, lightHC: 0xFFFFFF, darkHC: 0x000000) }
    /// Cards and list rows: warm white in light mode, warm umber in dark mode.
    static var brandCard: Color { dynamicColor(light: 0xFFFFFF, dark: 0x241F1B, lightHC: 0xFFFFFF, darkHC: 0x1C1815) }
    /// Hairlines and empty tracks.
    static var brandLine: Color { dynamicColor(light: 0xEAE1D6, dark: 0x38312B, lightHC: 0xC9BDB0, darkHC: 0x5A5048) }
    /// Secondary text on cards.
    static var brandMuted: Color { dynamicColor(light: 0x6E645B, dark: 0xB5A99D, lightHC: 0x5C534B, darkHC: 0xCFC4B8) }
    /// Measures
    static var protein: Color { dynamicColor(light: 0x3B6CA0, dark: 0x7DAEE0, lightHC: 0x2F5F92, darkHC: 0x9CC4EE) }
    static var fibre: Color { dynamicColor(light: 0x946112, dark: 0xE5B05C, lightHC: 0x8A5A10, darkHC: 0xF0C070) }
    static var water: Color { dynamicColor(light: 0x1D7278, dark: 0x66C4C8, lightHC: 0x16656A, darkHC: 0x8FD8DB) }
    static var steps: Color { dynamicColor(light: 0x7357A8, dark: 0xB69CE0, lightHC: 0x634A97, darkHC: 0xCDB8F0) }
    /// Over target, heart.
    static var over: Color { dynamicColor(light: 0xB23A3A, dark: 0xEC7A7A, lightHC: 0x9E2F2F, darkHC: 0xF59A9A) }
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
                .scaledFont(15, weight: .semibold, design: .rounded, relativeTo: .subheadline, cap: 21)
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

    /// Navigation and tab bars are left to the system, so on iOS 26 they get Liquid Glass and the
    /// scroll edge effect (Apple asks apps to remove custom bar backgrounds). On older iOS the
    /// navigation titles use the rounded design, still at Dynamic Type sizes.
    static func applyAppearance() {
        if #available(iOS 26, *) { return }
        let nav = UINavigationBarAppearance()
        nav.configureWithDefaultBackground()
        nav.titleTextAttributes = [.font: UIFont.rounded(.headline)]
        nav.largeTitleTextAttributes = [.font: UIFont.rounded(.largeTitle, weight: .bold)]
        UINavigationBar.appearance().standardAppearance = nav
        let edge = UINavigationBarAppearance()
        edge.configureWithTransparentBackground()
        edge.titleTextAttributes = nav.titleTextAttributes
        edge.largeTitleTextAttributes = nav.largeTitleTextAttributes
        UINavigationBar.appearance().scrollEdgeAppearance = edge
    }
}

private extension UIFont {
    /// The rounded system font at a Dynamic Type text style's size.
    static func rounded(_ style: UIFont.TextStyle, weight: UIFont.Weight? = nil) -> UIFont {
        let base = UIFont.preferredFont(forTextStyle: style)
        let sized = weight.map { UIFont.systemFont(ofSize: base.pointSize, weight: $0) } ?? base
        guard let desc = sized.fontDescriptor.withDesign(.rounded) else { return sized }
        return UIFont(descriptor: desc, size: base.pointSize)
    }
}

/// Warm list background adapting to light and dark mode.
///
/// On iPad (regular width) the list keeps a comfortable reading width instead of stretching
/// across the whole screen: the side margins grow so the content column stays near
/// `readableWidth`, the way Apple's own apps do. On iPhone, or in a narrow iPad window,
/// the system's normal margins are kept.
struct BrandedList: ViewModifier {
    static let readableWidth: CGFloat = 720
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var width: CGFloat = 0

    private var sideMargin: CGFloat? {
        guard hSize == .regular, width > Self.readableWidth + 80 else { return nil }
        return (width - Self.readableWidth) / 2
    }

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, sideMargin, for: .scrollContent)
            .scrollContentBackground(.hidden)
            .background(Color.brandBackground)
            .background {
                GeometryReader { g in
                    Color.clear
                        .onAppear { width = g.size.width }
                        .onChange(of: g.size.width) { _, w in width = w }
                }
            }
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


// MARK: - Dynamic Type

/// The system font at a chosen size that still grows and shrinks with the person's text size
/// (Dynamic Type), relative to a text style. `cap` stops icons outgrowing a fixed frame.
struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design
    private let cap: CGFloat?

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle, cap: CGFloat?) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
        self.cap = cap
    }

    func body(content: Content) -> some View {
        content.font(.system(size: cap.map { min(size, $0) } ?? size, weight: weight, design: design))
    }
}

extension View {
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo style: Font.TextStyle = .body, cap: CGFloat? = nil) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, relativeTo: style, cap: cap))
    }
}
