import Foundation

// MARK: - Handicap strokes

enum GroupHandicapMath {
    /// Course handicap from a handicap index using the WHS formula when the tee
    /// has a rating and slope: HI × slope / 113 + (rating − par). Otherwise the
    /// rounded index is used as the playing handicap.
    static func courseHandicap(index: Double, tee: TeeSet?, par: Int) -> Int {
        if let slope = tee?.slope, let rating = tee?.rating, slope > 0 {
            return Int((index * Double(slope) / 113.0 + (rating - Double(par))).rounded())
        }
        return Int(index.rounded())
    }

    /// Strokes a player receives on a hole.
    ///
    /// - Positive handicaps: one stroke on every hole when the handicap is at
    ///   least the hole count, plus one more on the lowest stroke indexes for the
    ///   remainder. A 20 handicap gets 2 strokes on SI 1–2 and 1 elsewhere.
    /// - Plus handicaps (negative): strokes are given back on the easiest holes
    ///   first (highest stroke index).
    static func strokesReceived(handicap: Int, strokeIndex: Int, holeCount: Int) -> Int {
        guard holeCount > 0, strokeIndex >= 1 else { return 0 }
        if handicap >= 0 {
            let base = handicap / holeCount
            let extra = handicap % holeCount
            return base + (strokeIndex <= extra ? 1 : 0)
        }
        let owed = -handicap
        let base = owed / holeCount
        let extra = owed % holeCount
        return -(base + (strokeIndex > holeCount - extra ? 1 : 0))
    }

    /// Default stroke indexes when the course data has none: holes ranked by
    /// length (longest = SI 1), falling back to hole number.
    static func defaultStrokeIndexes(holes: [HoleGeometry], teeId: String?) -> [Int: Int] {
        let ranked = holes.sorted { a, b in
            let ya = (teeId.flatMap { a.teeYards?[$0] } ?? a.yards) ?? 0
            let yb = (teeId.flatMap { b.teeYards?[$0] } ?? b.yards) ?? 0
            if ya != yb { return ya > yb }
            return a.number < b.number
        }
        var result: [Int: Int] = [:]
        for (idx, hole) in ranked.enumerated() {
            result[hole.number] = idx + 1
        }
        return result
    }

    /// Stroke index rank of each played hole within the played set (1 = hardest).
    /// For a full 18 this equals the stroke index; for 9 holes it becomes 1...9.
    static func ranks(holes: [GroupHoleInfo], played: [Int]) -> [Int: Int] {
        let playedSet = Set(played)
        let subset = holes.filter { playedSet.contains($0.number) }
        let sorted = subset.sorted { a, b in
            if a.strokeIndex != b.strokeIndex { return a.strokeIndex < b.strokeIndex }
            return a.number < b.number
        }
        var result: [Int: Int] = [:]
        for (idx, hole) in sorted.enumerated() {
            result[hole.number] = idx + 1
        }
        return result
    }
}

// MARK: - Results

struct GameLedgerEntry: Hashable, Sendable, Identifiable {
    var hole: Int?
    var text: String
    var id: String { "\(hole ?? 0)-\(text)" }
}

struct SettlementLine: Hashable, Sendable, Identifiable {
    var from: String
    var to: String
    var amount: Double
    var text: String
    var id: String { "\(from)-\(to)-\(text)" }
}

struct SideGameResult: Hashable, Sendable, Identifiable {
    var gameId: UUID
    var kind: SideGameKind
    var title: String
    /// One-line live status, e.g. "Josh 2 up thru 7" or "Skin carries: 3".
    var statusLine: String
    /// Extra status lines (Nassau bets, skins table).
    var detailLines: [String]
    /// Hole-by-hole ledger.
    var ledger: [GameLedgerEntry]
    /// Net balance per player id. Positive means the player is owed money.
    var balances: [UUID: Double]
    var settlement: [SettlementLine]
    var isComplete: Bool

    var id: UUID { gameId }
}

