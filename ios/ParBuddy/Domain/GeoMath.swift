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

    static func yardages(
        player: LatLon,
        hole: HoleGeometry,
        horizontalAccuracyMeters: Double,
        timestamp: Date,
        now: Date = Date()
    ) -> YardageFix {
        let accuracyYards = horizontalAccuracyMeters >= 0
            ? Int((horizontalAccuracyMeters / metersPerYard).rounded())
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
            front: yards(from: player, to: hole.green.front),
            center: yards(from: player, to: hole.green.center),
            back: yards(from: player, to: hole.green.back),
            accuracyYards: accuracyYards,
            isStale: stale,
            warning: warning
        )
    }

    static func formatToPar(_ value: Int) -> String {
        if value == 0 { return "E" }
        if value > 0 { return "+\(value)" }
        return "\(value)"
    }
}
