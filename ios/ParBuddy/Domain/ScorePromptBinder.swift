import Foundation

/// Keeps a Par-default score prompt bound to the hole that was just completed.
struct ScorePromptBinder: Equatable, Sendable {
    var pendingHole: Int?
    var pendingStrokes: Int?

    var isActive: Bool { pendingHole != nil }

    mutating func begin(hole: HoleGeometry, existingScore: Int?) {
        pendingHole = hole.number
        pendingStrokes = existingScore ?? hole.par
    }

    mutating func beginIfUnscored(hole: HoleGeometry, existingScore: Int?) {
        guard existingScore == nil else {
            clear()
            return
        }
        begin(hole: hole, existingScore: nil)
    }

    mutating func nudge(_ delta: Int, par: Int) {
        let current = pendingStrokes ?? par
        pendingStrokes = min(15, max(1, current + delta))
    }

    mutating func confirm() -> (hole: Int, strokes: Int)? {
        guard let hole = pendingHole, let strokes = pendingStrokes else { return nil }
        clear()
        return (hole, strokes)
    }

    mutating func clear() {
        pendingHole = nil
        pendingStrokes = nil
    }

    /// Stepper value for the hole currently being played. A prompt for a previous
    /// hole must never pre-fill the new hole with the previous hole's par.
    func stepperValue(currentHole: HoleGeometry, currentScore: Int?) -> Int {
        if pendingHole == currentHole.number {
            return pendingStrokes ?? currentScore ?? currentHole.par
        }
        return currentScore ?? currentHole.par
    }
}
