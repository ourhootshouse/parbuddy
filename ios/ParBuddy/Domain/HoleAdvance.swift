import Foundation

struct GPSSample: Equatable, Sendable {
    var coordinate: LatLon
    var horizontalAccuracyMeters: Double
    var timestamp: Date
    var altitudeMeters: Double? = nil
    var verticalAccuracyMeters: Double? = nil
}

/// Auto-advances holes only after leaving the current green and dwelling near the next tee.
/// A single noisy GPS spike cannot flip the hole.
struct HoleAdvanceEngine: Equatable, Sendable {
    var currentHole: Int
    var holeCount: Int
    var leftGreen: Bool = false
    var dwellStartedAt: Date?
    var consecutiveNearTee: Int = 0

    var leaveGreenYards: Int = 32
    var teeRadiusYards: Int = 28
    var dwellSeconds: TimeInterval = 6
    var requiredNearTeeFixes: Int = 3
    var maxAccuracyMeters: Double = 25

    var holeOrder: [Int] = []

    init(currentHole: Int = 1, holeCount: Int = 18, holeOrder: [Int] = []) {
        self.currentHole = currentHole
        self.holeCount = holeCount
        self.holeOrder = holeOrder
    }

    mutating func manualOverride(to hole: Int) {
        if holeOrder.contains(hole) {
            currentHole = hole
        } else {
            currentHole = min(max(hole, 1), holeCount)
        }
        leftGreen = false
        dwellStartedAt = nil
        consecutiveNearTee = 0
    }

    mutating func ingest(_ sample: GPSSample, holes: [HoleGeometry]) -> Int? {
        guard sample.horizontalAccuracyMeters >= 0,
              sample.horizontalAccuracyMeters <= maxAccuracyMeters else {
            consecutiveNearTee = 0
            dwellStartedAt = nil
            return nil
        }
        guard let current = holes.first(where: { $0.number == currentHole }) else { return nil }
        let yardsToGreen = GeoMath.yards(from: sample.coordinate, to: current.green.center)
        if yardsToGreen >= leaveGreenYards {
            leftGreen = true
        }

        let nextNumber: Int
        if let idx = holeOrder.firstIndex(of: currentHole), idx + 1 < holeOrder.count {
            nextNumber = holeOrder[idx + 1]
        } else {
            nextNumber = currentHole + 1
        }
        guard leftGreen, nextNumber != currentHole,
              let next = holes.first(where: { $0.number == nextNumber }) else {
            return nil
        }

        let yardsToNextTee = GeoMath.yards(from: sample.coordinate, to: next.tee)
        if yardsToNextTee <= teeRadiusYards {
            consecutiveNearTee += 1
            if dwellStartedAt == nil {
                dwellStartedAt = sample.timestamp
            }
            let dwell = sample.timestamp.timeIntervalSince(dwellStartedAt ?? sample.timestamp)
            if consecutiveNearTee >= requiredNearTeeFixes && dwell >= dwellSeconds {
                currentHole = nextNumber
                leftGreen = false
                dwellStartedAt = nil
                consecutiveNearTee = 0
                return currentHole
            }
        } else {
            consecutiveNearTee = 0
            dwellStartedAt = nil
        }
        return nil
    }
}
