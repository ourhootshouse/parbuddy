import AVFoundation
import Foundation

enum SocialAPIError: LocalizedError {
    case unauthenticated
    case server(status: Int, code: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unauthenticated:
            return "Please sign in with Apple to use Friends."
        case .server(_, let code):
            switch code {
            case "handle_taken": return "That @handle is already taken. Try another one."
            case "invalid_handle": return "Use 3–24 letters, numbers, or underscores."
            case "user_not_found": return "Couldn't find that golfer."
            case "cannot_add_self": return "You can't add yourself as a friend."
            case "blocked": return "Unable to connect with this user."
            case "clip_too_large": return "Clip is over the 25 MB limit."
            default: return "Request failed (\(code))."
            }
        case .invalidResponse:
            return "Unexpected response from ParBuddy."
        }
    }
}

struct SocialAPI: Sendable {
    let baseURL: URL

    init(baseURL: URL? = nil) {
        if let baseURL {
            self.baseURL = baseURL
        } else if let raw = Bundle.main.object(forInfoDictionaryKey: "ParBuddyAPIBase") as? String,
                  let parsed = URL(string: raw) {
            self.baseURL = parsed
        } else {
            self.baseURL = URL(string: "https://parbuddy.ourhootshouse.workers.dev")!
        }
    }

