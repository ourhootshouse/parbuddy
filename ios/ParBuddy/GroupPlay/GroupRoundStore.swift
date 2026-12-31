import Foundation

// MARK: - Local persistence for group rounds

/// Saves group rounds in their own JSON file next to the solo round store.
final class GroupRoundStore: @unchecked Sendable {
    static let shared = GroupRoundStore()

    private let fileURL: URL
    private let queue = DispatchQueue(label: "com.ourhootshouse.parbuddy.groupstore")
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    init(directory: URL? = nil) {
        let dir: URL
        if let directory {
            dir = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("ParBuddy", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("group-rounds.json")
    }

    func loadAll() -> [GroupRound] {
        queue.sync {
            guard let data = try? Data(contentsOf: fileURL) else { return [] }
            return (try? decoder.decode([GroupRound].self, from: data)) ?? []
        }
    }

    func saveAll(_ groups: [GroupRound]) {
        queue.sync {
            guard let data = try? encoder.encode(groups) else { return }
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func upsert(_ group: GroupRound) {
        var all = loadAll()
        if let idx = all.firstIndex(where: { $0.id == group.id }) {
            all[idx] = group
        } else {
            all.append(group)
        }
        saveAll(all)
    }

    func group(forRound roundId: UUID) -> GroupRound? {
        loadAll().first(where: { $0.roundId == roundId })
    }

    func remove(id: UUID) {
        saveAll(loadAll().filter { $0.id != id })
    }
}

// MARK: - Wire format shared with the Worker

struct RemoteGroupPlayer: Codable, Hashable, Sendable {
    var id: String
    var userId: String?
    var name: String
    var teeId: String
    var handicap: Double
    var team: Int
    var scores: [String: Int]
}

struct RemoteGroupHole: Codable, Hashable, Sendable {
    var number: Int
    var par: Int
    var strokeIndex: Int
}

struct RemoteGroupEvent: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var kind: String
    var hole: Int?
    var text: String
    var createdAt: String
}

struct RemoteGroup: Codable, Hashable, Sendable {
    var id: String
    var joinCode: String
    var hostUserId: String
    var courseName: String
    var status: String
    var version: Int
    var holeOrder: [Int]
    var holes: [RemoteGroupHole]
    var players: [RemoteGroupPlayer]
    var games: [SideGame]
    var events: [RemoteGroupEvent]?
    var updatedAt: String
}

struct RemoteGroupEnvelope: Codable, Sendable {
    var group: RemoteGroup
}

struct RemoteGroupList: Codable, Sendable {
    var groups: [RemoteGroup]
}

extension GroupRound {
    /// Builds the payload the Worker stores. Player ids are lowercased UUID strings.
    func remotePlayers() -> [RemoteGroupPlayer] {
        players.map { p in
            var scores: [String: Int] = [:]
            for (hole, strokes) in p.scores { scores[String(hole)] = strokes }
            return RemoteGroupPlayer(
                id: p.id.uuidString.lowercased(),
                userId: p.userId,
                name: p.name,
                teeId: p.teeId,
                handicap: p.handicap,
                team: p.team,
                scores: scores
            )
        }
    }

    func remoteHoles() -> [RemoteGroupHole] {
        holes.map { RemoteGroupHole(number: $0.number, par: $0.par, strokeIndex: $0.strokeIndex) }
    }

    /// Applies server state. Scores from the server replace local ones for every
    /// player except those with unsynced local edits (passed in `pendingKeys`,
    /// formatted "playerId:hole").
    mutating func apply(remote: RemoteGroup, myUserId: String?, pendingKeys: Set<String> = []) {
        remoteId = remote.id
        joinCode = remote.joinCode
        remoteVersion = remote.version
        isHost = myUserId != nil && remote.hostUserId == myUserId
        games = remote.games.isEmpty ? games : remote.games
        if !remote.holes.isEmpty {
            holes = remote.holes.map { GroupHoleInfo(number: $0.number, par: $0.par, strokeIndex: $0.strokeIndex) }
        }
        if !remote.holeOrder.isEmpty { holeOrder = remote.holeOrder }
        courseName = remote.courseName

        var merged: [GroupPlayer] = []
        for rp in remote.players {
            guard let pid = UUID(uuidString: rp.id) else { continue }
            var player = players.first(where: { $0.id == pid }) ?? GroupPlayer(
                id: pid, userId: rp.userId, name: rp.name, teeId: rp.teeId, handicap: rp.handicap
            )
            player.userId = rp.userId
            player.name = rp.name
            player.teeId = rp.teeId
            player.handicap = rp.handicap
            player.team = rp.team
            player.isMe = myUserId != nil && rp.userId == myUserId
            var scores: [Int: Int] = [:]
            for (hole, strokes) in rp.scores {
                if let h = Int(hole) { scores[h] = strokes }
            }
            for (hole, strokes) in player.scores where pendingKeys.contains("\(pid.uuidString.lowercased()):\(hole)") {
                scores[hole] = strokes
            }
            player.scores = scores
            merged.append(player)
        }
        if !merged.isEmpty { players = merged }
        myPlayerId = players.first(where: { $0.isMe })?.id
        if remote.status == "finished", finishedAt == nil { finishedAt = Date() }
        if remote.status == "active" { finishedAt = nil }
    }

    static func from(remote: RemoteGroup, myUserId: String?) -> GroupRound {
        var group = GroupRound(
            roundId: nil,
            courseName: remote.courseName,
            holes: [],
            holeOrder: remote.holeOrder,
            players: [],
            games: remote.games,
            isHost: false
        )
        group.apply(remote: remote, myUserId: myUserId)
        return group
    }
}

enum GroupJoinCodeParser {
    /// Accepts parbuddy://group/CODE and https://parbuddy.ourhootshouse.workers.dev/group/CODE.
    static func parse(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        var candidate: String?
        if scheme == "parbuddy", url.host?.lowercased() == "group" {
            candidate = url.pathComponents.dropFirst().first
        } else if scheme == "https", url.host?.lowercased() == "parbuddy.ourhootshouse.workers.dev" {
            let comps = url.pathComponents.filter { $0 != "/" }
            if comps.count >= 2, comps[0].lowercased() == "group" { candidate = comps[1] }
        }
        guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              raw.count >= 4, raw.count <= 10,
              raw.allSatisfy({ $0.isLetter || $0.isNumber }) else { return nil }
        return raw
    }
}
