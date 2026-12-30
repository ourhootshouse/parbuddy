import SwiftUI

struct ToParBadge: View {
    let text: String
    var compact: Bool = false

    var body: some View {
        Text(text)
            .font(.pbNumber(compact ? 14 : 18, weight: .heavy))
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 6)
            .background(background, in: Capsule())
    }

    private var value: Int {
        if text == "E" { return 0 }
        return Int(text.replacingOccurrences(of: "+", with: "")) ?? 0
    }

    private var background: Color {
        if value < 0 { return PBTheme.emerald }
        if value > 0 { return PBTheme.coral }
        return PBTheme.amber
    }

    private var foreground: Color {
        value == 0 ? PBTheme.canvas : PBTheme.canvas
    }
}

struct GPSAccuracyPill: View {
    let yardage: YardageFix
    var body: some View {
        let preview = yardage.isTeePreview
        let stale = yardage.isStale && !preview
        HStack(spacing: 6) {
            Circle()
                .fill(preview ? PBTheme.amber : (stale ? PBTheme.amber : PBTheme.emerald))
                .frame(width: 8, height: 8)
            Text(pillText)
                .font(.pbNumber(12, weight: .semibold))
        }
        .foregroundStyle(PBTheme.ivory)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background((preview || stale ? PBTheme.amber : PBTheme.emerald).opacity(0.18), in: Capsule())
        .overlay(Capsule().stroke((preview || stale ? PBTheme.amber : PBTheme.emerald).opacity(0.55), lineWidth: 1))
    }

    private var pillText: String {
        if yardage.isTeePreview {
            return yardage.warning ?? GeoMath.teePreviewBadge
        }
        if yardage.isStale {
            return yardage.warning ?? "GPS weak"
        }
        return "±\(yardage.accuracyYards ?? 0) \(yardage.unit.abbreviation)"
    }
}

struct ScoreMarkView: View {
    let strokes: Int?
    let par: Int

    var body: some View {
        let mark = ScoreMark.mark(strokes: strokes, par: par)
        ZStack {
            switch mark {
            case .eagleOrBetter:
                Circle().stroke(PBTheme.amber, lineWidth: 2).frame(width: 30, height: 30)
                Circle().stroke(PBTheme.amber, lineWidth: 2).frame(width: 22, height: 22)
            case .birdie:
                Circle().stroke(PBTheme.emerald, lineWidth: 2).frame(width: 28, height: 28)
            case .bogey:
                Rectangle().stroke(PBTheme.coral, lineWidth: 2).frame(width: 26, height: 26)
            case .doubleOrWorse:
                Rectangle().stroke(PBTheme.coral, lineWidth: 2).frame(width: 30, height: 30)
                Rectangle().stroke(PBTheme.coral, lineWidth: 2).frame(width: 22, height: 22)
            case .par, .empty:
                EmptyView()
            }
            Text(strokes.map(String.init) ?? "·")
                .font(.pbNumber(16, weight: .bold))
                .foregroundStyle(PBTheme.ivory)
        }
        .frame(width: 34, height: 34)
    }
}

struct ThumbButton: View {
    let title: String
    var fill: Color = PBTheme.interactive
    var action: () -> Void
    var body: some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Text(title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(PBTheme.ivory)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(PBTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct PBSearchBar: View {
    @Binding var text: String
    var placeholder: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isFocused.wrappedValue ? PBTheme.emerald : PBTheme.mute)
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(PBTheme.mute))
                .focused(isFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(PBTheme.ivory)
                .font(.system(size: 16, weight: .medium))
                .submitLabel(.search)
            if !text.isEmpty {
                Button {
                    PBHaptics.tap()
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .background(PBTheme.interactive, in: Capsule())
        .overlay(
            Capsule()
                .stroke(isFocused.wrappedValue ? PBTheme.emerald.opacity(0.7) : PBTheme.hairline, lineWidth: 1)
        )
    }
}

struct GlassesStatusPill: View {
    let state: GlassesConnectionState
    var action: () -> Void

    var body: some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 8, height: 8)
                Text(state.label)
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(PBTheme.ivory)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(PBTheme.interactive, in: Capsule())
            .overlay(Capsule().stroke(PBTheme.hairline, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel("Glasses \(state.label)")
    }

    private var color: Color {
        switch state {
        case .connected: return PBTheme.emerald
        case .simulated: return PBTheme.amber
        case .offline: return PBTheme.mute
        }
    }
}

struct CourseBadge: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [PBTheme.emerald.opacity(0.95), PBTheme.emerald.opacity(0.45)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "flag.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(PBTheme.canvas)
        }
        .frame(width: 48, height: 48)
    }
}

struct MetaPill: View {
    let text: String
    var tint: Color = PBTheme.mute

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

struct CourseResultCard: View {
    let info: CourseCardInfo

