import Combine
import Foundation

struct GolfClub: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var shortName: String
    var defaultCarryYards: Int
    var isInBag: Bool
    var sortOrder: Int

    static let standardBag: [GolfClub] = [
        GolfClub(id: "driver", name: "Driver", shortName: "DR", defaultCarryYards: 245, isInBag: true, sortOrder: 0),
        GolfClub(id: "3w", name: "3 Wood", shortName: "3W", defaultCarryYards: 220, isInBag: true, sortOrder: 1),
        GolfClub(id: "5w", name: "5 Wood", shortName: "5W", defaultCarryYards: 205, isInBag: false, sortOrder: 2),
        GolfClub(id: "4h", name: "4 Hybrid", shortName: "4H", defaultCarryYards: 195, isInBag: true, sortOrder: 3),
        GolfClub(id: "4i", name: "4 Iron", shortName: "4i", defaultCarryYards: 185, isInBag: false, sortOrder: 4),
        GolfClub(id: "5i", name: "5 Iron", shortName: "5i", defaultCarryYards: 175, isInBag: true, sortOrder: 5),
        GolfClub(id: "6i", name: "6 Iron", shortName: "6i", defaultCarryYards: 165, isInBag: true, sortOrder: 6),
        GolfClub(id: "7i", name: "7 Iron", shortName: "7i", defaultCarryYards: 155, isInBag: true, sortOrder: 7),
        GolfClub(id: "8i", name: "8 Iron", shortName: "8i", defaultCarryYards: 145, isInBag: true, sortOrder: 8),
        GolfClub(id: "9i", name: "9 Iron", shortName: "9i", defaultCarryYards: 135, isInBag: true, sortOrder: 9),
        GolfClub(id: "pw", name: "Pitching Wedge", shortName: "PW", defaultCarryYards: 125, isInBag: true, sortOrder: 10),
        GolfClub(id: "gw", name: "Gap Wedge", shortName: "GW", defaultCarryYards: 110, isInBag: true, sortOrder: 11),
        GolfClub(id: "sw", name: "Sand Wedge", shortName: "SW", defaultCarryYards: 95, isInBag: true, sortOrder: 12),
        GolfClub(id: "lw", name: "Lob Wedge", shortName: "LW", defaultCarryYards: 75, isInBag: true, sortOrder: 13),
    ]
}

struct TrackedShot: Codable, Hashable, Sendable, Identifiable {
    var id: UUID
    var roundId: UUID
    var hole: Int
    var clubId: String
    var clubName: String
    var clubShortName: String
    var start: LatLon
    var end: LatLon?
    var distanceYards: Int?
    var timestamp: Date
}

struct ClubDistanceStat: Equatable, Sendable, Identifiable {
    var club: GolfClub
    var sampleCount: Int
    var averageYards: Int?
    var medianYards: Int?
    var minYards: Int?
    var maxYards: Int?
    var dispersionYards: Double?
    var effectiveCarryYards: Int
    var isLearned: Bool

    var id: String { club.id }

    func displayCarry(unit: DistanceUnit) -> Int {
        switch unit {
        case .yards: return effectiveCarryYards
        case .meters: return Int((Double(effectiveCarryYards) * GeoMath.metersPerYard).rounded())
        }
    }
}

struct ClubRecommendation: Equatable, Sendable {
    var primary: ClubDistanceStat
    var alternate: ClubDistanceStat?
    var targetYards: Int
    var deltaYards: Int
}

enum ClubAnalytics {
    static let minimumSamplesToLearn = 3

    /// Computes per-club averages, gapping, and dispersion from tracked shots.
    /// Outliers below 15 yd or above 380 yd are ignored so accidental taps don't skew averages.
    static func stats(clubs: [GolfClub], shots: [TrackedShot]) -> [ClubDistanceStat] {
        let grouped = Dictionary(grouping: shots.compactMap { shot -> (String, Int)? in
            guard let dist = shot.distanceYards, (15...380).contains(dist) else { return nil }
            return (shot.clubId, dist)
        }, by: \.0)

        return clubs
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { club in
                let values = (grouped[club.id] ?? []).map(\.1).sorted()
                guard !values.isEmpty else {
                    return ClubDistanceStat(
                        club: club,
                        sampleCount: 0,
                        averageYards: nil,
                        medianYards: nil,
                        minYards: nil,
                        maxYards: nil,
                        dispersionYards: nil,
                        effectiveCarryYards: club.defaultCarryYards,
                        isLearned: false
                    )
                }

                // Trim extreme outliers when we have enough samples (>= 5) by dropping lowest/highest 10%.
                let trimmed: [Int]
                if values.count >= 5 {
                    let drop = max(1, values.count / 10)
                    trimmed = Array(values[drop..<(values.count - drop)])
                } else {
                    trimmed = values
                }

                let mean = Double(trimmed.reduce(0, +)) / Double(trimmed.count)
                let avgInt = Int(mean.rounded())
                let median: Int
                if values.count % 2 == 1 {
                    median = values[values.count / 2]
                } else {
                    median = Int((Double(values[values.count / 2 - 1] + values[values.count / 2]) / 2.0).rounded())
                }

                let variance = trimmed.reduce(0.0) { acc, v in
                    let d = Double(v) - mean
                    return acc + d * d
                } / Double(trimmed.count)
                let stdDev = sqrt(variance)
                let learned = values.count >= minimumSamplesToLearn

                return ClubDistanceStat(
                    club: club,
                    sampleCount: values.count,
                    averageYards: avgInt,
                    medianYards: median,
                    minYards: values.first,
                    maxYards: values.last,
                    dispersionYards: stdDev,
                    effectiveCarryYards: learned ? avgInt : club.defaultCarryYards,
                    isLearned: learned
                )
            }
    }

