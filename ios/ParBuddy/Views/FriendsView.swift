import AuthenticationServices
import AVKit
import SwiftUI

struct FriendsView: View {
    @ObservedObject var social = SocialStore.shared
    @State private var section: FriendsSection = .feed
    @State private var showAddFriend = false
    @State private var showSettings = false
    @State private var reportTarget: ReportTarget?
    @State private var reportReason = ""

    enum FriendsSection: String, CaseIterable {
        case feed = "Feed"
        case friends = "Friends"
    }

    struct ReportTarget: Identifiable {
        let id = UUID()
        let userId: String?
        let clipId: String?
        let title: String
    }

    var body: some View {
        NavigationStack {
            ZStack {
                FairwayBackground().ignoresSafeArea()
                if !social.isSignedIn {
                    signedOutView
                } else {
                    signedInView
                }
            }
            .navigationTitle("Friends")
            .toolbar {
                if social.isSignedIn {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button {
                            PBHaptics.tap()
                            showAddFriend = true
                        } label: {
                            Image(systemName: "person.badge.plus")
                                .foregroundStyle(PBTheme.emerald)
                        }
                        Button {
                            PBHaptics.tap()
                            showSettings = true
                        } label: {
                            Image(systemName: "gearshape")
                                .foregroundStyle(PBTheme.ivory)
                        }
                    }
                }
            }
            .sheet(isPresented: $showAddFriend) {
                AddFriendSheet(social: social)
            }
            .sheet(isPresented: $showSettings) {
                SocialSettingsSheet(social: social)
            }
            .sheet(item: $reportTarget) { target in
                reportSheet(target: target)
                    .presentationDetents([.medium])
            }
        }
    }

    private var signedOutView: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    Image(systemName: "person.2.wave.2.fill")
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(PBTheme.emerald)
                        .frame(width: 78, height: 78)
                        .background(PBTheme.emerald.opacity(0.14), in: Circle())
                    Text("Golf with your crew")
                        .font(.system(size: 26, weight: .heavy))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Follow friends' live rounds hole-by-hole, get alerts for birdies, eagles, and aces, and watch their shared Shot Tracer clips.")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 24)

                VStack(alignment: .leading, spacing: 12) {
                    featureRow(icon: "bell.badge.fill", color: PBTheme.emerald, title: "Live round notifications", subtitle: "Know when friends tee off, make birdie or better, and post their final score.")
                    featureRow(icon: "video.fill", color: PBTheme.amber, title: "Shot Tracer highlights", subtitle: "Share your best swings and hole-in-one clips with accepted friends only.")
                    featureRow(icon: "lock.shield.fill", color: PBTheme.ivory, title: "Optional & private", subtitle: "ParBuddy GPS and scoring always work signed out. Delete your account anytime.")
                }
                .padding(18)
                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))

                if let banner = social.statusBanner {
                    Text(banner)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PBTheme.emerald)
                }
                if let err = social.errorMessage {
                    Text(err)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.coral)
                        .multilineTextAlignment(.center)
                }

                SignInWithAppleButton(.signIn) { request in
                    request.requestedScopes = [.fullName]
                } onCompletion: { result in
                    Task { await social.handleAppleSignIn(result) }
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .disabled(social.isLoading)
            }
            .padding(22)
        }
    }

    private func featureRow(icon: String, color: Color, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 34, height: 34)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(PBTheme.ivory)
                Text(subtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
            }
        }
    }

    private var signedInView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let user = social.user {
                    profileHeader(user)
                }
                if let banner = social.statusBanner {
                    HStack {
                        Text(banner)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(PBTheme.emerald)
                        Spacer()
                        Button { social.statusBanner = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(PBTheme.mute)
                        }
                    }
                    .padding(12)
                    .background(PBTheme.emerald.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if let err = social.errorMessage {
                    Text(err)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.coral)
                }

                Picker("Section", selection: $section) {
                    Text("Feed").tag(FriendsSection.feed)
                    Text(social.incomingRequestCount > 0 ? "Friends (\(social.incomingRequestCount))" : "Friends")
                        .tag(FriendsSection.friends)
                }
                .pickerStyle(.segmented)

                if section == .feed {
                    feedSection
                } else {
                    friendsListSection
                }
            }
            .padding(18)
        }
        .refreshable {
            await social.refreshAll()
        }
        .task {
            await social.refreshAll()
        }
    }

    private func profileHeader(_ user: UserProfile) -> some View {
        HStack(spacing: 12) {
            AvatarBadge(initials: user.initials, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName)
                    .font(.system(size: 17, weight: .heavy))
                    .foregroundStyle(PBTheme.ivory)
                HStack(spacing: 8) {
                    Text("@\(user.handle)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                    if let hcp = user.handicap {
                        Text(String(format: "HCP %.1f", hcp))
                            .font(.pbNumber(11, weight: .bold))
                            .foregroundStyle(PBTheme.emerald)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(PBTheme.emerald.opacity(0.15), in: Capsule())
                    }
                }
            }
            Spacer()
            if let url = URL(string: user.inviteUrl) {
                ShareLink(item: url, message: Text("Add me on ParBuddy (@\(user.handle)) to follow live rounds and shot clips!")) {
                    Label("Invite", systemImage: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PBTheme.canvas)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(PBTheme.emerald, in: Capsule())
                }
            }
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(PBTheme.hairline, lineWidth: 1))
    }

    private var feedSection: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !social.liveRounds.isEmpty {
                sectionLabel("LIVE NOW")
                ForEach(social.liveRounds) { round in
                    LiveRoundCard(round: round)
                }
            }

            if !social.clips.isEmpty {
                sectionLabel("SHARED CLIPS")
                ForEach(social.clips) { clip in
                    SharedClipCard(
                        clip: clip,
                        social: social,
                        onReport: {
                            reportReason = ""
                            reportTarget = ReportTarget(userId: clip.user.id, clipId: clip.id, title: "Report clip from @\(clip.user.handle)")
                        }
                    )
                }
            }

            if !social.recentRounds.isEmpty {
                sectionLabel("RECENT ROUNDS")
                ForEach(social.recentRounds) { round in
                    LiveRoundCard(round: round)
                }
            }

            if social.liveRounds.isEmpty && social.clips.isEmpty && social.recentRounds.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "flag.2.crossed")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(PBTheme.mute)
                    Text("No friend activity yet")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Text("Add friends by @handle or share your invite link. When they tee off or share a Shot Tracer clip, it shows up here.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                        .multilineTextAlignment(.center)
                    Button {
                        showAddFriend = true
                    } label: {
                        Text("Add a Friend")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(PBTheme.canvas)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(PBTheme.emerald, in: Capsule())
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(28)
                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private var friendsListSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if !social.incomingRequests.isEmpty {
                sectionLabel("REQUESTS")
                ForEach(social.incomingRequests) { req in
                    HStack(spacing: 12) {
                        AvatarBadge(initials: req.user.initials, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(req.user.displayName)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(PBTheme.ivory)
                            Text("@\(req.user.handle)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PBTheme.mute)
                        }
                        Spacer()
                        Button("Accept") {
                            Task { await social.acceptRequest(req) }
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PBTheme.canvas)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(PBTheme.emerald, in: Capsule())
                        Button("Decline") {
                            Task { await social.declineRequest(req) }
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PBTheme.mute)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(PBTheme.interactive, in: Capsule())
                    }
                    .padding(14)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            sectionLabel("YOUR FRIENDS (\(social.friends.count))")
            if social.friends.isEmpty {
                Text("No friends yet. Tap + to search by @handle or share your invite link.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                ForEach(social.friends) { friend in
                    HStack(spacing: 12) {
                        AvatarBadge(initials: friend.user.initials, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(friend.user.displayName)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(PBTheme.ivory)
                            Text("@\(friend.user.handle)")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(PBTheme.mute)
                        }
                        Spacer()
                        Button {
                            Task { await social.toggleMute(friend) }
                        } label: {
                            Image(systemName: friend.muted ? "bell.slash.fill" : "bell.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(friend.muted ? PBTheme.mute : PBTheme.emerald)
                                .frame(width: 36, height: 36)
                                .background(PBTheme.interactive, in: Circle())
                        }
                        Menu {
                            Button(friend.muted ? "Unmute Notifications" : "Mute Notifications") {
                                Task { await social.toggleMute(friend) }
                            }
                            Button("Report User") {
                                reportReason = ""
                                reportTarget = ReportTarget(userId: friend.user.id, clipId: nil, title: "Report @\(friend.user.handle)")
                            }
                            Button("Remove Friend", role: .destructive) {
                                Task { await social.removeFriend(friend) }
                            }
                            Button("Block User", role: .destructive) {
                                Task { await social.blockUser(friend.user) }
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .foregroundStyle(PBTheme.mute)
                                .frame(width: 32, height: 36)
                        }
                    }
                    .padding(14)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }

            if !social.outgoingRequests.isEmpty {
                sectionLabel("SENT REQUESTS")
                ForEach(social.outgoingRequests) { req in
                    HStack {
                        Text("\(req.user.displayName) (@\(req.user.handle))")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.ivory)
                        Spacer()
                        Button("Cancel") {
                            Task { await social.declineRequest(req) }
                        }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(PBTheme.mute)
                    }
                    .padding(12)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .heavy))
            .foregroundStyle(PBTheme.mute)
            .padding(.top, 4)
    }

    private func reportSheet(target: ReportTarget) -> some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Tell us what's wrong so we can review it.")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PBTheme.mute)
                TextField("Reason (e.g., inappropriate clip, spam)", text: $reportReason, axis: .vertical)
                    .lineLimit(3...5)
                    .padding(12)
                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .foregroundStyle(PBTheme.ivory)
                PrimaryCTA(title: "Submit Report", icon: "flag.fill") {
                    let trimmed = reportReason.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    Task {
                        await social.report(userId: target.userId, clipId: target.clipId, reason: trimmed)
                        reportTarget = nil
                    }
                }
                Spacer()
            }
            .padding(20)
            .background(PBTheme.canvas.ignoresSafeArea())
            .navigationTitle(target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { reportTarget = nil }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct AvatarBadge: View {
    let initials: String
    var size: CGFloat = 40

    var body: some View {
        Text(initials)
            .font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
            .foregroundStyle(PBTheme.canvas)
            .frame(width: size, height: size)
            .background(PBTheme.emerald, in: Circle())
    }
}

struct LiveRoundCard: View {
    let round: LiveRoundItem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                AvatarBadge(initials: round.user.initials, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(round.user.displayName)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                        if round.isLive {
                            HStack(spacing: 4) {
                                Circle().fill(PBTheme.emerald).frame(width: 7, height: 7)
                                Text("LIVE")
                                    .font(.system(size: 10, weight: .heavy))
                                    .foregroundStyle(PBTheme.emerald)
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(PBTheme.emerald.opacity(0.16), in: Capsule())
                        }
                    }
                    Text(round.courseName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                        .lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    ToParBadge(text: round.toParText, compact: true)
                    Text(round.isLive ? "Thru \(round.thru)" : "F · \(round.totalStrokes)")
                        .font(.pbNumber(12, weight: .semibold))
                        .foregroundStyle(PBTheme.mute)
                }
            }

            if !round.scores.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(round.scores) { s in
                            VStack(spacing: 2) {
                                Text("\(s.hole)")
                                    .font(.pbNumber(10, weight: .semibold))
                                    .foregroundStyle(PBTheme.mute)
                                ScoreMarkView(strokes: s.strokes, par: s.par)
                                    .scaleEffect(0.78)
                                    .frame(width: 28, height: 28)
                            }
                        }
                    }
                }
            }

            if let eventText = round.lastEventText {
                HStack {
                    Text(eventText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(PBTheme.ivory.opacity(0.85))
                    Spacer()
                    Text(SocialFormatting.relativeTime(from: round.updatedAt))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                }
            }
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(round.isLive ? PBTheme.emerald.opacity(0.45) : PBTheme.hairline, lineWidth: 1)
        )
    }
}

struct SharedClipCard: View {
    let clip: SharedClipItem
    @ObservedObject var social: SocialStore
    let onReport: () -> Void
    @State private var player: AVPlayer?
    @State private var isPlaying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AvatarBadge(initials: clip.user.initials, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(clip.user.displayName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(PBTheme.ivory)
                    Text(metaLine)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(PBTheme.mute)
                }
                Spacer()
                highlightBadge
            }

            ZStack {
                if let player, isPlaying {
                    VideoPlayer(player: player)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.black.opacity(0.75))
                        VStack(spacing: 8) {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 46))
                                .foregroundStyle(clip.highlightTag == .holeInOne ? PBTheme.amber : PBTheme.emerald)
                            Text("Tap to watch Shot Tracer clip")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(PBTheme.ivory)
                        }
                    }
                    .onTapGesture {
                        if let asset = social.videoAsset(for: clip) {
                            let item = AVPlayerItem(asset: asset)
                            let p = AVPlayer(playerItem: item)
                            player = p
                            isPlaying = true
                            p.play()
                        }
                    }
                }
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            if !clip.caption.isEmpty {
                Text(clip.caption)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(PBTheme.ivory)
            }

            HStack(spacing: 14) {
                Button {
                    PBHaptics.tap()
                    Task { await social.toggleLike(clip: clip) }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: clip.likedByMe ? "heart.fill" : "heart")
                            .foregroundStyle(clip.likedByMe ? PBTheme.coral : PBTheme.mute)
                        Text("\(clip.likeCount)")
                            .font(.pbNumber(13, weight: .bold))
                            .foregroundStyle(PBTheme.ivory)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PBTheme.interactive, in: Capsule())
                }

                Text(SocialFormatting.relativeTime(from: clip.createdAt))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(PBTheme.mute)

                Spacer()

                if clip.isMine {
                    Button(role: .destructive) {
                        Task { await social.deleteClip(clip) }
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PBTheme.coral)
                    }
                } else {
                    Menu {
                        Button("Report Clip", action: onReport)
                        Button("Block @\(clip.user.handle)", role: .destructive) {
                            Task { await social.blockUser(clip.user) }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .foregroundStyle(PBTheme.mute)
                            .padding(6)
                    }
                }
            }
        }
        .padding(14)
        .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(clip.highlightTag == .holeInOne ? PBTheme.amber.opacity(0.6) : PBTheme.hairline, lineWidth: 1)
        )
        .onDisappear {
            player?.pause()
        }
    }

    private var metaLine: String {
        var parts: [String] = []
        if let course = clip.courseName, !course.isEmpty { parts.append(course) }
        if let hole = clip.hole { parts.append("Hole #\(hole)") }
        if let club = clip.club, !club.isEmpty { parts.append(club) }
        return parts.isEmpty ? "@\(clip.user.handle)" : parts.joined(separator: " · ")
    }

    private var highlightBadge: some View {
        let isAce = clip.highlightTag == .holeInOne
        let accent = isAce ? PBTheme.amber : PBTheme.emerald
        return HStack(spacing: 4) {
            Image(systemName: clip.highlightTag.icon)
                .font(.system(size: 11, weight: .bold))
            Text(clip.highlightTag.label)
                .font(.system(size: 11, weight: .heavy))
        }
        .foregroundStyle(isAce ? PBTheme.canvas : accent)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(isAce ? PBTheme.amber : accent.opacity(0.16), in: Capsule())
    }
}

