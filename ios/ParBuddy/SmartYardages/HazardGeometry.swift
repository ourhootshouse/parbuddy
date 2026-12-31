import Foundation

enum HazardKind: String, Codable, Hashable, Sendable {
    case bunker
    case water

    var title: String {
        switch self {
        case .bunker: return "Bunker"
        case .water: return "Water"
        }
    }

    var shortLabel: String {
        switch self {
        case .bunker: return "Bnk"
        case .water: return "H2O"
        }
    }
}

struct CourseHazard: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: HazardKind
    var name: String?
    var center: LatLon
    var polygon: [LatLon]
}

struct HazardCallout: Equatable, Sendable, Identifiable {
    var hazard: CourseHazard
    var frontDistance: Int
    var carryDistance: Int
    var lateralOffsetYards: Double
    var unit: DistanceUnit

    var id: String { hazard.id }

    var sideLabel: String {
        if lateralOffsetYards < -8 { return "L" }
        if lateralOffsetYards > 8 { return "R" }
        return "C"
    }

    var hudLine: String {
        "\(hazard.kind.title) \(frontDistance)/\(carryDistance)"
    }
}

struct LayupOption: Equatable, Sendable, Identifiable {
    var leaveDistance: Int
    var hitDistance: Int
    var coordinate: LatLon
    var unit: DistanceUnit

    var id: Int { leaveDistance }

    var label: String {
        "Hit \(hitDistance) (leave \(leaveDistance))"
    }
}

enum HazardMath {
    /// Projects a target point into local tangent-plane meters relative to the player -> pin line.
    /// alongMeters = meters forward toward the pin; crossMeters = meters right (+)/left (-) of the line.
    static func projectOntoHoleLine(
        point: LatLon,
        player: LatLon,
        pin: LatLon
    ) -> (alongMeters: Double, crossMeters: Double) {
        let metersPerDegLat = 111_132.0
        let avgLatRad = ((player.lat + pin.lat) * 0.5) * .pi / 180.0
        let metersPerDegLon = 111_320.0 * cos(avgLatRad)

        let holeX = (pin.lon - player.lon) * metersPerDegLon
        let holeY = (pin.lat - player.lat) * metersPerDegLat
        let holeLen = hypot(holeX, holeY)
        guard holeLen > 0.5 else { return (0, 0) }

        let ux = holeX / holeLen
        let uy = holeY / holeLen

        let px = (point.lon - player.lon) * metersPerDegLon
        let py = (point.lat - player.lat) * metersPerDegLat

        let along = px * ux + py * uy
        // Right of line is positive: rotate forward vector (ux, uy) 90 deg clockwise -> (uy, -ux)
        let cross = px * uy - py * ux
        return (along, cross)
    }

    /// Finds hazards ahead along the player -> pin corridor and computes front and carry distances.
    static func callouts(
        hazards: [CourseHazard],
        player: LatLon,
        pin: LatLon,
        unit: DistanceUnit = .yards,
        corridorHalfWidthMeters: Double = 45.0
    ) -> [HazardCallout] {
        let holeMeters = GeoMath.haversineMeters(player, pin)
        guard holeMeters > 25 else { return [] }

        var results: [HazardCallout] = []
        for hazard in hazards {
            let points = hazard.polygon.isEmpty ? [hazard.center] : hazard.polygon
            var minDist = Double.greatestFiniteMagnitude
            var maxDist = 0.0
            var minAbsCross = Double.greatestFiniteMagnitude
            var closestCross = 0.0
            var maxAlong = -Double.greatestFiniteMagnitude
            var minAlong = Double.greatestFiniteMagnitude

            for pt in points {
                let proj = projectOntoHoleLine(point: pt, player: player, pin: pin)
                let dist = GeoMath.haversineMeters(player, pt)
                if dist < minDist { minDist = dist }
                if dist > maxDist { maxDist = dist }
                if abs(proj.crossMeters) < minAbsCross {
                    minAbsCross = abs(proj.crossMeters)
                    closestCross = proj.crossMeters
                }
                if proj.alongMeters > maxAlong { maxAlong = proj.alongMeters }
                if proj.alongMeters < minAlong { minAlong = proj.alongMeters }
            }

            // If point-only hazard (no polygon), give a sensible 12m bunker / 18m water span for front/carry.
            if hazard.polygon.isEmpty {
                let halfSpan = hazard.kind == .water ? 9.0 : 6.0
                minDist = max(1, minDist - halfSpan)
                maxDist = maxDist + halfSpan
            }

            // Must be ahead of player (> 18m) and not far past the green, and within corridor.
            guard maxAlong > 18, minAlong < holeMeters + 35, minAbsCross <= corridorHalfWidthMeters else {
                continue
            }

            let front = GeoMath.distance(minDist, unit: unit)
            let carry = max(front, GeoMath.distance(maxDist, unit: unit))
            results.append(HazardCallout(
                hazard: hazard,
                frontDistance: front,
                carryDistance: carry,
                lateralOffsetYards: closestCross / GeoMath.metersPerYard,
                unit: unit
            ))
        }

        return results.sorted { $0.frontDistance < $1.frontDistance }
    }

