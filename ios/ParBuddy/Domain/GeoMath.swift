import Foundation

enum GeoMath {
    static let metersPerYard = 0.9144
    static let earthRadiusMeters = 6_371_000.0
    static let staleAccuracyMeters = 18.0
    static let staleAgeSeconds: TimeInterval = 8

    static func haversineMeters(_ a: LatLon, _ b: LatLon) -> Double {
        let dLat = (b.lat - a.lat) * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let lat1 = a.lat * .pi / 180
        let lat2 = b.lat * .pi / 180
        let h = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1) * cos(lat2) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * earthRadiusMeters * asin(min(1, sqrt(h)))
    }

    static func yards(from a: LatLon, to b: LatLon) -> Int {
        Int((haversineMeters(a, b) / metersPerYard).rounded())
    }

    static func meters(from a: LatLon, to b: LatLon) -> Int {
        Int(haversineMeters(a, b).rounded())
    }

    static func distance(_ meters: Double, unit: DistanceUnit) -> Int {
        switch unit {
        case .yards:
            return Int((meters / metersPerYard).rounded())
        case .meters:
            return Int(meters.rounded())
        }
    }

    static func distance(from a: LatLon, to b: LatLon, unit: DistanceUnit) -> Int {
        distance(haversineMeters(a, b), unit: unit)
    }

    static func yardages(
        player: LatLon,
        hole: HoleGeometry,
        horizontalAccuracyMeters: Double,
        timestamp: Date,
        now: Date = Date(),
        unit: DistanceUnit = .yards
    ) -> YardageFix {
        let accuracyYards = horizontalAccuracyMeters >= 0
            ? distance(horizontalAccuracyMeters, unit: unit)
            : nil
        let staleAccuracy = horizontalAccuracyMeters < 0 || horizontalAccuracyMeters > staleAccuracyMeters
        let staleAge = now.timeIntervalSince(timestamp) > staleAgeSeconds
        let stale = staleAccuracy || staleAge
        var warning: String?
        if staleAccuracy {
            warning = "Tree cover / weak GPS"
        } else if staleAge {
            warning = "GPS stale"
        }
        return YardageFix(
            front: distance(from: player, to: hole.green.front, unit: unit),
            center: distance(from: player, to: hole.green.center, unit: unit),
            back: distance(from: player, to: hole.green.back, unit: unit),
            accuracyYards: accuracyYards,
            isStale: stale,
            warning: warning,
            unit: unit
        )
    }

    static func targetSplit(
        player: LatLon,
        waypoint: LatLon,
        pin: LatLon,
        unit: DistanceUnit
    ) -> TargetSplit {
        TargetSplit(
            playerToWaypoint: distance(from: player, to: waypoint, unit: unit),
            waypointToPin: distance(from: waypoint, to: pin, unit: unit),
            unit: unit
        )
    }

    /// Default landing target along the tee/player → pin line, about a driver away or 55% of the hole.
    static func defaultWaypoint(player: LatLon, pin: LatLon) -> LatLon {
        let total = haversineMeters(player, pin)
        guard total > 1 else { return pin }
        let carry = min(total * 0.55, 230 * metersPerYard)
        let t = carry / total
        return LatLon(
            lat: player.lat + (pin.lat - player.lat) * t,
            lon: player.lon + (pin.lon - player.lon) * t
        )
    }

    static func midpoint(_ a: LatLon, _ b: LatLon) -> LatLon {
        LatLon(lat: (a.lat + b.lat) / 2, lon: (a.lon + b.lon) / 2)
    }

    static func bearingDegrees(from a: LatLon, to b: LatLon) -> Double {
        let lat1 = a.lat * .pi / 180
        let lat2 = b.lat * .pi / 180
        let dLon = (b.lon - a.lon) * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        let theta = atan2(y, x) * 180 / .pi
        return (theta + 360).truncatingRemainder(dividingBy: 360)
    }

    static let offCourseYards = 900
    static let teePreviewBadge = "Off course · Tee preview"

    /// Off-course when the player is more than 900 yards from the current green center.
    static func isOffCourse(player: LatLon, hole: HoleGeometry, thresholdYards: Int = offCourseYards) -> Bool {
        yards(from: player, to: hole.green.center) > thresholdYards
    }

    static func shouldUseTeePreview(
        sample: GPSSample?,
        hole: HoleGeometry,
        now: Date = Date()
    ) -> Bool {
        guard let sample else { return true }
        if isOffCourse(player: sample.coordinate, hole: hole) { return true }
        if sample.horizontalAccuracyMeters < 0 { return true }
        if now.timeIntervalSince(sample.timestamp) > staleAgeSeconds { return true }
        return false
    }

    static func teePreviewYardages(hole: HoleGeometry, unit: DistanceUnit = .yards) -> YardageFix {
        var front = distance(from: hole.tee, to: hole.green.front, unit: unit)
        var center = distance(from: hole.tee, to: hole.green.center, unit: unit)
        var back = distance(from: hole.tee, to: hole.green.back, unit: unit)
        // The hole passed in has already been resolved for the selected tee
        // (RoundSession.startRound applies the tee). When that tee has a scorecard
        // yardage but no mapped tee-box coordinate, the straight-line tee-to-green
        // distance belongs to whichever tee box was mapped. Shift the preview so the
        // center matches the selected tee's scorecard yardage, keeping the
        // front/back spread from the green geometry.
        if let scorecard = displayHoleYards(hole.yards, unit: unit), scorecard > 0, center > 0 {
            let delta = scorecard - center
            front = max(1, front + delta)
            back = max(1, back + delta)
            center = scorecard
        }
        return YardageFix(
            front: front,
            center: center,
            back: back,
            accuracyYards: nil,
            isStale: false,
            warning: teePreviewBadge,
            unit: unit,
            isTeePreview: true
        )
    }

    static func displayHoleYards(_ yards: Int?, unit: DistanceUnit) -> Int? {
        guard let yards else { return nil }
        switch unit {
        case .yards: return yards
        case .meters: return Int((Double(yards) * metersPerYard).rounded())
        }
    }

    static func formatToPar(_ value: Int) -> String {
        if value == 0 { return "E" }
        if value > 0 { return "+\(value)" }
        return "\(value)"
    }
}