struct AddFriendSheet: View {
    @ObservedObject var social: SocialStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PublicUser] = []
    @State private var inviteCode = ""
    @State private var searching = false

    var body: some View {
        NavigationStack {
            ZStack {
                PBTheme.canvas.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        if let user = social.user, let url = URL(string: user.inviteUrl) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("SHARE YOUR INVITE LINK")
                                    .font(.system(size: 12, weight: .heavy))
                                    .foregroundStyle(PBTheme.mute)
                                HStack {
                                    Text(user.inviteUrl)
                                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        .foregroundStyle(PBTheme.ivory)
                                        .lineLimit(1)
                                    Spacer()
                                    ShareLink(item: url) {
                                        Text("Share")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(PBTheme.canvas)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .background(PBTheme.emerald, in: Capsule())
                                    }
                                }
                            }
                            .padding(14)
                            .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("SEARCH BY @HANDLE")
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(PBTheme.mute)
                            HStack {
                                TextField("@handle or name", text: $query)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(PBTheme.ivory)
                                    .onChange(of: query) { _, newValue in
                                        Task {
                                            guard newValue.trimmingCharacters(in: .whitespaces).count >= 2 else {
                                                results = []
                                                return
                                            }
                                            searching = true
                                            results = await social.searchUsers(query: newValue)
                                            searching = false
                                        }
                                    }
                            }
                            if searching {
                                ProgressView().tint(PBTheme.emerald)
                            }
                            ForEach(results) { u in
                                HStack(spacing: 10) {
                                    AvatarBadge(initials: u.initials, size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(u.displayName)
                                            .font(.system(size: 15, weight: .bold))
                                            .foregroundStyle(PBTheme.ivory)
                                        Text("@\(u.handle)")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(PBTheme.mute)
                                    }
                                    Spacer()
                                    Button("Add") {
                                        Task {
                                            if await social.sendFriendRequest(userId: u.id) {
                                                dismiss()
                                            }
                                        }
                                    }
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(PBTheme.canvas)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .background(PBTheme.emerald, in: Capsule())
                                }
                                .padding(12)
                                .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            Text("OR ENTER INVITE CODE")
                                .font(.system(size: 12, weight: .heavy))
                                .foregroundStyle(PBTheme.mute)
                            HStack {
                                TextField("8-character code", text: $inviteCode)
                                    .textInputAutocapitalization(.never)
                                    .autocorrectionDisabled()
                                    .padding(12)
                                    .background(PBTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .foregroundStyle(PBTheme.ivory)
                                Button("Connect") {
                                    let code = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !code.isEmpty else { return }
                                    Task {
                                        if await social.sendFriendRequest(inviteCode: code) {
                                            dismiss()
                                        }
                                    }
                                }
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(PBTheme.canvas)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(PBTheme.emerald, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Add Friend")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

struct SocialSettingsSheet: View {
    @ObservedObject var social: SocialStore
    @Environment(\.dismiss) private var dismiss

    @State private var displayName = ""
    @State private var handle = ""
    @State private var handicapText = ""
    @State private var notifyStart = true
    @State private var notifyBirdie = true
    @State private var notifyFinish = true
    @State private var notifyClips = true
    @State private var confirmDelete = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Profile") {
                    TextField("Display Name", text: $displayName)
                    TextField("Handle (no @)", text: $handle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Handicap (optional)", text: $handicapText)
                        .keyboardType(.decimalPad)
                }

                Section("Friend Push Notifications") {
                    Toggle("Round started", isOn: $notifyStart)
                    Toggle("Birdie, Eagle, or Hole-in-One", isOn: $notifyBirdie)
                    Toggle("Round finished", isOn: $notifyFinish)
                    Toggle("Hole-in-one clips", isOn: $notifyClips)
                }

                Section {
                    Button("Save Changes") {
                        Task { await save() }
                    }
                    .disabled(saving)
                    .foregroundStyle(PBTheme.emerald)
                }

                Section("Account") {
                    Button("Sign Out") {
                        social.signOut()
                        dismiss()
                    }
                    Button("Delete Account & All Cloud Data", role: .destructive) {
                        confirmDelete = true
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PBTheme.canvas)
            .navigationTitle("Account & Alerts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                guard let u = social.user else { return }
                displayName = u.displayName
                handle = u.handle
                handicapText = u.handicap.map { String(format: "%.1f", $0) } ?? ""
                notifyStart = u.notifyRoundStart
                notifyBirdie = u.notifyBirdieOrBetter
                notifyFinish = u.notifyRoundFinish
                notifyClips = u.notifyClips
            }
            .alert("Delete ParBuddy Account?", isPresented: $confirmDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Permanently", role: .destructive) {
                    Task {
                        if await social.deleteAccount() {
                            dismiss()
                        }
                    }
                }
            } message: {
                Text("This permanently deletes your profile, friends list, live rounds, and all shared clips from our servers. Local rounds on your iPhone are not affected.")
            }
        }
        .preferredColorScheme(.dark)
    }

    private func save() async {
        saving = true
        let parsedHcp: Double? = handicapText.trimmingCharacters(in: .whitespaces).isEmpty
            ? nil
            : Double(handicapText.trimmingCharacters(in: .whitespaces))
        let ok = await social.updateProfile(
            displayName: displayName,
            handle: handle,
            handicap: .some(parsedHcp),
            notifyRoundStart: notifyStart,
            notifyBirdieOrBetter: notifyBirdie,
            notifyRoundFinish: notifyFinish,
            notifyClips: notifyClips
        )
        saving = false
        if ok { dismiss() }
    }
}