enum SettlementMath {
    /// Simplifies net balances into the fewest "X owes Y" payments.
    static func settle(balances: [UUID: Double], names: [UUID: String], stake: GroupStake) -> [SettlementLine] {
        var debtors = balances.filter { $0.value < -0.004 }.map { (id: $0.key, amount: -$0.value) }
        var creditors = balances.filter { $0.value > 0.004 }.map { (id: $0.key, amount: $0.value) }
        debtors.sort { $0.amount != $1.amount ? $0.amount > $1.amount : (names[$0.id] ?? "") < (names[$1.id] ?? "") }
        creditors.sort { $0.amount != $1.amount ? $0.amount > $1.amount : (names[$0.id] ?? "") < (names[$1.id] ?? "") }
        var lines: [SettlementLine] = []
        var i = 0
        var j = 0
        while i < debtors.count && j < creditors.count {
            let pay = min(debtors[i].amount, creditors[j].amount)
            if pay > 0.004 {
                let from = names[debtors[i].id] ?? "Player"
                let to = names[creditors[j].id] ?? "Player"
                lines.append(SettlementLine(from: from, to: to, amount: pay, text: "\(from) owes \(to) \(stake.format(pay))"))
            }
            debtors[i].amount -= pay
            creditors[j].amount -= pay
            if debtors[i].amount <= 0.004 { i += 1 }
            if creditors[j].amount <= 0.004 { j += 1 }
        }
        return lines
    }
}

// MARK: - Engine

enum GroupGameEngine {
    struct Context {
        var group: GroupRound
        /// Played holes in play order.
        var order: [Int]
        /// Stroke-index rank per played hole.
        var ranks: [Int: Int]
        var holeCount: Int

        init(group: GroupRound) {
            self.group = group
            self.order = group.holeOrder
            self.ranks = GroupHandicapMath.ranks(holes: group.holes, played: group.holeOrder)
            self.holeCount = max(1, group.holeOrder.count)
        }

        func par(_ hole: Int) -> Int { group.hole(hole)?.par ?? 4 }

        func playingHandicap(_ player: GroupPlayer) -> Int { Int(player.handicap.rounded()) }

        /// Handicap scaled for 9-hole rounds (half, rounded).
        func scaledHandicap(_ value: Int) -> Int {
            guard holeCount <= 9 else { return value }
            return Int((Double(value) / 2.0).rounded())
        }

        func strokes(_ player: GroupPlayer, hole: Int) -> Int {
            let hcp = scaledHandicap(playingHandicap(player))
            return GroupHandicapMath.strokesReceived(handicap: hcp, strokeIndex: ranks[hole] ?? hole, holeCount: holeCount)
        }

        func gross(_ player: GroupPlayer, hole: Int) -> Int? { player.scores[hole] }

        func net(_ player: GroupPlayer, hole: Int, useNet: Bool) -> Int? {
            guard let g = player.scores[hole] else { return nil }
            return useNet ? g - strokes(player, hole: hole) : g
        }

        func name(_ id: UUID) -> String { group.player(id)?.name ?? "Player" }

        var names: [UUID: String] {
            Dictionary(uniqueKeysWithValues: group.players.map { ($0.id, $0.name) })
        }
    }

    static func results(for group: GroupRound) -> [SideGameResult] {
        let ctx = Context(group: group)
        return group.games.map { game in
            switch game.kind {
            case .skins: return skins(game, ctx)
            case .stableford: return stableford(game, ctx)
            case .matchPlay: return matchPlay(game, ctx)
            case .nassau: return nassau(game, ctx)
            }
        }
    }

    // MARK: Skins

