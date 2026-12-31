import Foundation
import SwiftUI

/// Draft created in Round Setup before the solo round starts.
struct GroupSetupDraft: Equatable {
    var players: [GroupPlayer]
    var games: [SideGame]
    var syncWithFriends: Bool
}

@MainActor
final class GroupPlayController: ObservableObject {
    static let shared = GroupPlayController()

    /// Group attached to the active solo round on this phone (hosted).
    @Published var activeGroup: GroupRound?
    /// Groups this phone joined from a friend's phone.
    @Published var joinedGroups: [GroupRound] = []
    /// Finished group rounds, newest first.
    @Published var finishedGroups: [GroupRound] = []
    @Published var pendingDraft: GroupSetupDraft?
    @Published var pendingJoinCode: String?
    @Published var showJoinSheet = false
    @Published var syncMessage: String?
    @Published var lastError: String?

    private let store: GroupRoundStore
    private let api = GroupAPI()
    private var pendingScoreKeys: [UUID: Set<String>] = [:]
    private var pollTask: Task<Void, Never>?
    private var knownActiveRoundId: UUID?

    init(store: GroupRoundStore = .shared) {
        self.store = store
        reload()
    }

    private var token: String? { KeychainTokenStore.load() }
    private var myUserId: String? { SocialStore.shared.user?.id }

