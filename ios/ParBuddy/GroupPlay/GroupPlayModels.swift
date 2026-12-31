import Foundation

// MARK: - Group play models
//
// Group play lives beside the solo round instead of inside `GolfRound`, so solo
// scoring, history, and the stored round format stay untouched. A `GroupRound`
// is linked to the solo round by `roundId` and saved in its own file.

enum GroupStakeUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case points
    case dollars

    var id: String { rawValue }
    var label: String { self == .points ? "Points" : "Dollars ($)" }
    var symbol: String { self == .points ? "pts" : "$" }
}

struct GroupStake: Codable, Hashable, Sendable {
    var amount: Double
    var unit: GroupStakeUnit

    static let none = GroupStake(amount: 0, unit: .points)

    /// "5 pts" or "$5".
    func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        let number = rounded == rounded.rounded()
            ? String(Int(rounded))
            : String(format: "%.2f", rounded)
        switch unit {
        case .points: return "\(number) pts"
        case .dollars: return "$\(number)"
        }
    }
}

enum SideGameKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case skins
    case nassau
    case stableford
    case matchPlay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .skins: return "Skins"
        case .nassau: return "Nassau"
        case .stableford: return "Stableford"
        case .matchPlay: return "Match Play"
        }
    }

    var icon: String {
        switch self {
        case .skins: return "dollarsign.circle"
        case .nassau: return "flag.2.crossed"
        case .stableford: return "star.circle"
        case .matchPlay: return "person.2"
        }
    }
}

enum MatchPlayFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case singles
    case bestBall

    var id: String { rawValue }
    var title: String { self == .singles ? "1 v 1" : "2 v 2 Best Ball" }
}

enum NassauSegment: String, Codable, CaseIterable, Sendable {
    case front
    case back
    case overall

    var title: String {
        switch self {
        case .front: return "Front"
        case .back: return "Back"
        case .overall: return "Overall"
        }
    }
}

/// A manual Nassau press. `pairIndex` selects the match when Nassau is played
/// round-robin between 3 or 4 individuals.
struct NassauPress: Codable, Hashable, Sendable, Identifiable {
    var id: UUID = UUID()
    var segment: NassauSegment
    var startHole: Int
    var pairIndex: Int = 0
}

struct SideGame: Codable, Hashable, Sendable, Identifiable {
    var id: UUID = UUID()
    var kind: SideGameKind
    /// Net scoring applies handicap strokes. Match play and Nassau default to net.
    var useNet: Bool = true
    var stake: GroupStake = GroupStake(amount: 1, unit: .points)
    /// Skins: tied holes carry their skin to the next hole.
    var skinsCarryovers: Bool = true
    /// Nassau: automatically press a bet when a side goes 2 down.
    var nassauAutoPress: Bool = false
    var nassauPresses: [NassauPress] = []
    var matchFormat: MatchPlayFormat = .singles
    /// Player ids on each side of a match. Empty means "use defaults".
    var sideA: [UUID] = []
    var sideB: [UUID] = []

    static func make(_ kind: SideGameKind) -> SideGame {
        var game = SideGame(kind: kind)
        if kind == .skins || kind == .stableford { game.useNet = false }
        return game
    }
}

struct GroupPlayer: Codable, Hashable, Sendable, Identifiable {
    var id: UUID = UUID()
    /// Friends account id when this player is a ParBuddy friend; nil for guests and for "me" when signed out.
    var userId: String?
    var name: String
    var isMe: Bool = false
    var teeId: String
    /// Handicap index (or playing handicap when the course has no rating/slope).
    var handicap: Double
    /// 0 or 1 for team games (2 v 2).
    var team: Int = 0
    /// Gross strokes by hole number.
    var scores: [Int: Int] = [:]

    var isGuest: Bool { userId == nil && !isMe }
}

struct GroupHoleInfo: Codable, Hashable, Sendable {
    var number: Int
    var par: Int
    var strokeIndex: Int
}

struct GroupRound: Codable, Hashable, Sendable, Identifiable {
    var id: UUID = UUID()
    /// The solo `GolfRound` this group belongs to, when hosted on this phone.
    var roundId: UUID?
    var courseName: String
    var holes: [GroupHoleInfo]
    /// Hole numbers in the order they are played.
    var holeOrder: [Int]
    var players: [GroupPlayer]
    var games: [SideGame]
    /// Server id when the group is synced for friends to join.
    var remoteId: String?
    var joinCode: String?
    /// True when this phone hosts (created) the group.
    var isHost: Bool = true
    /// The player this phone scores for when joined as a friend.
    var myPlayerId: UUID?
    var createdAt: Date = Date()
    var finishedAt: Date?
    /// Last server version applied.
    var remoteVersion: Int = 0

    var isFinished: Bool { finishedAt != nil }

    func hole(_ number: Int) -> GroupHoleInfo? {
        holes.first(where: { $0.number == number })
    }

    func player(_ id: UUID) -> GroupPlayer? {
        players.first(where: { $0.id == id })
    }

    /// Holes where every player has a score, in play order, stopping at the first gap.
    var completedHolesInOrder: [Int] {
        var result: [Int] = []
        for hole in holeOrder {
            let allScored = players.allSatisfy { $0.scores[hole] != nil }
            if !allScored { break }
            result.append(hole)
        }
        return result
    }
}