    static func skins(_ game: SideGame, _ ctx: Context) -> SideGameResult {
        let players = ctx.group.players
        var won: [UUID: Double] = [:]
        for p in players { won[p.id] = 0 }
        var carry = 0
        var ledger: [GameLedgerEntry] = []
        var lastLine = "No holes scored yet"
        var thru = 0

        for hole in ctx.order {
            let scores: [(GroupPlayer, Int)] = players.compactMap { p in
                ctx.net(p, hole: hole, useNet: game.useNet).map { (p, $0) }
            }
            guard scores.count == players.count, players.count >= 2 else { break }
            thru += 1
            let low = scores.map(\.1).min() ?? 0
            let winners = scores.filter { $0.1 == low }
            if winners.count == 1, let winner = winners.first?.0 {
                let skins = carry + 1
                won[winner.id, default: 0] += Double(skins)
                ledger.append(GameLedgerEntry(hole: hole, text: skins > 1
                    ? "Hole \(hole): \(winner.name) wins \(skins) skins"
                    : "Hole \(hole): \(winner.name) wins the skin"))
                lastLine = skins > 1 ? "\(winner.name) won \(skins) skins on \(hole)" : "\(winner.name) won the skin on \(hole)"
                carry = 0
            } else if game.skinsCarryovers {
                carry += 1
                ledger.append(GameLedgerEntry(hole: hole, text: "Hole \(hole): tied, skin carries (\(carry))"))
                lastLine = "Hole \(hole) tied"
            } else {
                ledger.append(GameLedgerEntry(hole: hole, text: "Hole \(hole): tied, no skin"))
                lastLine = "Hole \(hole) tied"
            }
        }

        let allDone = thru == ctx.order.count && thru > 0
        if allDone && carry > 0 {
            // Unclaimed skins at the end are split evenly among all players.
            let share = Double(carry) / Double(players.count)
            for p in players { won[p.id, default: 0] += share }
            ledger.append(GameLedgerEntry(hole: nil, text: "\(carry) carried skin\(carry == 1 ? "" : "s") split evenly"))
        }

        var balances: [UUID: Double] = [:]
        let total = won.values.reduce(0, +)
        let n = Double(players.count)
        if n > 1 {
            for p in players {
                // Each skin is worth the stake from every other player.
                balances[p.id] = game.stake.amount * ((won[p.id] ?? 0) * n - total)
            }
        }

        let standings = players
            .sorted { (won[$0.id] ?? 0) > (won[$1.id] ?? 0) }
            .map { "\($0.name) \(formatSkins(won[$0.id] ?? 0))" }
            .joined(separator: " · ")
        var status: String
        if thru == 0 {
            status = "Skins: no holes scored yet"
        } else if carry > 0 && !allDone {
            status = "Skin carries: \(carry) · next hole worth \(carry + 1)"
        } else {
            status = lastLine
        }
        if allDone { status = "Final · " + standings }

        return SideGameResult(
            gameId: game.id,
            kind: .skins,
            title: "Skins (\(game.useNet ? "net" : "gross"))",
            statusLine: status,
            detailLines: thru > 0 ? [standings] : [],
            ledger: ledger,
            balances: balances,
            settlement: SettlementMath.settle(balances: balances, names: ctx.names, stake: game.stake),
            isComplete: allDone
        )
    }

    static func formatSkins(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        let text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.2f", rounded)
        return "\(text) skin\(rounded == 1 ? "" : "s")"
    }

    // MARK: Stableford

    static func stablefordPoints(score: Int, par: Int) -> Int {
        max(0, 2 - (score - par))
    }

    static func stableford(_ game: SideGame, _ ctx: Context) -> SideGameResult {
        let players = ctx.group.players
        var points: [UUID: Int] = [:]
        var holesScored: [UUID: Int] = [:]
        var ledger: [GameLedgerEntry] = []
        for hole in ctx.order {
            var parts: [String] = []
            for p in players {
                guard let s = ctx.net(p, hole: hole, useNet: game.useNet) else { continue }
                let pts = stablefordPoints(score: s, par: ctx.par(hole))
                points[p.id, default: 0] += pts
                holesScored[p.id, default: 0] += 1
                parts.append("\(p.name) \(pts)")
            }
            if !parts.isEmpty {
                ledger.append(GameLedgerEntry(hole: hole, text: "Hole \(hole): " + parts.joined(separator: ", ")))
            }
        }
        let thru = players.map { holesScored[$0.id] ?? 0 }.min() ?? 0
        let complete = players.allSatisfy { (holesScored[$0.id] ?? 0) == ctx.order.count } && !ctx.order.isEmpty

        // Each pair settles on the difference in points.
        var balances: [UUID: Double] = [:]
        for p in players { balances[p.id] = 0 }
        for i in players.indices {
            for j in players.indices where j > i {
                let a = players[i], b = players[j]
                let diff = Double((points[a.id] ?? 0) - (points[b.id] ?? 0)) * game.stake.amount
                balances[a.id, default: 0] += diff
                balances[b.id, default: 0] -= diff
            }
        }

        let standings = players
            .sorted { (points[$0.id] ?? 0) > (points[$1.id] ?? 0) }
            .map { "\($0.name) \(points[$0.id] ?? 0)" }
            .joined(separator: " · ")
        let status: String
        if thru == 0 && points.isEmpty {
            status = "Stableford: no scores yet"
        } else if complete {
            status = "Final · " + standings
        } else {
            status = standings + " pts thru \(thru)"
        }
        return SideGameResult(
            gameId: game.id,
            kind: .stableford,
            title: "Stableford (\(game.useNet ? "net" : "gross"))",
            statusLine: status,
            detailLines: [],
            ledger: ledger,
            balances: balances,
            settlement: SettlementMath.settle(balances: balances, names: ctx.names, stake: game.stake),
            isComplete: complete
        )
    }

