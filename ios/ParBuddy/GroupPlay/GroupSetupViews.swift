import SwiftUI

// MARK: - Round Setup card

struct GroupPlaySetupCard: View {
    let course: CourseDetail
    @Binding var teeId: String
    @Binding var enabled: Bool
    @Binding var players: [GroupPlayer]
    @Binding var games: [SideGame]
    @Binding var syncWithFriends: Bool
    @ObservedObject private var social = SocialStore.shared
    @State private var guestName = ""
    @State private var showJoin = false

    private var defaultTee: String { teeId }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("GROUP PLAY & GAMES", systemImage: "person.3.fill")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Toggle("", isOn: $enabled)
                    .labelsHidden()
                    .tint(PBTheme.primaryFill)
                    .accessibilityLabel("Play as a group")
            }
            if enabled {
                Text("Up to 4 players. Each player gets their own tee and handicap.")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
                ForEach($players) { $player in
                    playerRow($player)
                }
                if players.count < 4 {
                    addPlayers
                }
                gamesSection
                if social.isSignedIn {
                    Toggle(isOn: $syncWithFriends) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Let friends join on their phones")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Friends in the group get a join code and can enter their own scores.")
                                .font(.system(size: 12))
                                .foregroundStyle(PBTheme.mute)
                        }
                    }
                    .tint(PBTheme.primaryFill)
                    .foregroundStyle(PBTheme.ivory)
                } else {
                    Text("Sign in with Apple on the Friends tab to let friends join and score on their own phones. Guests still work offline.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                }
            }
            Button {
                showJoin = true
            } label: {
                Label("Join a friend's group round", systemImage: "qrcode")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PBTheme.sage)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .pbCard()
        .sheet(isPresented: $showJoin) { GroupJoinView() }
        .onAppear { ensureMe() }
        .onChange(of: teeId) { _, newTee in
            if !players.isEmpty { players[0].teeId = newTee }
        }
    }

    private func ensureMe() {
        if players.isEmpty {
            let me = social.user
            players = [GroupPlayer(
                userId: me?.id,
                name: me?.displayName ?? "Me",
                isMe: true,
                teeId: defaultTee,
                handicap: me?.handicap ?? 0,
                team: 0
            )]
        }
    }

    private func playerRow(_ player: Binding<GroupPlayer>) -> some View {
        let p = player.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(p.isMe ? "\(p.name) (you)" : p.name)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                if p.isGuest {
                    Text("GUEST")
                        .font(.system(size: 10, weight: .heavy))
                        .foregroundStyle(PBTheme.mute)
                }
                Spacer()
                if !p.isMe {
                    Button(role: .destructive) {
                        players.removeAll { $0.id == p.id }
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(PBTheme.coral)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(p.name)")
                }
            }
            HStack(spacing: 10) {
                Menu {
                    ForEach(course.tees) { tee in
                        Button(tee.name) { player.wrappedValue.teeId = tee.id }
                    }
                } label: {
                    pill("Tee: \(course.tees.first(where: { $0.id == p.teeId })?.name ?? p.teeId)")
                }
                .disabled(p.isMe)
                HStack(spacing: 6) {
                    Text("HCP")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(PBTheme.mute)
                        .fixedSize()
                        .lineLimit(1)
                    TextField("0", value: player.handicap, format: .number)
                        .keyboardType(.numbersAndPunctuation)
                        .font(.pbNumber(15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                        .frame(width: 44)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 36)
                .background(PBTheme.interactive, in: Capsule())
                Spacer()
                Picker("Team", selection: player.team) {
                    Text("Team A").tag(0)
                    Text("Team B").tag(1)
                }
                .pickerStyle(.menu)
                .tint(PBTheme.sage)
            }
        }
        .padding(12)
        .background(PBTheme.interactive.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(PBTheme.ivory)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background(PBTheme.interactive, in: Capsule())
    }

    private var addPlayers: some View {
        VStack(alignment: .leading, spacing: 8) {
            let available = social.friends.filter { f in !players.contains(where: { $0.userId == f.user.id }) }
            if !available.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(available) { friend in
                            Button {
                                addFriend(friend.user)
                            } label: {
                                Label(friend.user.displayName, systemImage: "plus")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(PBTheme.ivory)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(PBTheme.secondaryFill, in: Capsule())
                                    .overlay(Capsule().stroke(PBTheme.secondaryBorder, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack {
                TextField("Guest name", text: $guestName)
                    .textFieldStyle(.plain)
                    .foregroundStyle(PBTheme.ivory)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 40)
                    .background(PBTheme.interactive, in: Capsule())
                    .submitLabel(.done)
                    .onSubmit { addGuest() }
                Button("Add Guest") {
                    addGuest()
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(PBTheme.sage)
                .disabled(guestName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private func addGuest() {
        let name = guestName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, players.count < 4 else { return }
        players.append(GroupPlayer(name: String(name.prefix(30)), teeId: defaultTee, handicap: 0, team: players.count % 2))
        guestName = ""
    }

    private func addFriend(_ user: PublicUser) {
        guard players.count < 4 else { return }
        players.append(GroupPlayer(userId: user.id, name: user.displayName, teeId: defaultTee, handicap: user.handicap ?? 0, team: players.count % 2))
    }

    private var gamesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SIDE GAMES")
                .font(.system(size: 12, weight: .heavy))
                .foregroundStyle(PBTheme.mute)
            ForEach(SideGameKind.allCases) { kind in
                let index = games.firstIndex(where: { $0.kind == kind })
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(isOn: Binding(
                        get: { index != nil },
                        set: { on in
                            if on { games.append(SideGame.make(kind)) } else { games.removeAll { $0.kind == kind } }
                        }
                    )) {
                        Label(kind.title, systemImage: kind.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(PBTheme.ivory)
                    }
                    .tint(PBTheme.primaryFill)
                    if let index {
                        SideGameOptionsView(game: $games[index], playerCount: players.count)
                    }
                }
            }
            Text("Stakes are for display only. ParBuddy never handles payments.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PBTheme.mute)
        }
    }
}

struct SideGameOptionsView: View {
    @Binding var game: SideGame
    var playerCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Scoring")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                Picker("Scoring", selection: $game.useNet) {
                    Text("Gross").tag(false)
                    Text("Net").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            HStack {
                Text("Stake")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PBTheme.mute)
                Spacer()
                TextField("1", value: $game.stake.amount, format: .number)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.pbNumber(15, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                    .frame(width: 60)
                Picker("Unit", selection: $game.stake.unit) {
                    ForEach(GroupStakeUnit.allCases) { unit in
                        Text(unit == .points ? "pts" : "$").tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 100)
            }
            switch game.kind {
            case .skins:
                Toggle("Carry over tied skins", isOn: $game.skinsCarryovers)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                    .tint(PBTheme.primaryFill)
            case .nassau:
                Toggle("Automatic presses at 2 down", isOn: $game.nassauAutoPress)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PBTheme.ivory)
                    .tint(PBTheme.primaryFill)
                if playerCount == 4 {
                    Picker("Format", selection: $game.matchFormat) {
                        Text("Every pair").tag(MatchPlayFormat.singles)
                        Text("2 v 2 Best Ball").tag(MatchPlayFormat.bestBall)
                    }
                    .pickerStyle(.segmented)
                }
            case .matchPlay:
                Picker("Format", selection: $game.matchFormat) {
                    ForEach(MatchPlayFormat.allCases) { f in Text(f.title).tag(f) }
                }
                .pickerStyle(.segmented)
            case .stableford:
                EmptyView()
            }
        }
        .padding(.leading, 6)
    }
}
