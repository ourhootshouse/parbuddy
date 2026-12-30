import SwiftUI

struct ToParBadge: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.pbNumber(18, weight: .heavy))
            .foregroundStyle(PBTheme.slate)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(PBTheme.emerald, in: Capsule())
    }
}

struct GPSAccuracyPill: View {
    let yardage: YardageFix
    var body: some View {
        let stale = yardage.isStale
        HStack(spacing: 6) {
            Circle()
                .fill(stale ? PBTheme.amber : PBTheme.emerald)
                .frame(width: 8, height: 8)
            Text(stale ? (yardage.warning ?? "GPS weak") : "±\(yardage.accuracyYards ?? 0) \(yardage.unit.abbreviation)")
                .font(.pbNumber(13, weight: .semibold))
        }
        .foregroundStyle(PBTheme.ivory)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background((stale ? PBTheme.amber : PBTheme.emerald).opacity(0.18), in: Capsule())
        .overlay(Capsule().stroke((stale ? PBTheme.amber : PBTheme.emerald).opacity(0.7), lineWidth: 1))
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
    var fill: Color = PBTheme.card
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(PBTheme.ivory)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
