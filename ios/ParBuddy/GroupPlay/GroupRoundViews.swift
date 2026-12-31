import SwiftUI

// MARK: - Group scoring, status, scorecard, settlement

struct GroupRoundView: View {
    let groupId: UUID
    var initialHole: Int? = nil
    @ObservedObject private var controller = GroupPlayController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var hole: Int = 1
    @State private var tab: Tab = .score

    enum Tab: String, CaseIterable, Identifiable {
        case score = "Score"
        case games = "Games"
        case card = "Card"
        case settle = "Settle"
        var id: String { rawValue }
    }

    private var group: GroupRound? { controller.group(id: groupId) }

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                if let group {
                    VStack(spacing: 12) {
                        Picker("View", selection: $tab) {
                            ForEach(Tab.allCases) { t in Text(t.rawValue).tag(t) }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                switch tab {
                                case .score: scoringGrid(group)
                                case .games: gamesStatus(group)
                                case .card: GroupScorecardGrid(group: group)
                                case .settle: settlement(group)
                                }
                            }
                            .padding(16)
                        }
                    }
                    .padding(.top, 8)
                } else {
                    Text("This group round is no longer available.")
                        .foregroundStyle(PBTheme.mute)
                }
            }
            .navigationTitle(group?.courseName ?? "Group")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    if let code = group?.joinCode {
                        ShareLink(item: "Join my ParBuddy group round with code \(code): parbuddy://group/\(code)") {
                            Label(code, systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .onAppear {
                if let group {
                    hole = initialHole ?? group.holeOrder.first ?? 1
                    if !group.holeOrder.contains(hole) { hole = group.holeOrder.first ?? 1 }
                }
                controller.startPolling()
            }
            .task {
                await controller.refresh(groupId: groupId)
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Scoring grid

    private func scoringGrid(_ group: GroupRound) -> some View {
        let info = group.hole(hole)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { step(-1, group) } label: { chevron("chevron.left") }
                Spacer()
                VStack(spacing: 2) {
                    Text("Hole \(hole)")
                        .font(.pbNumber(24, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Par \(info?.par ?? 4) · Stroke index \(info?.strokeIndex ?? hole)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                }
                Spacer()
                Button { step(1, group) } label: { chevron("chevron.right") }
            }
            if let code = group.joinCode {
                Text("Friends can join with code \(code)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PBTheme.sage)
            } else if let msg = controller.syncMessage {
                Text(msg)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
            ForEach(group.players) { player in
                playerScoreRow(player, group: group, par: info?.par ?? 4)
            }
            let results = GroupGameEngine.results(for: group)
            if !results.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("LIVE GAMES")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(PBTheme.mute)
                    ForEach(results) { result in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(result.title)
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(PBTheme.sage)
                            Text(result.statusLine)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(PBTheme.ivory)
                            ForEach(result.detailLines, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(PBTheme.mute)
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pbCard()
            }
            if !group.isHost {
                Text("You're scoring for yourself. The host can edit everyone's scores.")
                    .font(.system(size: 12))
                    .foregroundStyle(PBTheme.mute)
            }
        }
    }

    private func playerScoreRow(_ player: GroupPlayer, group: GroupRound, par: Int) -> some View {
        let strokes = player.scores[hole]
        let editable = controller.canEdit(player: player, in: group)
        let received = GroupGameEngine.strokesReceived(player: player, hole: hole, group: group)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(player.name + (player.isMe ? " (you)" : ""))
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                Spacer()
                Text("HCP \(Int(player.handicap.rounded()))" + (received != 0 ? " · \(received > 0 ? "+" : "")\(received) here" : ""))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
            }
            HStack(spacing: 10) {
                bigButton("minus", enabled: editable && (strokes ?? par) > 1) {
                    controller.setScore(groupId: group.id, playerId: player.id, hole: hole, strokes: (strokes ?? par) - 1)
                }
                Text(strokes.map(String.init) ?? "–")
                    .font(.pbNumber(34, weight: .heavy))
                    .foregroundStyle(strokes == nil ? PBTheme.mute : PBTheme.ivory)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                bigButton("plus", enabled: editable) {
                    controller.setScore(groupId: group.id, playerId: player.id, hole: hole, strokes: (strokes ?? (par - 1)) + 1)
                }
            }
            HStack(spacing: 8) {
                ForEach([par - 1, par, par + 1, par + 2], id: \.self) { value in
                    Button {
                        PBHaptics.tap()
                        controller.setScore(groupId: group.id, playerId: player.id, hole: hole, strokes: value)
                    } label: {
                        Text(value == par ? "Par \(value)" : "\(value)")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(strokes == value ? PBTheme.onPrimary : PBTheme.ivory)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(strokes == value ? PBTheme.primaryFill : PBTheme.secondaryFill, in: Capsule())
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(!editable)
                }
            }
            .opacity(editable ? 1 : 0.5)
        }
        .padding(14)
        .pbCard()
    }

    private func bigButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            PBHaptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .heavy))
                .foregroundStyle(PBTheme.ivory)
                .frame(width: 72, height: 60)
                .background(PBTheme.secondaryFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(PBTheme.secondaryBorder, lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!enabled)
        .accessibilityIdentifier("group.stepper.\(icon)")
        .accessibilityLabel(icon == "plus" ? "Increase score" : "Decrease score")
    }

    private func chevron(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(PBTheme.ivory)
            .frame(width: 44, height: 44)
            .background(PBTheme.interactive, in: Circle())
    }

    private func step(_ delta: Int, _ group: GroupRound) {
        guard let idx = group.holeOrder.firstIndex(of: hole) else { return }
        let next = min(max(idx + delta, 0), group.holeOrder.count - 1)
        hole = group.holeOrder[next]
    }

    // MARK: Games

    private func gamesStatus(_ group: GroupRound) -> some View {
        let results = GroupGameEngine.results(for: group)
        return VStack(alignment: .leading, spacing: 14) {
            if results.isEmpty {
                Text("No side games in this round.")
                    .foregroundStyle(PBTheme.mute)
            }
            ForEach(results) { result in
                VStack(alignment: .leading, spacing: 8) {
                    Text(result.title)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    Text(result.statusLine)
                        .font(.system(size: 18, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    ForEach(result.detailLines, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(PBTheme.ivory.opacity(0.85))
                    }
                    if !result.ledger.isEmpty {
                        Divider().overlay(PBTheme.hairline)
                        ForEach(result.ledger.suffix(18)) { entry in
                            Text(entry.text)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(PBTheme.mute)
                        }
                    }
                    if result.kind == .nassau, group.isHost, !group.isFinished,
                       let game = group.games.first(where: { $0.id == result.gameId }) {
                        NassauPressControls(group: group, game: game)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pbCard()
            }
        }
    }

    // MARK: Settlement

    private func settlement(_ group: GroupRound) -> some View {
        let results = GroupGameEngine.results(for: group)
        let text = GroupSettlementText.make(group: group, results: results)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(results) { result in
                VStack(alignment: .leading, spacing: 6) {
                    Text(result.title)
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    if result.settlement.isEmpty {
                        Text(result.isComplete ? "All square" : "Nothing settled yet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PBTheme.mute)
                    }
                    ForEach(result.settlement) { line in
                        Text(line.text)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pbCard()
            }
            let combined = GroupSettlementText.combinedLines(group: group, results: results)
            if !combined.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TOTAL")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(PBTheme.sage)
                    ForEach(combined, id: \.self) { line in
                        Text(line)
                            .font(.system(size: 17, weight: .heavy))
                            .foregroundStyle(PBTheme.ivory)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .pbCard()
            }
            ShareLink(item: text) {
                Label("Share settlement", systemImage: "square.and.arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PBTheme.onPrimary)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(PBTheme.primaryFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text("Stakes are for display only. ParBuddy never handles payments.")
                .font(.system(size: 11))
                .foregroundStyle(PBTheme.mute)
        }
    }
}

enum GroupSettlementText {
    static func make(group: GroupRound, results: [SideGameResult]) -> String {
        var lines = ["ParBuddy group round · \(group.courseName)"]
        for r in results {
            lines.append("")
            lines.append(r.title)
            lines.append(r.statusLine)
            if r.settlement.isEmpty { lines.append("All square") }
            lines.append(contentsOf: r.settlement.map(\.text))
        }
        let combined = combinedLines(group: group, results: results)
        if !combined.isEmpty {
            lines.append("")
            lines.append("Total")
            lines.append(contentsOf: combined)
        }
        return lines.joined(separator: "\n")
    }

    /// Combines balances across games that share the same stake unit.
    static func combinedLines(group: GroupRound, results: [SideGameResult]) -> [String] {
        var out: [String] = []
        let names = Dictionary(uniqueKeysWithValues: group.players.map { ($0.id, $0.name) })
        for unit in GroupStakeUnit.allCases {
            var totals: [UUID: Double] = [:]
            var any = false
            for r in results {
                guard let game = group.games.first(where: { $0.id == r.gameId }), game.stake.unit == unit else { continue }
                for (id, value) in r.balances {
                    totals[id, default: 0] += value
                    if abs(value) > 0.004 { any = true }
                }
            }
            guard any else { continue }
            let stake = GroupStake(amount: 1, unit: unit)
            out.append(contentsOf: SettlementMath.settle(balances: totals, names: names, stake: stake).map(\.text))
        }
        return out
    }
}

struct NassauPressControls: View {
    let group: GroupRound
    let game: SideGame
    @ObservedObject private var controller = GroupPlayController.shared

    var body: some View {
        let pairs = GroupGameEngine.nassauPairs(group: group, game: game)
        let segments = GroupGameEngine.nassauSegments(order: group.holeOrder)
        Menu {
            ForEach(Array(pairs.enumerated()), id: \.offset) { pairIndex, pair in
                ForEach(segments, id: \.0) { segment, holes in
                    if let next = nextHole(holes, group: group) {
                        Button("\(pairs.count > 1 ? pair.a.name + " v " + pair.b.name + " · " : "")\(segment.title) press from \(next)") {
                            var updated = game
                            updated.nassauPresses.append(NassauPress(segment: segment, startHole: next, pairIndex: pairIndex))
                            var games = group.games
                            if let idx = games.firstIndex(where: { $0.id == game.id }) {
                                games[idx] = updated
                                controller.updateGames(groupId: group.id, games: games)
                            }
                        }
                    }
                }
            }
            if !game.nassauPresses.isEmpty {
                Button("Clear manual presses", role: .destructive) {
                    var games = group.games
                    if let idx = games.firstIndex(where: { $0.id == game.id }) {
                        games[idx].nassauPresses = []
                        controller.updateGames(groupId: group.id, games: games)
                    }
                }
            }
        } label: {
            Label("Press", systemImage: "plus.circle")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(PBTheme.sage)
        }
    }

    /// The next hole in the segment after the last hole everyone has scored.
    private func nextHole(_ holes: [Int], group: GroupRound) -> Int? {
        let done = Set(group.completedHolesInOrder)
        guard let lastDone = holes.lastIndex(where: { done.contains($0) }) else { return holes.first }
        let next = lastDone + 1
        return next < holes.count ? holes[next] : nil
    }
}

// MARK: - Multi-player scorecard

struct GroupScorecardGrid: View {
    let group: GroupRound

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            nine(title: "Front 9", holes: group.holeOrder.filter { $0 <= 9 })
            nine(title: "Back 9", holes: group.holeOrder.filter { $0 >= 10 })
            totals
        }
    }

    @ViewBuilder
    private func nine(title: String, holes: [Int]) -> some View {
        if !holes.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title.uppercased())
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                ScrollView(.horizontal, showsIndicators: false) {
                    Grid(alignment: .center, horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow {
                            cell("Hole", header: true, width: 70)
                            ForEach(holes, id: \.self) { h in cell("\(h)", header: true) }
                            cell((holes.first ?? 1) <= 9 ? "OUT" : "IN", header: true)
                        }
                        GridRow {
                            cell("Par", header: true, width: 70)
                            ForEach(holes, id: \.self) { h in cell("\(group.hole(h)?.par ?? 0)", header: true) }
                            cell("\(holes.reduce(0) { $0 + (group.hole($1)?.par ?? 0) })", header: true)
                        }
                        GridRow {
                            cell("SI", header: true, width: 70)
                            ForEach(holes, id: \.self) { h in cell("\(group.hole(h)?.strokeIndex ?? 0)", header: true) }
                            cell("", header: true)
                        }
                        ForEach(group.players) { p in
                            GridRow {
                                cell(p.name, header: false, width: 70, leading: true)
                                ForEach(holes, id: \.self) { h in
                                    let g = p.scores[h]
                                    let n = GroupGameEngine.netScore(player: p, hole: h, group: group)
                                    VStack(spacing: 0) {
                                        Text(g.map(String.init) ?? "·")
                                            .font(.pbNumber(14, weight: .bold))
                                            .foregroundStyle(PBTheme.ivory)
                                        if let n, let g, n != g {
                                            Text("\(n)")
                                                .font(.pbNumber(10, weight: .semibold))
                                                .foregroundStyle(PBTheme.sage)
                                        }
                                    }
                                    .frame(width: 30, height: 34)
                                }
                                let gross = holes.compactMap { p.scores[$0] }.reduce(0, +)
                                cell(gross > 0 ? "\(gross)" : "·", header: false)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .pbCard()
        }
    }

    private var totals: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("TOTALS · GROSS / NET")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ForEach(group.players) { p in
                let scored = group.holeOrder.filter { p.scores[$0] != nil }
                let gross = scored.compactMap { p.scores[$0] }.reduce(0, +)
                let net = scored.compactMap { GroupGameEngine.netScore(player: p, hole: $0, group: group) }.reduce(0, +)
                HStack {
                    Text(p.name)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Spacer()
                    Text("thru \(scored.count)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                    Text("\(gross) / \(net)")
                        .font(.pbNumber(17, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(width: 80, alignment: .trailing)
                }
            }
            Text("Net uses each player's handicap strokes by stroke index. Small green numbers are net hole scores.")
                .font(.system(size: 11))
                .foregroundStyle(PBTheme.mute)
        }
        .padding(14)
        .pbCard()
    }

    private func cell(_ text: String, header: Bool, width: CGFloat = 30, leading: Bool = false) -> some View {
        Text(text)
            .font(.system(size: header ? 11 : 13, weight: header ? .heavy : .bold))
            .foregroundStyle(header ? PBTheme.mute : PBTheme.ivory)
            .lineLimit(1)
            .frame(width: width, height: 24, alignment: leading ? .leading : .center)
    }
}

// MARK: - Join

struct GroupJoinView: View {
    @ObservedObject private var controller = GroupPlayController.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var joinedId: UUID?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground()
                VStack(alignment: .leading, spacing: 16) {
                    if let joinedId {
                        GroupRoundView(groupId: joinedId)
                    } else {
                        Text("Enter the join code from your friend's group round.")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(PBTheme.ivory)
                        TextField("Join code", text: $code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .font(.pbNumber(22, weight: .heavy))
                            .foregroundStyle(PBTheme.ivory)
                            .padding(14)
                            .background(PBTheme.interactive, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        PrimaryCTA(title: busy ? "Joining…" : "Join Group", icon: "person.2.fill") {
                            busy = true
                            Task {
                                if let g = await controller.join(code: code) { joinedId = g.id }
                                busy = false
                            }
                        }
                        .disabled(busy || code.trimmingCharacters(in: .whitespaces).count < 4)
                        if let err = controller.lastError {
                            Text(err)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PBTheme.coral)
                        }
                        joinedList
                        Spacer()
                    }
                }
                .padding(18)
            }
            .navigationTitle("Group Rounds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onAppear {
                if let pending = controller.pendingJoinCode {
                    code = pending
                    controller.pendingJoinCode = nil
                }
            }
            .task { await controller.refreshJoined() }
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var joinedList: some View {
        if !controller.joinedGroups.isEmpty {
            Text("ACTIVE GROUP ROUNDS")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ForEach(controller.joinedGroups) { g in
                Button {
                    joinedId = g.id
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(g.courseName)
                                .font(.system(size: 15, weight: .bold))
                            Text(g.players.map(\.name).joined(separator: ", "))
                                .font(.system(size: 12))
                                .foregroundStyle(PBTheme.mute)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                    }
                    .foregroundStyle(PBTheme.ivory)
                    .padding(12)
                    .pbCard()
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Compact entry shown on the solo scorecard and in history.
struct GroupScorecardSection: View {
    let group: GroupRound
    @State private var show = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("GROUP")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            GroupScorecardGrid(group: group)
            ForEach(GroupGameEngine.results(for: group)) { r in
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(.system(size: 12, weight: .bold)).foregroundStyle(PBTheme.sage)
                    Text(r.statusLine).font(.system(size: 14, weight: .bold)).foregroundStyle(PBTheme.ivory)
                }
            }
            Button {
                show = true
            } label: {
                Label("Group scoring & settlement", systemImage: "person.3.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.sage)
            }
        }
        .sheet(isPresented: $show) { GroupRoundView(groupId: group.id) }
    }
}
