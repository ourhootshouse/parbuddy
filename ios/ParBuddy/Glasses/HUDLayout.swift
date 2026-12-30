import MWDATDisplay

enum HUDLayout {
    static func yardage(_ snapshot: HUDSnapshot) -> FlexBox {
        if snapshot.sleeping {
            return FlexBox(direction: .column, spacing: 4) {
                Text(" ", style: .meta, color: .secondary)
            }
        }
        if let hole = snapshot.scorePromptHole,
           let par = snapshot.scorePromptPar,
           let strokes = snapshot.scorePromptStrokes {
            return scorePrompt(hole: hole, par: par, strokes: strokes)
        }
        return FlexBox(direction: .column, spacing: 8) {
            FlexBox(direction: .row, spacing: 8, alignment: .center, crossAlignment: .center) {
                Text("H\(snapshot.hole) · Par \(snapshot.par)", style: .meta, color: .secondary)
                Text(snapshot.toPar, style: .body)
            }
            Text(snapshot.back, style: .body)
            Text(snapshot.center, style: .heading)
            Text(snapshot.front, style: .body)
            if snapshot.recording {
                Text("● REC", style: .meta, color: .secondary)
            } else if snapshot.gpsWarning {
                Text("GPS weak", style: .meta, color: .secondary)
            }
        }
    }

    static func scorePrompt(hole: Int, par: Int, strokes: Int) -> FlexBox {
        FlexBox(direction: .column, spacing: 10) {
            Text("H\(hole) · Par \(par)", style: .meta, color: .secondary)
            Text("\(strokes)", style: .heading)
            Text("Swipe −1 / +1 · tap to confirm", style: .meta, color: .secondary)
        }
    }
}