    private func makeRequest(path: String, method: String = "GET", token: String? = nil, body: Data? = nil) -> URLRequest {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let url = baseURL.appendingPathComponent(clean)
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 25
        if let token {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    private func perform<T: Decodable>(_ request: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw SocialAPIError.invalidResponse }
        if http.statusCode == 401 { throw SocialAPIError.unauthenticated }
        guard (200..<300).contains(http.statusCode) else {
            let errCode = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error ?? "http_\(http.statusCode)"
            throw SocialAPIError.server(status: http.statusCode, code: errCode)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    func signInWithApple(
        identityToken: String,
        displayName: String?,
        handle: String? = nil,
        handicap: Double? = nil
    ) async throws -> AuthResponse {
        struct Body: Encodable {
            var identityToken: String
            var displayName: String?
            var handle: String?
            var handicap: Double?
        }
        let data = try JSONEncoder().encode(Body(identityToken: identityToken, displayName: displayName, handle: handle, handicap: handicap))
        return try await perform(makeRequest(path: "/v1/auth/apple", method: "POST", body: data), as: AuthResponse.self)
    }

    func fetchMe(token: String) async throws -> UserProfile {
        try await perform(makeRequest(path: "/v1/me", token: token), as: UserEnvelope.self).user
    }

    func updateProfile(
        token: String,
        displayName: String? = nil,
        handle: String? = nil,
        handicap: Double?? = nil,
        notifyRoundStart: Bool? = nil,
        notifyBirdieOrBetter: Bool? = nil,
        notifyRoundFinish: Bool? = nil,
        notifyClips: Bool? = nil
    ) async throws -> UserProfile {
        var payload: [String: Any] = [:]
        if let displayName { payload["displayName"] = displayName }
        if let handle { payload["handle"] = handle }
        if let handicap {
            if let value = handicap {
                payload["handicap"] = value
            } else {
                payload["handicap"] = NSNull()
            }
        }
        if let notifyRoundStart { payload["notifyRoundStart"] = notifyRoundStart }
        if let notifyBirdieOrBetter { payload["notifyBirdieOrBetter"] = notifyBirdieOrBetter }
        if let notifyRoundFinish { payload["notifyRoundFinish"] = notifyRoundFinish }
        if let notifyClips { payload["notifyClips"] = notifyClips }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try await perform(makeRequest(path: "/v1/me", method: "PATCH", token: token, body: data), as: UserEnvelope.self).user
    }

    func deleteAccount(token: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/me", method: "DELETE", token: token), as: DeletedEnvelope.self)
    }

    func registerDeviceToken(token: String, apnsToken: String, sandbox: Bool) async throws {
        struct Body: Encodable { var token: String; var sandbox: Bool }
        let data = try JSONEncoder().encode(Body(token: apnsToken, sandbox: sandbox))
        _ = try await perform(makeRequest(path: "/v1/devices", method: "POST", token: token, body: data), as: RegisteredEnvelope.self)
    }

    func unregisterDeviceToken(token: String, apnsToken: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/devices/\(apnsToken)", method: "DELETE", token: token), as: DeletedEnvelope.self)
    }

    func searchUsers(token: String, query: String) async throws -> [PublicUser] {
        var components = URLComponents(url: baseURL.appendingPathComponent("v1/users/search"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "q", value: query)]
        var req = URLRequest(url: components.url!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await perform(req, as: UsersEnvelope.self).users
    }

    func fetchFriends(token: String) async throws -> FriendsListResponse {
        try await perform(makeRequest(path: "/v1/friends", token: token), as: FriendsListResponse.self)
    }

    func sendFriendRequest(token: String, handle: String? = nil, userId: String? = nil, inviteCode: String? = nil) async throws -> FriendRequestResponse {
        struct Body: Encodable { var handle: String?; var userId: String?; var inviteCode: String? }
        let data = try JSONEncoder().encode(Body(handle: handle, userId: userId, inviteCode: inviteCode))
        return try await perform(makeRequest(path: "/v1/friends/request", method: "POST", token: token, body: data), as: FriendRequestResponse.self)
    }

    func acceptFriendRequest(token: String, friendshipId: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/friends/\(friendshipId)/accept", method: "POST", token: token), as: StatusEnvelope.self)
    }

    func declineFriendRequest(token: String, friendshipId: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/friends/\(friendshipId)/decline", method: "POST", token: token), as: DeletedEnvelope.self)
    }

    func removeFriend(token: String, friendshipId: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/friends/\(friendshipId)", method: "DELETE", token: token), as: DeletedEnvelope.self)
    }

    func setFriendMuted(token: String, friendshipId: String, muted: Bool) async throws {
        struct Body: Encodable { var muted: Bool }
        let data = try JSONEncoder().encode(Body(muted: muted))
        _ = try await perform(makeRequest(path: "/v1/friends/\(friendshipId)/mute", method: "PATCH", token: token, body: data), as: MuteEnvelope.self)
    }

    func blockUser(token: String, userId: String) async throws {
        struct Body: Encodable { var userId: String }
        let data = try JSONEncoder().encode(Body(userId: userId))
        _ = try await perform(makeRequest(path: "/v1/friends/block", method: "POST", token: token, body: data), as: BlockedEnvelope.self)
    }

    func submitReport(token: String, targetUserId: String? = nil, targetClipId: String? = nil, reason: String) async throws {
        struct Body: Encodable { var targetUserId: String?; var targetClipId: String?; var reason: String }
        let data = try JSONEncoder().encode(Body(targetUserId: targetUserId, targetClipId: targetClipId, reason: reason))
        _ = try await perform(makeRequest(path: "/v1/reports", method: "POST", token: token, body: data), as: ReportEnvelope.self)
    }

    func startLiveRound(token: String, id: String, courseName: String, teeName: String?, holeCount: Int) async throws {
        struct Body: Encodable { var id: String; var courseName: String; var teeName: String?; var holeCount: Int }
        let data = try JSONEncoder().encode(Body(id: id, courseName: courseName, teeName: teeName, holeCount: holeCount))
        _ = try await perform(makeRequest(path: "/v1/rounds", method: "POST", token: token, body: data), as: RoundStartEnvelope.self)
    }

    func postHoleScore(token: String, roundId: String, hole: Int, par: Int, strokes: Int) async throws {
        struct Body: Encodable { var hole: Int; var par: Int; var strokes: Int }
        let data = try JSONEncoder().encode(Body(hole: hole, par: par, strokes: strokes))
        _ = try await perform(makeRequest(path: "/v1/rounds/\(roundId)/hole", method: "POST", token: token, body: data), as: HoleUpdateEnvelope.self)
    }

    func finishLiveRound(token: String, roundId: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/rounds/\(roundId)/finish", method: "POST", token: token), as: RoundFinishEnvelope.self)
    }

    func fetchFeed(token: String) async throws -> FriendsFeedResponse {
        try await perform(makeRequest(path: "/v1/feed", token: token), as: FriendsFeedResponse.self)
    }

    func uploadClip(
        token: String,
        fileURL: URL,
        caption: String,
        courseName: String?,
        hole: Int?,
        club: String?,
        highlightTag: ClipHighlightTag,
        roundId: String?
    ) async throws -> UploadedClip {
        struct ClipMeta: Encodable {
            var caption: String
            var courseName: String?
            var hole: Int?
            var club: String?
            var highlightTag: String
            var roundId: String?
        }
        let meta = ClipMeta(
            caption: caption,
            courseName: courseName,
            hole: hole,
            club: club,
            highlightTag: highlightTag.rawValue,
            roundId: roundId
        )
        let metaB64 = try JSONEncoder().encode(meta).base64EncodedString()
        let contentType = fileURL.pathExtension.lowercased() == "mov" ? "video/quicktime" : "video/mp4"

        var req = URLRequest(url: baseURL.appendingPathComponent("v1/clips"))
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(metaB64, forHTTPHeaderField: "X-Clip-Meta")

        let (data, response) = try await URLSession.shared.upload(for: req, fromFile: fileURL)
        guard let http = response as? HTTPURLResponse else { throw SocialAPIError.invalidResponse }
        if http.statusCode == 401 { throw SocialAPIError.unauthenticated }
        guard (200..<300).contains(http.statusCode) else {
            let errCode = (try? JSONDecoder().decode(ErrorEnvelope.self, from: data))?.error ?? "http_\(http.statusCode)"
            throw SocialAPIError.server(status: http.statusCode, code: errCode)
        }
        return try JSONDecoder().decode(UploadClipEnvelope.self, from: data).clip
    }

    func toggleLike(token: String, clipId: String) async throws -> LikeResponse {
        try await perform(makeRequest(path: "/v1/clips/\(clipId)/like", method: "POST", token: token), as: LikeResponse.self)
    }

    func deleteClip(token: String, clipId: String) async throws {
        _ = try await perform(makeRequest(path: "/v1/clips/\(clipId)", method: "DELETE", token: token), as: DeletedEnvelope.self)
    }

    func authenticatedVideoAsset(path: String, token: String) -> AVURLAsset {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let url = baseURL.appendingPathComponent(clean)
        return AVURLAsset(url: url, options: [
            "AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer \(token)"]
        ])
    }
}

struct AuthResponse: Codable, Sendable {
    var token: String
    var user: UserProfile
}

struct FriendRequestResponse: Codable, Sendable {
    var friendshipId: String
    var status: String
    var user: PublicUser
}

struct UploadedClip: Codable, Sendable {
    var id: String
    var videoPath: String
    var caption: String
    var courseName: String?
    var hole: Int?
    var club: String?
    var highlightTag: ClipHighlightTag
    var sizeBytes: Int
    var createdAt: String
}

struct LikeResponse: Codable, Sendable {
    var clipId: String
    var liked: Bool
    var likeCount: Int
}

private struct ErrorEnvelope: Codable { var error: String }
private struct UserEnvelope: Codable { var user: UserProfile }
private struct UsersEnvelope: Codable { var users: [PublicUser] }
private struct DeletedEnvelope: Codable { var deleted: Bool }
private struct RegisteredEnvelope: Codable { var registered: Bool }
private struct StatusEnvelope: Codable { var friendshipId: String; var status: String }
private struct MuteEnvelope: Codable { var friendshipId: String; var muted: Bool }
private struct BlockedEnvelope: Codable { var blocked: Bool }
private struct ReportEnvelope: Codable { var reportId: String; var received: Bool }
private struct RoundStartEnvelope: Codable { var round: RoundStub }
private struct HoleUpdateEnvelope: Codable { var round: HoleStub }
private struct RoundFinishEnvelope: Codable { var round: FinishStub }
private struct UploadClipEnvelope: Codable { var clip: UploadedClip }
private struct RoundStub: Codable { var id: String }
private struct HoleStub: Codable { var id: String }
private struct FinishStub: Codable { var id: String }
