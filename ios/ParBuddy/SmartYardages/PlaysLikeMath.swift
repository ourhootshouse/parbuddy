import Foundation

struct WeatherConditions: Codable, Equatable, Sendable {
    var temperatureF: Double
    var windSpeedMph: Double
    var windFromDegrees: Double
    var pressureHpa: Double?
    var playerElevationMeters: Double?
    var greenElevationMeters: Double?
    var fetchedAt: Date
    var source: String

    static let neutral = WeatherConditions(
        temperatureF: 70,
        windSpeedMph: 0,
        windFromDegrees: 0,
        pressureHpa: 1013.25,
        playerElevationMeters: nil,
        greenElevationMeters: nil,
        fetchedAt: Date(),
        source: "neutral"
    )
}

struct PlaysLikeAdjustment: Equatable, Sendable {
    var actualDistance: Int
    var playsLikeDistance: Int
    var elevationDelta: Int
    var windDelta: Int
    var temperatureDelta: Int
    var headwindMph: Double
    var unit: DistanceUnit

    var totalDelta: Int {
        playsLikeDistance - actualDistance
    }

    var headlineText: String {
        "Plays \(playsLikeDistance)"
    }

    var hudCompactText: String {
        "PL \(playsLikeDistance)"
    }

    var breakdownText: String {
        var parts: [String] = []
        if elevationDelta != 0 {
            let arrow = elevationDelta > 0 ? "↑" : "↓"
            parts.append("\(arrow) \(Self.signed(elevationDelta)) elev")
        }
        if windDelta != 0 {
            parts.append("wind \(Self.signed(windDelta))")
        }
        if temperatureDelta != 0 {
            parts.append("temp \(Self.signed(temperatureDelta))")
        }
        if parts.isEmpty {
            return "Flat · calm"
        }
        return parts.joined(separator: " · ")
    }

    private static func signed(_ value: Int) -> String {
        value > 0 ? "+\(value)" : "−\(abs(value))"
    }
}

enum PlaysLikeMath {
    /// Calculates plays-like distance from actual distance, shot bearing, elevation change, wind, and temperature/air density.
    static func calculate(
        actualDistance: Int,
        shotBearingDegrees: Double,
        playerElevationMeters: Double?,
        greenElevationMeters: Double?,
        windSpeedMph: Double,
        windFromDegrees: Double,
        temperatureF: Double,
        unit: DistanceUnit = .yards
    ) -> PlaysLikeAdjustment {
        guard actualDistance > 0 else {
            return PlaysLikeAdjustment(
                actualDistance: 0,
                playsLikeDistance: 0,
                elevationDelta: 0,
                windDelta: 0,
                temperatureDelta: 0,
                headwindMph: 0,
                unit: unit
            )
        }

        // 1. Elevation delta: uphill plays ~1.1x elevation change longer, downhill ~0.85x shorter.
        let elevationDeltaRaw: Double
        if let pElev = playerElevationMeters, let gElev = greenElevationMeters {
            let deltaMeters = gElev - pElev
            let deltaUnit = unit == .yards ? (deltaMeters / GeoMath.metersPerYard) : deltaMeters
            elevationDeltaRaw = deltaUnit >= 0 ? (deltaUnit * 1.1) : (deltaUnit * 0.85)
        } else {
            elevationDeltaRaw = 0
        }

        // 2. Wind delta: meteorological "from" bearing relative to shot bearing.
        //    Positive headwind hurts ~1.0% per mph; tailwind helps ~0.5% per mph.
        let angleRad = (windFromDegrees - shotBearingDegrees) * .pi / 180.0
        let headwindMph = max(0, windSpeedMph) * cos(angleRad)
        let windFactor = headwindMph >= 0 ? (headwindMph * 0.01) : (headwindMph * 0.005)
        let windDeltaRaw = Double(actualDistance) * windFactor

        // 3. Temperature & altitude air density:
        //    Baseline 70°F; colder air is denser (+1% distance per 10°F colder), warmer air is thinner.
        //    Above 500m elevation, thinner air reduces plays-like by ~0.65% per 100m above 500m.
        let tempFactor = ((70.0 - temperatureF) / 10.0) * 0.01
        let altitudeMeters = max(0, (playerElevationMeters ?? greenElevationMeters ?? 0) - 500.0)
        let altitudeFactor = -(altitudeMeters / 100.0) * 0.0065
        let tempDeltaRaw = Double(actualDistance) * (tempFactor + altitudeFactor)

        let elevInt = Int(elevationDeltaRaw.rounded())
        let windInt = Int(windDeltaRaw.rounded())
        let tempInt = Int(tempDeltaRaw.rounded())
        let total = max(1, actualDistance + elevInt + windInt + tempInt)

        return PlaysLikeAdjustment(
            actualDistance: actualDistance,
            playsLikeDistance: total,
            elevationDelta: elevInt,
            windDelta: windInt,
            temperatureDelta: tempInt,
            headwindMph: headwindMph,
            unit: unit
        )
    }

    static func calculate(
        origin: LatLon,
        target: LatLon,
        playerAltitudeMeters: Double?,
        conditions: WeatherConditions,
        unit: DistanceUnit = .yards
    ) -> PlaysLikeAdjustment {
        let actual = GeoMath.distance(from: origin, to: target, unit: unit)
        let bearing = GeoMath.bearingDegrees(from: origin, to: target)
        let resolvedPlayerElev = playerAltitudeMeters ?? conditions.playerElevationMeters
        return calculate(
            actualDistance: actual,
            shotBearingDegrees: bearing,
            playerElevationMeters: resolvedPlayerElev,
            greenElevationMeters: conditions.greenElevationMeters,
            windSpeedMph: conditions.windSpeedMph,
            windFromDegrees: conditions.windFromDegrees,
            temperatureF: conditions.temperatureF,
            unit: unit
        )
    }
}