    // MARK: Match play sides

    struct Side: Hashable {
        var players: [GroupPlayer]
        var name: String
    }

    /// Resolves the two sides of a match. Defaults: singles = first two players;
    /// best ball = teams by `team`, or players 1 & 3 vs 2 & 4.
    static func sides(for game: SideGame, group: GroupRound) -> (Side, Side)? {
        let players = group.players
        func named(_ ids: [UUID]) -> [GroupPlayer] { ids.compactMap { group.player($0) } }
        var a = named(game.sideA)
        var b = named(game.sideB)
        if game.matchFormat == .bestBall {
            if a.isEmpty || b.isEmpty {
                let t0 = players.filter { $0.team == 0 }
                let t1 = players.filter { $0.team == 1 }
                if t0.count == 2 && t1.count == 2 {
                    a = t0
                    b = t1
                } else if players.count == 4 {
                    a = [players[0], players[2]]
                    b = [players[1], players[3]]
                } else {
                    return nil
                }
            }
            guard a.count == 2, b.count == 2 else { return nil }
        } else {
            if a.isEmpty || b.isEmpty {
                guard players.count >= 2 else { return nil }
                a = [players[0]]
                b = [players[1]]
            }
            guard a.count == 1, b.count == 1 else { return nil }
        }
        let aIds = Set(a.map(\.id))
        guard b.allSatisfy({ !aIds.contains($0.id) }) else { return nil }
        return (
            Side(players: a, name: a.map(\.name).joined(separator: " & ")),
            Side(players: b, name: b.map(\.name).joined(separator: " & "))
        )
    }

    /// Match-play strokes: the lowest handicap in the match plays scratch and
    /// everyone else gets the difference, allocated by stroke index.
    static func matchStrokes(player: GroupPlayer, hole: Int, lowest: Int, ctx: Context) -> Int {
        let diff = ctx.scaledHandicap(ctx.playingHandicap(player)) - ctx.scaledHandicap(lowest)
        return GroupHandicapMath.strokesReceived(handicap: diff, strokeIndex: ctx.ranks[hole] ?? hole, holeCount: ctx.holeCount)
    }

    /// Best (lowest) score of a side on a hole, or nil if nobody on the side has scored.
    static func sideScore(_ side: Side, hole: Int, useNet: Bool, lowest: Int, ctx: Context) -> Int? {
        let scores: [Int] = side.players.compactMap { p in
            guard let g = p.scores[hole] else { return nil }
            return useNet ? g - matchStrokes(player: p, hole: hole, lowest: lowest, ctx: ctx) : g
        }
        return scores.min()
    }

    /// Result of one hole: 1 = side A wins, -1 = side B wins, 0 = halved, nil = not scored.
    static func holeOutcome(_ a: Side, _ b: Side, hole: Int, useNet: Bool, lowest: Int, ctx: Context) -> Int? {
        guard let sa = sideScore(a, hole: hole, useNet: useNet, lowest: lowest, ctx: ctx),
              let sb = sideScore(b, hole: hole, useNet: useNet, lowest: lowest, ctx: ctx) else { return nil }
        if sa < sb { return 1 }
        if sb < sa { return -1 }
        return 0
    }

    struct MatchState: Hashable {
        var lead: Int = 0 // positive = A up
        var played: Int = 0
        var total: Int
        var closedAt: Int? = nil // holes played when the match was decided
        var closedLead: Int = 0
        var closedRemaining: Int = 0

        var remaining: Int { total - played }
        var isClosed: Bool { closedAt != nil }

        mutating func apply(_ outcome: Int) {
            played += 1
            lead += outcome
            if closedAt == nil && abs(lead) > remaining {
                closedAt = played
                closedLead = lead
                closedRemaining = remaining
            }
        }

        func status(a: String, b: String, thruLabel: String) -> String {
            if closedAt != nil, closedRemaining > 0 {
                let winner = closedLead > 0 ? a : b
                return "\(winner) wins \(abs(closedLead)) & \(closedRemaining)"
            }
            if played == 0 { return "Not started" }
            if lead == 0 {
                return played == total ? "Halved" : "All square thru \(thruLabel)"
            }
            let leader = lead > 0 ? a : b
            if played == total {
                return "\(leader) wins \(abs(lead)) up"
            }
            if abs(lead) == remaining {
                return "\(leader) dormie \(abs(lead)) thru \(thruLabel)"
            }
            return "\(leader) \(abs(lead)) up thru \(thruLabel)"
        }
    }

