import SwiftUI

enum PBTheme {
    static let slate = Color(red: 0.06, green: 0.08, blue: 0.10)
    static let fairway = Color(red: 0.05, green: 0.16, blue: 0.11)
    static let card = Color(red: 0.09, green: 0.14, blue: 0.13)
    static let emerald = Color(red: 0.31, green: 0.89, blue: 0.52)
    static let amber = Color(red: 0.98, green: 0.72, blue: 0.22)
    static let coral = Color(red: 0.98, green: 0.38, blue: 0.36)
    static let ivory = Color.white
    static let mute = Color.white.opacity(0.62)
    static let backGreen = Color(red: 0.31, green: 0.89, blue: 0.52)
    static let centerYellow = Color(red: 0.98, green: 0.86, blue: 0.28)
    static let frontRed = Color(red: 0.98, green: 0.38, blue: 0.36)
    static let overlay = Color.black.opacity(0.62)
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
        LinearGradient(
            colors: [PBTheme.fairway, PBTheme.slate],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
    }
}
