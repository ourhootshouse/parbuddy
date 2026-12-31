import AuthenticationServices
import AVFoundation
import Foundation
import UIKit
import UserNotifications

@MainActor
final class SocialStore: ObservableObject {
    static let shared = SocialStore()

    @Published var user: UserProfile?
    @Published var friends: [FriendItem] = []
    @Published var incomingRequests: [FriendRequestItem] = []
    @Published var outgoingRequests: [FriendRequestItem] = []
    @Published var liveRounds: [LiveRoundItem] = []
    @Published var recentRounds: [LiveRoundItem] = []
    @Published var clips: [SharedClipItem] = []
    @Published var pendingInviteCode: String?
    @Published var isLoading = false
    @Published var errorMessage: String?
    @Published var statusBanner: String?

    private let api: SocialAPI
    private var token: String?
    private var apnsTokenHex: String?
    private var activeSyncedRoundIds: Set<String> = []

    var isSignedIn: Bool { user != nil && token != nil }
    var incomingRequestCount: Int { incomingRequests.count }

    init(api: SocialAPI = SocialAPI()) {
        self.api = api
        self.token = KeychainTokenStore.load()
        if self.token != nil {
            Task { await restoreSession() }
        }
    }

    func restoreSession() async {
        guard let token else { return }
        do {
            let me = try await api.fetchMe(token: token)
            self.user = me
            await refreshAll()
            await registerPendingAPNsTokenIfPossible()
            await consumePendingInviteIfPossible()
        } catch SocialAPIError.unauthenticated {
            clearLocalSession()
        } catch {
            // Offline or transient failure: keep token for next foreground.
        }
    }