    /// Plays a match over the given holes (in play order). Stops counting once closed.
    static func playMatch(_ a: Side, _ b: Side, holes: [Int], useNet: Bool, lowest: Int, ctx: Context) -> (MatchState, [GameLedgerEntry]) {
        var state = MatchState(total: holes.count)
        var ledger: [GameLedgerEntry] = []
        for hole in holes {
            guard let outcome = holeOutcome(a, b, hole: hole, useNet: useNet, lowest: lowest, ctx: ctx) else { break }
            state.apply(outcome)
            let text: String
            switch outcome {
            case 1: text = "Hole \(hole): \(a.name)"
            case -1: text = "Hole \(hole): \(b.name)"
            default: text = "Hole \(hole): halved"
            }
            ledger.append(GameLedgerEntry(hole: hole, text: text))
        }
        return (state, ledger)
    }

    static func lowestHandicap(_ sides: [Side], ctx: Context) -> Int {
        sides.flatMap(\.players).map { ctx.playingHandicap($0) }.min() ?? 0
    }

    static func matchPlay(_ game: SideGame, _ ctx: Context) -> SideGameResult {
        guard let (a, b) = sides(for: game, group: ctx.group) else {
            return SideGameResult(gameId: game.id, kind: .matchPlay, title: "Match Play",
                                  statusLine: game.matchFormat == .bestBall ? "2 v 2 needs four players" : "Match play needs two players",
                                  detailLines: [], ledger: [], balances: [:], settlement: [], isComplete: false)
        }
        let lowest = lowestHandicap([a, b], ctx: ctx)
        let (state, ledger) = playMatch(a, b, holes: ctx.order, useNet: game.useNet, lowest: lowest, ctx: ctx)
        let thruLabel = state.played > 0 ? "\(ctx.order[state.played - 1])" : "0"
        let status = state.status(a: a.name, b: b.name, thruLabel: thruLabel)

        var balances: [UUID: Double] = [:]
        let decided = state.isClosed || state.played == state.total
        if decided && state.lead != 0 {
            let winners = state.lead > 0 ? a : b
            let losers = state.lead > 0 ? b : a
            // Each loser pays each winner the stake.
            for w in winners.players { balances[w.id, default: 0] += game.stake.amount * Double(losers.players.count) }
            for l in losers.players { balances[l.id, default: 0] -= game.stake.amount * Double(winners.players.count) }
        }
        let complete = decided
        return SideGameResult(
            gameId: game.id,
            kind: .matchPlay,
            title: "Match Play \(game.matchFormat.title) (\(game.useNet ? "net" : "gross"))",
            statusLine: complete ? "Final · \(status)" : status,
            detailLines: [],
            ledger: ledger,
            balances: balances,
            settlement: SettlementMath.settle(balances: balances, names: ctx.names, stake: game.stake),
            isComplete: complete
        )
    }

    // MARK: Nassau

    struct NassauBet: Hashable {
        var segment: NassauSegment
        var label: String
        var holes: [Int]
        var isPress: Bool
    }

    struct PairMatch {
        var a: Side
        var b: Side
    }

    /// Nassau matches: one match for 2 players or 2 v 2 teams; otherwise every pair plays.
    static func nassauPairs(group: GroupRound, game: SideGame) -> [PairMatch] {
        let players = group.players
        if game.matchFormat == .bestBall, players.count == 4 {
            if let (a, b) = sides(for: game, group: group) {
                return [PairMatch(a: a, b: b)]
            }
        }
        if players.count == 2 {
            return [PairMatch(a: Side(players: [players[0]], name: players[0].name),
                              b: Side(players: [players[1]], name: players[1].name))]
        }
        var pairs: [PairMatch] = []
        for i in players.indices {
            for j in players.indices where j > i {
                pairs.append(PairMatch(a: Side(players: [players[i]], name: players[i].name),
                                       b: Side(players: [players[j]], name: players[j].name)))
            }
        }
        return pairs
    }

    static func nassauSegments(order: [Int]) -> [(NassauSegment, [Int])] {
        let front = order.filter { $0 <= 9 }
        let back = order.filter { $0 >= 10 }
        if front.isEmpty || back.isEmpty {
            return [(.overall, order)]
        }
        return [(.front, front), (.back, back), (.overall, order)]
    }

