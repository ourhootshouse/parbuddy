import Foundation

/// Detects when a golfer has walked to their ball and paused stationary at address,
/// so ParBuddy can automatically trigger a POV swing clip from the glasses camera.
struct POVAutoCaptureMonitor: Equatable, Sendable {
    var enabled: Bool = false
    var stationaryRadiusMeters: Double = 1.8
    var stationaryDurationSeconds: TimeInterval = 3.5
    var cooldownSeconds: TimeInterval = 25.0
    var maxAccuracyMeters: Double = 15.0
    var minMovementBeforeArmingMeters: Double = 4.0

    private(set) var anchorCoordinate: LatLon?
    private(set) var anchorStartedAt: Date?
    private(set) var hasMovedSinceLastCapture: Bool = true
    private(set) var lastCaptureAt: Date?

    mutating func reset() {
        anchorCoordinate = nil
        anchorStartedAt = nil
        hasMovedSinceLastCapture = true
    }

    mutating func markCaptured(at timestamp: Date) {
        lastCaptureAt = timestamp
        hasMovedSinceLastCapture = false
        anchorCoordinate = nil
        anchorStartedAt = nil
    }

    /// Returns true once the player is stationary at address and eligible for an auto POV clip.
    mutating func ingest(_ sample: GPSSample) -> Bool {
        guard enabled else { return false }
        guard sample.horizontalAccuracyMeters >= 0,
              sample.horizontalAccuracyMeters <= maxAccuracyMeters else {
            return false
        }

        if let lastCaptureAt,
           sample.timestamp.timeIntervalSince(lastCaptureAt) < cooldownSeconds {
            if let anchor = anchorCoordinate {
                let moved = GeoMath.haversineMeters(anchor, sample.coordinate)
                if moved >= minMovementBeforeArmingMeters {
                    hasMovedSinceLastCapture = true
                    anchorCoordinate = sample.coordinate
                    anchorStartedAt = sample.timestamp
                }
            } else {
                anchorCoordinate = sample.coordinate
                anchorStartedAt = sample.timestamp
            }
            return false
        }

        guard let anchor = anchorCoordinate, let startedAt = anchorStartedAt else {
            anchorCoordinate = sample.coordinate
            anchorStartedAt = sample.timestamp
            return false
        }

        let displacement = GeoMath.haversineMeters(anchor, sample.coordinate)
        if displacement > stationaryRadiusMeters {
            if displacement >= minMovementBeforeArmingMeters {
                hasMovedSinceLastCapture = true
            }
            anchorCoordinate = sample.coordinate
            anchorStartedAt = sample.timestamp
            return false
        }

        guard hasMovedSinceLastCapture else { return false }
        if sample.timestamp.timeIntervalSince(startedAt) >= stationaryDurationSeconds {
            markCaptured(at: sample.timestamp)
            return true
        }
        return false
    }
}
