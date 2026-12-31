import MWDATDisplay
import UIKit

struct HUDFallback {
    let perform: @Sendable (GlassesInputAction) -> Void

    func button(_ label: String, _ action: GlassesInputAction, primary: Bool = false) -> MWDATDisplay.Button {
        let button = MWDATDisplay.Button(label: label, style: primary ? .primary : .secondary, onClick: { perform(action) })
        return primary ? button.actionRole(.primary) : button
    }
}

enum HUDLayout {
    static func yardage(_ snapshot: HUDSnapshot, fallback: HUDFallback? = nil) -> FlexBox {
        if snapshot.sleeping {
            return FlexBox(direction: .column, spacing: 4) {
                Text(" ", style: .meta, color: .secondary)
            }
        }
        if let hole = snapshot.scorePromptHole,
           let par = snapshot.scorePromptPar,
           let strokes = snapshot.scorePromptStrokes {
            return scorePrompt(hole: hole, par: par, strokes: strokes, fallback: fallback)
        }
        return FlexBox(direction: .column, spacing: 8) {
            FlexBox(direction: .row, spacing: 8, alignment: .center, crossAlignment: .center) {
                Text("H\(snapshot.hole) · Par \(snapshot.par)", style: .meta, color: .secondary)
                Text(snapshot.toPar, style: .body)
            }
            Image(image: YardageHUDRenderer.card(snapshot), sizePreset: .fill, cornerRadius: .small)
            if let smartLine = Self.smartLine(snapshot) {
                Text(smartLine, style: .body)
            }
            if let hazard = snapshot.nextHazard, !hazard.isEmpty {
                Text(hazard, style: .meta, color: .secondary)
            }
            if let toast = snapshot.toast, !toast.isEmpty {
                Text(toast, style: .meta, color: .secondary)
            } else if snapshot.recording {
                Text("● REC POV", style: .meta, color: .secondary)
            } else if snapshot.gpsWarning {
                Text("GPS weak", style: .meta, color: .secondary)
            } else if fallback == nil {
                Text("↑↓ score · ←→ holes · double-tap to enter", style: .meta, color: .secondary)
            }
            if let fallback {
                // ButtonGroup is the SDK's supported container for focusable display buttons.
                ButtonGroup(alignment: .center) {
                    fallback.button("Prev hole", .holeStep(-1))
                    fallback.button("Score", .scorePrompt, primary: true)
                    fallback.button("Next hole", .holeStep(1))
                }
                ButtonGroup(alignment: .center) {
                    fallback.button("Voice", .voice)
                    fallback.button("Refresh", .wake)
                    fallback.button("Send logs", .sendLogs)
                }
            }
        }
    }

    static func smartLine(_ snapshot: HUDSnapshot) -> String? {
        let parts = [snapshot.playsLike, snapshot.recommendedClub].compactMap { $0?.isEmpty == false ? $0 : nil }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func scorePrompt(hole: Int, par: Int, strokes: Int, fallback: HUDFallback? = nil) -> FlexBox {
        FlexBox(direction: .column, spacing: 10) {
            Text("H\(hole) · Par \(par)", style: .meta, color: .secondary)
            Text("\(strokes)", style: .heading)
            if let fallback {
                ButtonGroup(alignment: .center) {
                    fallback.button("−1", .scoreNudge(-1))
                    fallback.button("+1", .scoreNudge(1))
                    fallback.button("Save", .scoreConfirm, primary: true)
                }
                ButtonGroup(alignment: .center) {
                    fallback.button("Prev hole", .holeStep(-1))
                    fallback.button("Next hole", .holeStep(1))
                    fallback.button("Refresh", .wake)
                }
            } else {
                Text("↑↓ score · ←→ holes · double-tap to save", style: .meta, color: .secondary)
            }
        }
    }
}

enum YardageHUDRenderer {
    static let backGreen = UIColor(red: 0.31, green: 0.89, blue: 0.52, alpha: 1)
    static let centerYellow = UIColor(red: 0.98, green: 0.86, blue: 0.28, alpha: 1)
    static let frontRed = UIColor(red: 0.98, green: 0.38, blue: 0.36, alpha: 1)

    static func card(_ snapshot: HUDSnapshot) -> UIImage {
        let size = CGSize(width: 280, height: 168)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            UIColor.clear.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            drawLine(symbol: "▲", value: snapshot.back, color: backGreen, y: 8, hero: false)
            drawLine(symbol: "▬", value: snapshot.center, color: centerYellow, y: 52, hero: true)
            drawLine(symbol: "▼", value: snapshot.front, color: frontRed, y: 118, hero: false)
        }
    }

    private static func drawLine(symbol: String, value: String, color: UIColor, y: CGFloat, hero: Bool) {
        let cleaned = value
            .replacingOccurrences(of: "Back ", with: "")
            .replacingOccurrences(of: "Front ", with: "")
            .replacingOccurrences(of: "▲ ", with: "")
            .replacingOccurrences(of: "▼ ", with: "")
        let symbolFont = UIFont.systemFont(ofSize: hero ? 22 : 16, weight: .bold)
        let valueFont = UIFont.monospacedDigitSystemFont(ofSize: hero ? 44 : 26, weight: .heavy)
        (symbol as NSString).draw(at: CGPoint(x: 12, y: y + (hero ? 12 : 6)), withAttributes: [
            .font: symbolFont,
            .foregroundColor: color,
        ])
        (cleaned as NSString).draw(at: CGPoint(x: 48, y: y), withAttributes: [
            .font: valueFont,
            .foregroundColor: color,
        ])
    }
}