    static func nassau(_ game: SideGame, _ ctx: Context) -> SideGameResult {
        let pairs = nassauPairs(group: ctx.group, game: game)
        guard !pairs.isEmpty else {
            return SideGameResult(gameId: game.id, kind: .nassau, title: "Nassau", statusLine: "Nassau needs two players",
                                  detailLines: [], ledger: [], balances: [:], settlement: [], isComplete: false)
        }
        let segments = nassauSegments(order: ctx.order)
        var balances: [UUID: Double] = [:]
        var detail: [String] = []
        var ledger: [GameLedgerEntry] = []
        var allComplete = true
        let multi = pairs.count > 1

        for (pairIndex, pair) in pairs.enumerated() {
            let lowest = lowestHandicap([pair.a, pair.b], ctx: ctx)
            let prefix = multi ? "\(pair.a.name) v \(pair.b.name) · " : ""
            for (segment, holes) in segments {
                var bets: [(label: String, holes: [Int], isPress: Bool)] = [(segment.title, holes, false)]
                // Manual presses for this segment and pair.
                for press in game.nassauPresses where press.segment == segment && press.pairIndex == pairIndex {
                    if let idx = holes.firstIndex(of: press.startHole) {
                        bets.append(("Press from \(press.startHole)", Array(holes[idx...]), true))
                    }
                }
                var betIndex = 0
                var segmentLines: [String] = []
                while betIndex < bets.count {
                    let bet = bets[betIndex]
                    betIndex += 1
                    var state = MatchState(total: bet.holes.count)
                    var pressedAtTwoDown = false
                    for (offset, hole) in bet.holes.enumerated() {
                        guard let outcome = holeOutcome(pair.a, pair.b, hole: hole, useNet: game.useNet, lowest: lowest, ctx: ctx) else { break }
                        state.apply(outcome)
                        // Auto press: when a side goes 2 down in this bet, a new bet starts on the next hole.
                        if game.nassauAutoPress, abs(state.lead) >= 2, !pressedAtTwoDown, offset + 1 < bet.holes.count, !state.isClosed {
                            pressedAtTwoDown = true
                            let next = bet.holes[offset + 1]
                            bets.append(("Auto press from \(next)", Array(bet.holes[(offset + 1)...]), true))
                        } else if abs(state.lead) < 2 {
                            pressedAtTwoDown = false
                        }
                        if betIndex == 1 || bet.isPress {
                            let text: String
                            switch outcome {
                            case 1: text = "\(pair.a.name)"
                            case -1: text = "\(pair.b.name)"
                            default: text = "halved"
                            }
                            ledger.append(GameLedgerEntry(hole: hole, text: "\(prefix)\(segment.title)\(bet.isPress ? " " + bet.label.lowercased() : ""): \(text)"))
                        }
                    }
                    let thruLabel = state.played > 0 ? "\(bet.holes[state.played - 1])" : "0"
                    let status = state.status(a: pair.a.name, b: pair.b.name, thruLabel: thruLabel)
                    segmentLines.append("\(bet.label): \(status)")

                    let betDone = state.played == state.total
                    if !betDone { allComplete = false }
                    if betDone, state.lead != 0 {
                        let winners = state.lead > 0 ? pair.a : pair.b
                        let losers = state.lead > 0 ? pair.b : pair.a
                        for w in winners.players { balances[w.id, default: 0] += game.stake.amount * Double(losers.players.count) }
                        for l in losers.players { balances[l.id, default: 0] -= game.stake.amount * Double(winners.players.count) }
                    }
                }
                detail.append(prefix + segmentLines.joined(separator: " · "))
            }
        }

        let status: String
        if allComplete {
            status = "Final · " + (detail.first ?? "Nassau")
        } else {
            status = detail.first ?? "Nassau"
        }
        return SideGameResult(
            gameId: game.id,
            kind: .nassau,
            title: "Nassau (\(game.useNet ? "net" : "gross"))",
            statusLine: status,
            detailLines: detail,
            ledger: ledger,
            balances: balances,
            settlement: SettlementMath.settle(balances: balances, names: ctx.names, stake: game.stake),
            isComplete: allComplete
        )
    }

    // MARK: Scorecard helpers

    /// Net strokes for a player on a hole using their own handicap (stroke play allocation).
    static func netScore(player: GroupPlayer, hole: Int, group: GroupRound) -> Int? {
        let ctx = Context(group: group)
        return ctx.net(player, hole: hole, useNet: true)
    }

    static func strokesReceived(player: GroupPlayer, hole: Int, group: GroupRound) -> Int {
        Context(group: group).strokes(player, hole: hole)
    }
}