    /// Computes layup points along the player -> pin line leaving target distances (e.g., 100 and 150 yd/m).
    static func layups(
        player: LatLon,
        pin: LatLon,
        unit: DistanceUnit = .yards,
        leaves: [Int] = [100, 150]
    ) -> [LayupOption] {
        let holeMeters = GeoMath.haversineMeters(player, pin)
        let holeUnit = GeoMath.distance(holeMeters, unit: unit)
        guard holeMeters > 1 else { return [] }

        return leaves.sorted().compactMap { leave in
            guard holeUnit > leave + 30 else { return nil }
            let hit = holeUnit - leave
            let leaveMeters = unit == .yards ? (Double(leave) * GeoMath.metersPerYard) : Double(leave)
            let t = max(0.05, min(0.95, 1.0 - (leaveMeters / holeMeters)))
            let coord = LatLon(
                lat: player.lat + (pin.lat - player.lat) * t,
                lon: player.lon + (pin.lon - player.lon) * t
            )
            return LayupOption(leaveDistance: leave, hitDistance: hit, coordinate: coord, unit: unit)
        }
    }

    /// Generates realistic demo hazards for bundled offline demo courses when OSM data isn't available.
    static func demoHazards(for course: CourseDetail) -> [CourseHazard] {
        guard course.source == "demo" else { return [] }
        var hazards: [CourseHazard] = []
        for hole in course.holes {
            let tee = hole.tee
            let pin = hole.green.center
            let dLat = pin.lat - tee.lat
            let dLon = pin.lon - tee.lon
            let pLat = -dLon * 0.08
            let pLon = dLat * 0.08

            let gbCenter = LatLon(
                lat: tee.lat + dLat * 0.92 + pLat * (hole.number % 2 == 0 ? 1 : -1),
                lon: tee.lon + dLon * 0.92 + pLon * (hole.number % 2 == 0 ? 1 : -1)
            )
            hazards.append(CourseHazard(
                id: "demo-bunker-g-\(hole.number)",
                kind: .bunker,
                name: "Greenside Bunker",
                center: gbCenter,
                polygon: ovalPolygon(center: gbCenter, radiusMetersLat: 7, radiusMetersLon: 10)
            ))

            if hole.par >= 4 {
                let isWater = hole.number % 3 == 0
                let frac = isWater ? 0.68 : 0.56
                let side: Double = hole.number % 2 == 0 ? -0.9 : 0.9
                let center = LatLon(
                    lat: tee.lat + dLat * frac + pLat * side,
                    lon: tee.lon + dLon * frac + pLon * side
                )
                hazards.append(CourseHazard(
                    id: "demo-\(isWater ? "water" : "bunker")-f-\(hole.number)",
                    kind: isWater ? .water : .bunker,
                    name: isWater ? "Fairway Water" : "Fairway Bunker",
                    center: center,
                    polygon: ovalPolygon(
                        center: center,
                        radiusMetersLat: isWater ? 14 : 8,
                        radiusMetersLon: isWater ? 18 : 11
                    )
                ))
            }
        }
        return hazards
    }

    private static func ovalPolygon(center: LatLon, radiusMetersLat: Double, radiusMetersLon: Double) -> [LatLon] {
        let latDeg = radiusMetersLat / 111_132.0
        let lonDeg = radiusMetersLon / max(1.0, 111_320.0 * cos(center.lat * .pi / 180.0))
        return (0..<8).map { i in
            let theta = Double(i) * (.pi * 2.0 / 8.0)
            return LatLon(
                lat: center.lat + sin(theta) * latDeg,
                lon: center.lon + cos(theta) * lonDeg
            )
        }
    }
}