    func handleAppleSignIn(_ result: Result<ASAuthorization, Error>) async {
        errorMessage = nil
        switch result {
        case .failure(let error):
            if (error as NSError).code != ASAuthorizationError.canceled.rawValue {
                errorMessage = error.localizedDescription
            }
        case .success(let auth):
            guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = credential.identityToken,
                  let identityToken = String(data: tokenData, encoding: .utf8) else {
                errorMessage = "Apple sign-in didn't return an identity token."
                return
            }
            let nameFormatter = PersonNameComponentsFormatter()
            let fullName = credential.fullName.map { nameFormatter.string(from: $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            let displayName = (fullName?.isEmpty == false) ? fullName : nil

            isLoading = true
            defer { isLoading = false }
            do {
                let response = try await api.signInWithApple(identityToken: identityToken, displayName: displayName)
                self.token = response.token
                self.user = response.user
                KeychainTokenStore.save(response.token)
                requestPushPermissionAndRegister()
                await refreshAll()
                await registerPendingAPNsTokenIfPossible()
                await consumePendingInviteIfPossible()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func signOut() {
        let oldToken = token
        let oldDevice = apnsTokenHex
        clearLocalSession()
        if let oldToken, let oldDevice {
            Task {
                try? await api.unregisterDeviceToken(token: oldToken, apnsToken: oldDevice)
            }
        }
    }

    func deleteAccount() async -> Bool {
        guard let token else { return false }
        isLoading = true
        defer { isLoading = false }
        do {
            try await api.deleteAccount(token: token)
            clearLocalSession()
            statusBanner = "Your account and shared data were deleted."
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func clearLocalSession() {
        KeychainTokenStore.clear()
        token = nil
        user = nil
        friends = []
        incomingRequests = []
        outgoingRequests = []
        liveRounds = []
        recentRounds = []
        clips = []
        activeSyncedRoundIds = []
    }

    func requestPushPermissionAndRegister() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { return }
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    func didRegisterAPNsToken(_ data: Data) {
        let hex = data.map { String(format: "%02x", $0) }.joined()
        apnsTokenHex = hex
        Task { await registerPendingAPNsTokenIfPossible() }
    }

    private func registerPendingAPNsTokenIfPossible() async {
        guard let token, let apnsTokenHex else { return }
        #if DEBUG
        let sandbox = true
        #else
        let sandbox = false
        #endif
        try? await api.registerDeviceToken(token: token, apnsToken: apnsTokenHex, sandbox: sandbox)
    }

    func refreshAll() async {
        guard let token else { return }
        isLoading = true
        defer { isLoading = false }
        async let friendsTask = api.fetchFriends(token: token)
        async let feedTask = api.fetchFeed(token: token)
        do {
            let (f, feed) = try await (friendsTask, feedTask)
            friends = f.friends
            incomingRequests = f.incomingRequests
            outgoingRequests = f.outgoingRequests
            liveRounds = feed.liveRounds
            recentRounds = feed.recentRounds
            clips = feed.clips
            errorMessage = nil
        } catch SocialAPIError.unauthenticated {
            clearLocalSession()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func updateProfile(
        displayName: String? = nil,
        handle: String? = nil,
        handicap: Double?? = nil,
        notifyRoundStart: Bool? = nil,
        notifyBirdieOrBetter: Bool? = nil,
        notifyRoundFinish: Bool? = nil,
        notifyClips: Bool? = nil
    ) async -> Bool {
        guard let token else { return false }
        do {
            user = try await api.updateProfile(
                token: token,
                displayName: displayName,
                handle: handle,
                handicap: handicap,
                notifyRoundStart: notifyRoundStart,
                notifyBirdieOrBetter: notifyBirdieOrBetter,
                notifyRoundFinish: notifyRoundFinish,
                notifyClips: notifyClips
            )
            errorMessage = nil
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func searchUsers(query: String) async -> [PublicUser] {
        guard let token else { return [] }
        return (try? await api.searchUsers(token: token, query: query)) ?? []
    }

    func sendFriendRequest(handle: String? = nil, userId: String? = nil, inviteCode: String? = nil) async -> Bool {
        guard let token else { return false }
        do {
            let res = try await api.sendFriendRequest(token: token, handle: handle, userId: userId, inviteCode: inviteCode)
            statusBanner = res.status == "accepted"
                ? "Added @\(res.user.handle) as a friend!"
                : "Friend request sent to @\(res.user.handle)."
            await refreshAll()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func acceptRequest(_ item: FriendRequestItem) async {
        guard let token else { return }
        do {
            try await api.acceptFriendRequest(token: token, friendshipId: item.friendshipId)
            statusBanner = "You and @\(item.user.handle) are now friends."
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func declineRequest(_ item: FriendRequestItem) async {
        guard let token else { return }
        do {
            try await api.declineFriendRequest(token: token, friendshipId: item.friendshipId)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func removeFriend(_ item: FriendItem) async {
        guard let token else { return }
        do {
            try await api.removeFriend(token: token, friendshipId: item.friendshipId)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func toggleMute(_ item: FriendItem) async {
        guard let token else { return }
        do {
            try await api.setFriendMuted(token: token, friendshipId: item.friendshipId, muted: !item.muted)
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func blockUser(_ user: PublicUser) async {
        guard let token else { return }
        do {
            try await api.blockUser(token: token, userId: user.id)
            statusBanner = "Blocked @\(user.handle)."
            await refreshAll()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func report(userId: String? = nil, clipId: String? = nil, reason: String) async {
        guard let token else { return }
        do {
            try await api.submitReport(token: token, targetUserId: userId, targetClipId: clipId, reason: reason)
            statusBanner = "Thanks — your report was submitted."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    @discardableResult
    func handleInviteURL(_ url: URL) -> Bool {
        guard let code = SocialInviteParser.parseInviteCode(from: url) else { return false }
        pendingInviteCode = code
        if isSignedIn {
            Task { await consumePendingInviteIfPossible() }
        } else {
            statusBanner = "Sign in with Apple to accept your friend invite."
        }
        return true
    }

    private func consumePendingInviteIfPossible() async {
        guard isSignedIn, let code = pendingInviteCode else { return }
        pendingInviteCode = nil
        _ = await sendFriendRequest(inviteCode: code)
    }

    // MARK: - Live Round Sync

    func syncRoundStarted(_ round: GolfRound) {
        guard let token, round.resolvedSettings.shareLiveWithFriends else { return }
        let roundId = round.id.uuidString.lowercased()
        let courseName = round.course.name
        let teeName = round.course.tees.first(where: { $0.id == round.teeId })?.name
        let holeCount = round.playedHoles.count
        activeSyncedRoundIds.insert(roundId)
        Task {
            try? await api.startLiveRound(
                token: token,
                id: roundId,
                courseName: courseName,
                teeName: teeName,
                holeCount: holeCount
            )
        }
    }

    func syncHoleScore(round: GolfRound, hole: Int, par: Int, strokes: Int) {
        guard let token, round.resolvedSettings.shareLiveWithFriends else { return }
        let roundId = round.id.uuidString.lowercased()
        let needsStart = !activeSyncedRoundIds.contains(roundId)
        if needsStart { activeSyncedRoundIds.insert(roundId) }
        let courseName = round.course.name
        let teeName = round.course.tees.first(where: { $0.id == round.teeId })?.name
        let holeCount = round.playedHoles.count
        Task {
            if needsStart {
                try? await api.startLiveRound(
                    token: token,
                    id: roundId,
                    courseName: courseName,
                    teeName: teeName,
                    holeCount: holeCount
                )
            }
            try? await api.postHoleScore(token: token, roundId: roundId, hole: hole, par: par, strokes: strokes)
        }
    }

    func syncRoundFinished(_ round: GolfRound) {
        guard let token, round.resolvedSettings.shareLiveWithFriends else { return }
        let roundId = round.id.uuidString.lowercased()
        activeSyncedRoundIds.remove(roundId)
        Task {
            try? await api.finishLiveRound(token: token, roundId: roundId)
            await refreshAll()
        }
    }

    // MARK: - Clips

    func uploadClip(
        fileURL: URL,
        caption: String,
        courseName: String?,
        hole: Int?,
        club: String?,
        highlightTag: ClipHighlightTag,
        roundId: UUID?
    ) async -> Bool {
        guard let token else {
            errorMessage = SocialAPIError.unauthenticated.localizedDescription
            return false
        }
        do {
            _ = try await api.uploadClip(
                token: token,
                fileURL: fileURL,
                caption: caption,
                courseName: courseName,
                hole: hole,
                club: club,
                highlightTag: highlightTag,
                roundId: roundId?.uuidString.lowercased()
            )
            statusBanner = highlightTag == .holeInOne
                ? "Hole-in-one clip shared! Friends notified."
                : "Clip shared with friends!"
            await refreshAll()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func toggleLike(clip: SharedClipItem) async {
        guard let token else { return }
        do {
            let res = try await api.toggleLike(token: token, clipId: clip.id)
            if let idx = clips.firstIndex(where: { $0.id == clip.id }) {
                clips[idx].likedByMe = res.liked
                clips[idx].likeCount = res.likeCount
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteClip(_ clip: SharedClipItem) async {
        guard let token else { return }
        do {
            try await api.deleteClip(token: token, clipId: clip.id)
            clips.removeAll { $0.id == clip.id }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func videoAsset(for clip: SharedClipItem) -> AVURLAsset? {
        guard let token else { return nil }
        return api.authenticatedVideoAsset(path: clip.videoPath, token: token)
    }
}