    var body: some View {
        HStack(spacing: 12) {
            CourseBadge()
            VStack(alignment: .leading, spacing: 6) {
                Text(info.summary.name)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                    .lineLimit(2)
                Text(info.summary.city ?? "Golf course")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
                HStack(spacing: 6) {
                    MetaPill(text: "\(info.summary.holeCount) Holes", tint: PBTheme.ivory)
                    if let par = info.par {
                        MetaPill(text: "Par \(par)", tint: PBTheme.amber)
                    }
                    if info.teeCount > 0 {
                        MetaPill(text: "\(info.teeCount) tees", tint: PBTheme.mute)
                    }
                    MetaPill(
                        text: info.offlineReady ? "Offline Ready" : "Live",
                        tint: info.offlineReady ? PBTheme.emerald : PBTheme.amber
                    )
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(PBTheme.mute)
        }
        .padding(14)
        .pbCard()
    }
}

struct PrimaryCTA: View {
    let title: String
    var icon: String? = nil
    var action: () -> Void

    var body: some View {
        Button {
            PBHaptics.confirm()
            action()
        } label: {
            HStack(spacing: 8) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 18, weight: .heavy))
            }
            .foregroundStyle(PBTheme.canvas)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: PBTheme.emerald.opacity(0.28), radius: 16, y: 6)
        }
        .buttonStyle(PressableButtonStyle())
    }
}

struct EmptyStateCard: View {
    let icon: String
    let title: String
    let message: String
    var buttonTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(PBTheme.emerald)
                .frame(width: 68, height: 68)
                .background(PBTheme.emerald.opacity(0.12), in: Circle())
            Text(title)
                .font(.system(size: 22, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(PBTheme.mute)
                .multilineTextAlignment(.center)
            if let buttonTitle, let action {
                PrimaryCTA(title: buttonTitle, icon: "flag.fill", action: action)
                    .padding(.top, 6)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .pbCard()
    }
}

struct SettingsRow<Accessory: View>: View {
    let icon: String
    let title: String
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(PBTheme.emerald)
                .frame(width: 32, height: 32)
                .background(PBTheme.emerald.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PBTheme.ivory)
            Spacer()
            accessory
        }
        .frame(minHeight: 44)
    }
}

struct SegmentedPills<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { option in
                Button {
                    PBHaptics.tap()
                    selection = option
                } label: {
                    Text(title(option))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(selection == option ? PBTheme.canvas : PBTheme.ivory)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(selection == option ? PBTheme.emerald : PBTheme.interactive, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(PBTheme.canvas.opacity(0.45), in: Capsule())
    }
}

struct TeeDot: View {
    let tee: TeeSet
    var size: CGFloat = 12

    var body: some View {
        Circle()
            .fill(TeePalette.color(for: tee))
            .overlay(Circle().stroke(PBTheme.hairline, lineWidth: 1))
            .frame(width: size, height: size)
    }
}

struct HUDPreviewCard: View {
    let snapshot: HUDSnapshot
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack {
                Text(snapshot.sleeping ? "HUD sleeping" : "H\(snapshot.hole) · Par \(snapshot.par)")
                    .font(.system(size: compact ? 11 : 13, weight: .bold))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Text(snapshot.toPar)
                    .font(.pbNumber(compact ? 13 : 15, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
            }
            if snapshot.sleeping {
                Text("Wake for yardage")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
            } else if let strokes = snapshot.scorePromptStrokes, let hole = snapshot.scorePromptHole {
                Text("H\(hole) score")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(PBTheme.mute)
                Text("\(strokes)")
                    .font(.pbHero(compact ? 32 : 44))
                    .foregroundStyle(PBTheme.ivory)
                Text("Swipe −1 / +1 · tap to confirm")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            } else {
                hudLine(symbol: "▲", value: cleaned(snapshot.back), color: PBTheme.emerald, hero: false)
                hudLine(symbol: "●", value: snapshot.center, color: PBTheme.amber, hero: true)
                hudLine(symbol: "▼", value: cleaned(snapshot.front), color: PBTheme.coral, hero: false)
            }
            if snapshot.recording {
                Text("● REC")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(PBTheme.coral)
            }
        }
        .padding(compact ? 12 : 16)
        .background(
            RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous)
                .fill(Color.black.opacity(0.78))
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 16 : 22, style: .continuous)
                .stroke(PBTheme.emerald.opacity(0.28), lineWidth: 1)
        )
    }

    private func hudLine(symbol: String, value: String, color: Color, hero: Bool) -> some View {
        HStack(spacing: 8) {
            Text(symbol)
                .font(.system(size: hero ? 14 : 12, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 16)
            Text(value)
                .font(.pbNumber(hero ? (compact ? 28 : 40) : (compact ? 18 : 24), weight: .heavy))
                .foregroundStyle(color)
        }
    }

    private func cleaned(_ value: String) -> String {
        value
            .replacingOccurrences(of: "Back ", with: "")
            .replacingOccurrences(of: "Front ", with: "")
            .replacingOccurrences(of: "▲ ", with: "")
            .replacingOccurrences(of: "▼ ", with: "")
    }
}
