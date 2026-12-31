import SwiftUI

struct GlassesHUDPreviewCard: View {
    let snapshot: HUDSnapshot
    @Binding var mode: HUDPreviewMode

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("HUD PREVIEW")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Text(mode == .throughTheLens ? "Sunlit fairway lens" : "Optical buffer")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
            }
            SegmentedPills(
                options: HUDPreviewMode.allCases,
                selection: $mode,
                title: { $0.title }
            )
            if mode == .throughTheLens {
                ThroughTheLensVisor(snapshot: snapshot)
            } else {
                RawOpticalBuffer(snapshot: snapshot)
            }
        }
        .padding(16)
        .pbCard()
    }
}

struct ThroughTheLensVisor: View {
    let snapshot: HUDSnapshot

    var body: some View {
        ZStack(alignment: .trailing) {
            Image("FairwayLensBackdrop")
                .resizable()
                .scaledToFill()
            smokedVignette
            OpticalHUDOverlay(snapshot: snapshot)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .compositingGroup()
        .overlay(metallicRim)
        .shadow(color: .black.opacity(0.45), radius: 16, y: 8)
        .accessibilityLabel("Through the Lens HUD preview")
    }

    private var smokedVignette: some View {
        RadialGradient(
            colors: [
                Color.black.opacity(0.02),
                Color.black.opacity(0.16),
                Color.black.opacity(0.52),
            ],
            center: .center,
            startRadius: 36,
            endRadius: 280
        )
        .allowsHitTesting(false)
    }

    private var metallicRim: some View {
        RoundedRectangle(cornerRadius: 26, style: .continuous)
            .stroke(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.62),
                        Color(hex: "9CA3AF").opacity(0.55),
                        Color.white.opacity(0.18),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 2
            )
    }
}

struct RawOpticalBuffer: View {
    let snapshot: HUDSnapshot

    var body: some View {
        ZStack {
            Color.black
            OpticalHUDOverlay(snapshot: snapshot, opticalBlack: true)
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .stroke(PBTheme.backGreen.opacity(0.28), lineWidth: 1)
        )
        .accessibilityLabel("Raw Optical HUD preview")
    }
}

struct OpticalHUDOverlay: View {
    let snapshot: HUDSnapshot
    var opticalBlack: Bool = false

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            hudStack
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(scrim)
                .blendMode(opticalBlack ? .normal : .screen)
        }
        .padding(.trailing, 4)
    }

    private var scrim: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.black.opacity(opticalBlack ? 0.0 : 0.34))
    }

    @ViewBuilder
    private var hudStack: some View {
        VStack(alignment: .trailing, spacing: 5) {
            if snapshot.sleeping {
                glowText("HUD sleeping", size: 13, weight: .bold, color: PBTheme.ivory.opacity(0.82))
                glowText("Wake for yardage", size: 11, weight: .semibold, color: PBTheme.mute)
            } else if let strokes = snapshot.scorePromptStrokes, let hole = snapshot.scorePromptHole {
                glowText("H\(hole) · Par \(snapshot.scorePromptPar ?? snapshot.par)", size: 12, weight: .bold, color: PBTheme.ivory)
                glowText("\(strokes)", size: 36, weight: .heavy, color: PBTheme.ivory)
                glowText("Swipe −1 / +1 · tap to confirm", size: 10, weight: .semibold, color: PBTheme.amber)
            } else {
                HStack(spacing: 8) {
                    glowText("H\(snapshot.hole) · Par \(snapshot.par)", size: 12, weight: .bold, color: PBTheme.ivory)
                    glowText(snapshot.toPar, size: 13, weight: .heavy, color: PBTheme.amber)
                }
                hudLine(symbol: "▲", value: cleaned(snapshot.back), color: PBTheme.backGreen, hero: false)
                hudLine(symbol: "●", value: snapshot.center, color: PBTheme.amber, hero: true)
                hudLine(symbol: "▼", value: cleaned(snapshot.front), color: PBTheme.coral, hero: false)
                if let smartLine = HUDLayout.smartLine(snapshot) {
                    glowText(smartLine, size: 12, weight: .bold, color: PBTheme.sage)
                }
                if let hazard = snapshot.nextHazard, !hazard.isEmpty {
                    glowText(hazard, size: 10, weight: .semibold, color: PBTheme.ivory.opacity(0.85))
                }
                if let toast = snapshot.toast, !toast.isEmpty {
                    glowText(toast, size: 11, weight: .bold, color: PBTheme.backGreen)
                } else if snapshot.recording {
                    glowText("● REC POV", size: 11, weight: .bold, color: PBTheme.coral)
                } else if snapshot.gpsWarning {
                    glowText("GPS weak", size: 11, weight: .bold, color: PBTheme.amber)
                }
            }
        }
        .shadow(color: PBTheme.backGreen.opacity(opticalBlack ? 0.15 : 0.55), radius: opticalBlack ? 2 : 8)
    }

    private func hudLine(symbol: String, value: String, color: Color, hero: Bool) -> some View {
        HStack(spacing: 6) {
            glowText(symbol, size: hero ? 13 : 11, weight: .bold, color: color)
            glowText(value, size: hero ? 28 : 18, weight: .heavy, color: color)
        }
    }

    private func glowText(_ text: String, size: CGFloat, weight: Font.Weight, color: Color) -> some View {
        Text(text)
            .font(.pbNumber(size, weight: weight))
            .foregroundStyle(color)
            .shadow(color: color.opacity(0.85), radius: opticalBlack ? 1 : 6)
    }

    private func cleaned(_ value: String) -> String {
        value
            .replacingOccurrences(of: "Back ", with: "")
            .replacingOccurrences(of: "Front ", with: "")
            .replacingOccurrences(of: "▲ ", with: "")
            .replacingOccurrences(of: "▼ ", with: "")
    }
}