    func reload() {
        let all = store.loadAll()
        joinedGroups = all.filter { !$0.isHost && !$0.isFinished }
        finishedGroups = all.filter { $0.isFinished }.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    // MARK: Round lifecycle

    /// Called when the active round view appears or the active round changes.
    func attach(to round: GolfRound?) {
        guard let round else {
            activeGroup = nil
            knownActiveRoundId = nil
            return
        }
        if knownActiveRoundId == round.id, activeGroup != nil { return }
        knownActiveRoundId = round.id

        if let existing = store.group(forRound: round.id) {
            activeGroup = existing
            startPolling()
            return
        }
        guard let draft = pendingDraft else {
            activeGroup = nil
            return
        }
        pendingDraft = nil
        var players = draft.players
        // Player 0 is always "me" and mirrors the solo scorecard.
        if !players.isEmpty {
            players[0].isMe = true
            players[0].userId = myUserId
            for score in round.scores {
                if let strokes = score.strokes { players[0].scores[score.hole] = strokes }
            }
        }
        // Convert each player's handicap index into a course handicap for their tee.
        let fullPar = round.course.holes.reduce(0) { $0 + $1.par }
        for i in players.indices {
            let tee = round.course.tees.first(where: { $0.id == players[i].teeId })
            players[i].handicap = Double(GroupHandicapMath.courseHandicap(index: players[i].handicap, tee: tee, par: fullPar))
        }
        let indexes = GroupHandicapMath.defaultStrokeIndexes(holes: round.course.holes, teeId: round.teeId)
        let holes = round.course.holes.map {
            GroupHoleInfo(number: $0.number, par: $0.par, strokeIndex: indexes[$0.number] ?? $0.number)
        }
        let group = GroupRound(
            roundId: round.id,
            courseName: round.course.name,
            holes: holes,
            holeOrder: round.playedHoles,
            players: players,
            games: draft.games,
            isHost: true
        )
        activeGroup = group
        store.upsert(group)
        if draft.syncWithFriends, token != nil {
            Task { await createRemote(groupId: group.id) }
        }
        startPolling()
    }

    /// Mirrors the solo scorecard into the host's own row.
    func mirrorMyScore(round: GolfRound?) {
        guard let round, var group = activeGroup, group.roundId == round.id,
              let idx = group.players.firstIndex(where: { $0.isMe }) else { return }
        var changed: [(Int, Int)] = []
        for score in round.scores {
            guard let strokes = score.strokes else { continue }
            if group.players[idx].scores[score.hole] != strokes {
                group.players[idx].scores[score.hole] = strokes
                changed.append((score.hole, strokes))
            }
        }
        guard !changed.isEmpty else { return }
        activeGroup = group
        store.upsert(group)
        let playerId = group.players[idx].id
        for (hole, strokes) in changed {
            pushScore(groupId: group.id, playerId: playerId, hole: hole, strokes: strokes)
        }
    }

    func roundFinished(roundId: UUID?) {
        guard let roundId, var group = activeGroup ?? store.group(forRound: roundId), group.roundId == roundId else { return }
        group.finishedAt = Date()
        store.upsert(group)
        if let remoteId = group.remoteId, group.isHost, let token {
            Task { _ = try? await api.finish(token: token, remoteId: remoteId) }
        }
        activeGroup = nil
        knownActiveRoundId = nil
        reload()
    }

    // MARK: Scoring

    func group(id: UUID) -> GroupRound? {
        if activeGroup?.id == id { return activeGroup }
        return joinedGroups.first(where: { $0.id == id }) ?? store.loadAll().first(where: { $0.id == id })
    }

    private func update(_ group: GroupRound) {
        store.upsert(group)
        if activeGroup?.id == group.id { activeGroup = group }
        if let idx = joinedGroups.firstIndex(where: { $0.id == group.id }) {
            if group.isFinished { joinedGroups.remove(at: idx) } else { joinedGroups[idx] = group }
        }
        if group.isFinished { reload() }
    }

    /// Whether this phone may edit a player's score.
    func canEdit(player: GroupPlayer, in group: GroupRound) -> Bool {
        if group.isFinished { return false }
        if group.isHost { return true }
        return player.isMe
    }

    func setScore(groupId: UUID, playerId: UUID, hole: Int, strokes: Int?) {
        guard var group = group(id: groupId),
              let idx = group.players.firstIndex(where: { $0.id == playerId }),
              canEdit(player: group.players[idx], in: group) else { return }
        if let strokes {
            group.players[idx].scores[hole] = min(max(strokes, 1), 20)
        } else {
            group.players[idx].scores[hole] = nil
        }
        update(group)
        pushScore(groupId: groupId, playerId: playerId, hole: hole, strokes: group.players[idx].scores[hole])
    }

    func updateGames(groupId: UUID, games: [SideGame]) {
        guard var group = group(id: groupId), group.isHost else { return }
        group.games = games
        update(group)
        pushSetup(group)
    }

    func updatePlayers(groupId: UUID, players: [GroupPlayer]) {
        guard var group = group(id: groupId), group.isHost else { return }
        group.players = players
        update(group)
        pushSetup(group)
    }

    func finishJoinedGroup(id: UUID) {
        guard var group = group(id: id) else { return }
        group.finishedAt = Date()
        update(group)
    }

    // MARK: Sync

    private func createRemote(groupId: UUID) async {
        guard let token, let group = group(id: groupId), group.remoteId == nil else { return }
        do {
            let remote = try await api.create(token: token, group: group)
            guard var latest = self.group(id: groupId) else { return }
            latest.remoteId = remote.id
            latest.joinCode = remote.joinCode
            latest.remoteVersion = remote.version
            update(latest)
            syncMessage = "Group round live · code \(remote.joinCode)"
            // Push any scores entered before the group was created.
            for p in latest.players {
                for (hole, strokes) in p.scores {
                    pushScore(groupId: latest.id, playerId: p.id, hole: hole, strokes: strokes)
                }
            }
        } catch {
            syncMessage = "Group is saved on this phone. Live sync unavailable: \(error.localizedDescription)"
        }
    }

    private func pushScore(groupId: UUID, playerId: UUID, hole: Int, strokes: Int?) {
        guard let group = group(id: groupId), let remoteId = group.remoteId, let token else { return }
        let key = "\(playerId.uuidString.lowercased()):\(hole)"
        pendingScoreKeys[groupId, default: []].insert(key)
        Task {
            defer { pendingScoreKeys[groupId]?.remove(key) }
            do {
                let remote = try await api.postScore(token: token, remoteId: remoteId, playerId: playerId, hole: hole, strokes: strokes)
                applyRemote(remote, to: groupId)
            } catch {
                syncMessage = "Score saved on this phone; sync failed."
            }
        }
    }

    private func pushSetup(_ group: GroupRound) {
        guard let remoteId = group.remoteId, group.isHost, let token else { return }
        Task {
            if let remote = try? await api.updateSetup(token: token, remoteId: remoteId, group: group) {
                applyRemote(remote, to: group.id)
            }
        }
    }

    private func applyRemote(_ remote: RemoteGroup, to groupId: UUID) {
        guard var group = group(id: groupId) else { return }
        group.apply(remote: remote, myUserId: myUserId, pendingKeys: pendingScoreKeys[groupId] ?? [])
        update(group)
    }

    func refresh(groupId: UUID) async {
        guard let group = group(id: groupId), let remoteId = group.remoteId, let token else { return }
        if let remote = try? await api.fetch(token: token, remoteId: remoteId) {
            applyRemote(remote, to: groupId)
        }
    }

    func refreshJoined() async {
        guard let token else { return }
        if let remotes = try? await api.listMine(token: token) {
            for remote in remotes where remote.hostUserId != myUserId {
                if var existing = store.loadAll().first(where: { $0.remoteId == remote.id }) {
                    existing.apply(remote: remote, myUserId: myUserId, pendingKeys: pendingScoreKeys[existing.id] ?? [])
                    store.upsert(existing)
                } else if remote.status == "active" {
                    store.upsert(GroupRound.from(remote: remote, myUserId: myUserId))
                }
            }
            reload()
        }
        for g in joinedGroups { await refresh(groupId: g.id) }
    }

    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self else { return }
                if let active = self.activeGroup, active.remoteId != nil {
                    await self.refresh(groupId: active.id)
                }
                for g in self.joinedGroups where g.remoteId != nil {
                    await self.refresh(groupId: g.id)
                }
            }
        }
    }

    // MARK: Join

    @discardableResult
    func handleURL(_ url: URL) -> Bool {
        guard let code = GroupJoinCodeParser.parse(url) else { return false }
        pendingJoinCode = code
        showJoinSheet = true
        return true
    }

    func join(code: String) async -> GroupRound? {
        guard let token else {
            lastError = "Sign in with Apple on the Friends tab to join a friend's group round."
            return nil
        }
        do {
            let remote = try await api.join(token: token, code: code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
            var group: GroupRound
            if let existing = store.loadAll().first(where: { $0.remoteId == remote.id }) {
                group = existing
                group.apply(remote: remote, myUserId: myUserId)
            } else {
                group = GroupRound.from(remote: remote, myUserId: myUserId)
            }
            store.upsert(group)
            reload()
            if group.isHost { activeGroup = group }
            startPolling()
            lastError = nil
            return group
        } catch {
            lastError = "Couldn't join that group: \(error.localizedDescription)"
            return nil
        }
    }
}