    static func recommend(
        playsLikeDistance: Int,
        unit: DistanceUnit = .yards,
        clubStats: [ClubDistanceStat]
    ) -> ClubRecommendation? {
        guard playsLikeDistance > 0 else { return nil }
        let targetYards = unit == .yards
            ? playsLikeDistance
            : Int((Double(playsLikeDistance) / GeoMath.metersPerYard).rounded())

        let inBag = clubStats.filter { $0.club.isInBag && $0.effectiveCarryYards > 0 }
        guard !inBag.isEmpty else { return nil }

        // Prefer a club that covers the distance (slight bonus for >= target - 3 yd so golfers don't come up short).
        let ranked = inBag.sorted { a, b in
            let scoreA = abs(Double(a.effectiveCarryYards - targetYards)) + (a.effectiveCarryYards < targetYards - 3 ? 2.5 : 0)
            let scoreB = abs(Double(b.effectiveCarryYards - targetYards)) + (b.effectiveCarryYards < targetYards - 3 ? 2.5 : 0)
            if scoreA == scoreB {
                return a.effectiveCarryYards > b.effectiveCarryYards
            }
            return scoreA < scoreB
        }

        guard let primary = ranked.first else { return nil }
        let alternate = ranked.dropFirst().first.flatMap { candidate in
            abs(candidate.effectiveCarryYards - targetYards) <= 15 ? candidate : nil
        }

        return ClubRecommendation(
            primary: primary,
            alternate: alternate,
            targetYards: targetYards,
            deltaYards: primary.effectiveCarryYards - targetYards
        )
    }
}

@MainActor
final class BagStore: ObservableObject {
    static let shared = BagStore()

    @Published var clubs: [GolfClub] = GolfClub.standardBag
    @Published var trackedShots: [TrackedShot] = []

    private let bagURL: URL
    private let shotsURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(directory: URL? = nil) {
        let baseDir: URL
        if let directory {
            baseDir = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            baseDir = support.appendingPathComponent("ParBuddy", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        bagURL = baseDir.appendingPathComponent("bag.json")
        shotsURL = baseDir.appendingPathComponent("tracked-shots.json")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        decoder = dec

        load()
    }

    var clubStats: [ClubDistanceStat] {
        ClubAnalytics.stats(clubs: clubs, shots: trackedShots)
    }

    var inBagClubs: [GolfClub] {
        clubs.filter(\.isInBag).sorted { $0.sortOrder < $1.sortOrder }
    }

    func recommendation(for playsLikeDistance: Int, unit: DistanceUnit) -> ClubRecommendation? {
        ClubAnalytics.recommend(playsLikeDistance: playsLikeDistance, unit: unit, clubStats: clubStats)
    }

    func toggleClub(_ id: String) {
        guard let idx = clubs.firstIndex(where: { $0.id == id }) else { return }
        clubs[idx].isInBag.toggle()
        persistBag()
    }

    func setCarryYards(_ yards: Int, for id: String) {
        guard let idx = clubs.firstIndex(where: { $0.id == id }) else { return }
        clubs[idx].defaultCarryYards = min(max(yards, 20), 340)
        persistBag()
    }

    func addCustomClub(name: String, shortName: String, carryYards: Int) {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        let cleanShort = shortName.trimmingCharacters(in: .whitespacesAndNewlines)
        let club = GolfClub(
            id: "custom-\(UUID().uuidString.prefix(8))",
            name: cleanName,
            shortName: cleanShort.isEmpty ? String(cleanName.prefix(3)).uppercased() : cleanShort,
            defaultCarryYards: min(max(carryYards, 20), 340),
            isInBag: true,
            sortOrder: (clubs.map(\.sortOrder).max() ?? 0) + 1
        )
        clubs.append(club)
        persistBag()
    }

    func resetBagToDefaults() {
        clubs = GolfClub.standardBag
        persistBag()
    }

    func recordShot(_ shot: TrackedShot) {
        if let idx = trackedShots.firstIndex(where: { $0.id == shot.id }) {
            trackedShots[idx] = shot
        } else {
            trackedShots.insert(shot, at: 0)
        }
        persistShots()
    }

    func deleteShot(id: UUID) {
        trackedShots.removeAll { $0.id == id }
        persistShots()
    }

    private func load() {
        if let data = try? Data(contentsOf: bagURL),
           let decoded = try? decoder.decode([GolfClub].self, from: data),
           !decoded.isEmpty {
            clubs = decoded
        }
        if let data = try? Data(contentsOf: shotsURL),
           let decoded = try? decoder.decode([TrackedShot].self, from: data) {
            trackedShots = decoded
        }
    }

    private func persistBag() {
        if let data = try? encoder.encode(clubs) {
            try? data.write(to: bagURL, options: .atomic)
        }
    }

    private func persistShots() {
        if let data = try? encoder.encode(trackedShots) {
            try? data.write(to: shotsURL, options: .atomic)
        }
    }
}
