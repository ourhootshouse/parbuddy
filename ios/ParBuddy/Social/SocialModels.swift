import Foundation
import Security

struct UserProfile: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var handle: String
    var displayName: String
    var handicap: Double?
    var inviteCode: String
    var inviteUrl: String
    var notifyRoundStart: Bool
    var notifyBirdieOrBetter: Bool
    var notifyRoundFinish: Bool
    var notifyClips: Bool

    var initials: String {
        SocialFormatting.initials(for: displayName, fallbackHandle: handle)
    }
}

struct PublicUser: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var handle: String
    var displayName: String
    var handicap: Double?

    var initials: String {
        SocialFormatting.initials(for: displayName, fallbackHandle: handle)
    }
}

struct FriendItem: Codable, Hashable, Sendable, Identifiable {
    var friendshipId: String
    var user: PublicUser
    var muted: Bool
    var since: String

    var id: String { friendshipId }
}

struct FriendRequestItem: Codable, Hashable, Sendable, Identifiable {
    var friendshipId: String
    var user: PublicUser
    var createdAt: String

    var id: String { friendshipId }
}

struct FriendsListResponse: Codable, Sendable {
    var friends: [FriendItem]
    var incomingRequests: [FriendRequestItem]
    var outgoingRequests: [FriendRequestItem]
}

struct LiveHoleScore: Codable, Hashable, Sendable, Identifiable {
    var hole: Int
    var par: Int
    var strokes: Int

    var id: Int { hole }
}

struct LiveRoundItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var user: PublicUser
    var courseName: String
    var teeName: String?
    var holeCount: Int
    var status: String
    var thru: Int
    var totalStrokes: Int
    var totalPar: Int
    var toPar: Int
    var scores: [LiveHoleScore]
    var lastEventText: String?
    var startedAt: String
    var endedAt: String?
    var updatedAt: String

    var isLive: Bool { status == "active" }
    var toParText: String { GeoMath.formatToPar(toPar) }
}

enum ClipHighlightTag: String, Codable, CaseIterable, Identifiable, Sendable {
    case holeInOne = "hole_in_one"
    case eagle = "eagle"
    case birdie = "birdie"
    case greatShot = "great_shot"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .holeInOne: return "Hole in one!"
        case .eagle: return "Eagle"
        case .birdie: return "Birdie"
        case .greatShot: return "Great shot"
        }
    }

    var icon: String {
        switch self {
        case .holeInOne: return "trophy.fill"
        case .eagle: return "star.fill"
        case .birdie: return "flag.fill"
        case .greatShot: return "sparkles"
        }
    }
}

struct SharedClipItem: Codable, Hashable, Sendable, Identifiable {
    var id: String
    var user: PublicUser
    var isMine: Bool
    var roundId: String?
    var videoPath: String
    var caption: String
    var courseName: String?
    var hole: Int?
    var club: String?
    var highlightTag: ClipHighlightTag
    var sizeBytes: Int
    var likeCount: Int
    var likedByMe: Bool
    var createdAt: String
}

struct FriendsFeedResponse: Codable, Sendable {
    var liveRounds: [LiveRoundItem]
    var recentRounds: [LiveRoundItem]
    var clips: [SharedClipItem]
}

enum SocialFormatting {
    static func initials(for displayName: String, fallbackHandle: String) -> String {
        let words = displayName
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
        if words.count >= 2, let first = words[0].first, let second = words[1].first {
            return String([first, second]).uppercased()
        }
        if let single = words.first, !single.isEmpty {
            return String(single.prefix(2)).uppercased()
        }
        let cleaned = fallbackHandle.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        return cleaned.isEmpty ? "PB" : String(cleaned.prefix(2)).uppercased()
    }

    static func relativeTime(from iso: String, now: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
        guard let date else { return "" }
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "Just now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
}

enum SocialInviteParser {
    static let inviteHost = "parbuddy.ourhootshouse.workers.dev"

    /// Parses either https://parbuddy.ourhootshouse.workers.dev/invite/<code>
    /// or parbuddy://invite/<code>.
    static func parseInviteCode(from url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased() else { return nil }
        var candidate: String?

        if scheme == "parbuddy" {
            if url.host?.lowercased() == "invite" {
                candidate = url.pathComponents.dropFirst().first
            }
        } else if scheme == "https",
                  url.host?.lowercased() == inviteHost {
            let comps = url.pathComponents.filter { $0 != "/" }
            if comps.count >= 2 && comps[0].lowercased() == "invite" {
                candidate = comps[1]
            }
        }

        guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              raw.count >= 4, raw.count <= 20,
              raw.allSatisfy({ $0.isLetter || $0.isNumber }) else {
            return nil
        }
        return raw
    }
}

enum KeychainTokenStore {
    private static let service = "com.ourhootshouse.parbuddy.session"
    private static let account = "bearerToken"

    static func save(_ token: String) {
        guard let data = token.data(using: .utf8) else { return }
        clear()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: data,
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func clear() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}
