import SwiftUI
import UIKit

enum PBTheme {
    static let canvas = Color(hex: "090F0D")
    static let card = Color(hex: "131D19")
    static let interactive = Color(hex: "1A2722")
    static let emerald = Color(hex: "22C55E")
    static let amber = Color(hex: "FACC15")
    static let coral = Color(hex: "F87171")
    static let ivory = Color(hex: "F8FAFC")
    static let mute = Color(hex: "94A3B8")
    static let hairline = Color.white.opacity(0.08)

    static let slate = canvas
    static let fairway = Color(hex: "0C1612")
    static let backGreen = emerald
    static let centerYellow = amber
    static let frontRed = coral
    static let overlay = Color.black.opacity(0.62)

    static func applyTabBarAppearance() {
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        appearance.backgroundColor = UIColor(canvas).withAlphaComponent(0.78)
        appearance.shadowColor = UIColor.white.withAlphaComponent(0.08)

        let item = UITabBarItemAppearance()
        let muteColor = UIColor(mute)
        let active = UIColor(emerald)
        item.normal.iconColor = muteColor
        item.normal.titleTextAttributes = [
            .foregroundColor: muteColor,
            .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
        ]
        item.selected.iconColor = active
        item.selected.titleTextAttributes = [
            .foregroundColor: active,
            .font: UIFont.systemFont(ofSize: 11, weight: .bold),
        ]
        appearance.stackedLayoutAppearance = item
        appearance.inlineLayoutAppearance = item
        appearance.compactInlineLayoutAppearance = item

        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        UITabBar.appearance().tintColor = active
        UITabBar.appearance().unselectedItemTintColor = muteColor
    }
}

enum PBHaptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func confirm() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

enum TeePalette {
    static func color(for tee: TeeSet) -> Color {
        color(id: tee.id, name: tee.name)
    }

    static func color(id: String, name: String = "") -> Color {
        let key = "\(id) \(name)".lowercased()
        if key.contains("black") { return Color(hex: "111827") }
        if key.contains("blue") { return Color(hex: "3B82F6") }
        if key.contains("white") { return Color(hex: "F8FAFC") }
        if key.contains("gold") || key.contains("yellow") { return PBTheme.amber }
        if key.contains("red") { return PBTheme.coral }
        if key.contains("junior") || key.contains("green") { return PBTheme.emerald }
        return PBTheme.mute
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b: Double
        switch cleaned.count {
        case 6:
            r = Double((value >> 16) & 0xFF) / 255
            g = Double((value >> 8) & 0xFF) / 255
            b = Double(value & 0xFF) / 255
        default:
            r = 1; g = 1; b = 1
        }
        self.init(red: r, green: g, blue: b)
    }
}

extension Font {
    static func pbHero(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .rounded).monospacedDigit()
    }

    static func pbNumber(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

struct FairwayBackground: View {
    var body: some View {
        ZStack {
            PBTheme.canvas
            RadialGradient(
                colors: [PBTheme.emerald.opacity(0.22), PBTheme.emerald.opacity(0.04), .clear],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            LinearGradient(
                colors: [PBTheme.fairway.opacity(0.55), PBTheme.canvas],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

struct FrostedSurface: ViewModifier {
    var radius: CGFloat = 20
    var fill: Color = PBTheme.card

    func body(content: Content) -> some View {
        content
            .background(fill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(PBTheme.hairline, lineWidth: 1)
            )
    }
}

extension View {
    func pbCard(radius: CGFloat = 20, fill: Color = PBTheme.card) -> some View {
        modifier(FrostedSurface(radius: radius, fill: fill))
    }
}

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.92 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: configuration.isPressed)
    }
}
