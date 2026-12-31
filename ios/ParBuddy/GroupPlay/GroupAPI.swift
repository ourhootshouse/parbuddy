import Foundation

// MARK: - Group play API (Cloudflare Worker)

private struct GroupAPIErrorEnvelope: Decodable { var error: String? }

struct GroupAPI: Sendable {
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

    struct CreateBody: Encodable {
        var id: String
        var courseName: String
        var holeOrder: [Int]
        var holes: [RemoteGroupHole]
        var players: [RemoteGroupPlayer]
        var games: [SideGame]
    }

    struct ScoreBody: Encodable {
        var playerId: String
        var hole: Int
        var strokes: Int?
    }

    struct PlayersBody: Encodable {
        var players: [RemoteGroupPlayer]
        var games: [SideGame]
    }

    struct JoinBody: Encodable {
        var code: String
    }

    private func request(path: String, method: String, token: String, body: Data? = nil) -> URLRequest {
        let clean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var req = URLRequest(url: baseURL.appendingPathComponent(clean))
        req.httpMethod = method
        req.timeoutInterval = 20
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
        return req
    }

    private func perform<T: Decodable>(_ req: URLRequest, as type: T.Type) async throws -> T {
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else { throw SocialAPIError.invalidResponse }
        if http.statusCode == 401 { throw SocialAPIError.unauthenticated }
        guard (200..<300).contains(http.statusCode) else {
            let code = (try? JSONDecoder().decode(GroupAPIErrorEnvelope.self, from: data))?.error ?? "http_\(http.statusCode)"
            throw SocialAPIError.server(status: http.statusCode, code: code)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }

    func create(token: String, group: GroupRound) async throws -> RemoteGroup {
        let body = CreateBody(
            id: group.id.uuidString.lowercased(),
            courseName: group.courseName,
            holeOrder: group.holeOrder,
            holes: group.remoteHoles(),
            players: group.remotePlayers(),
            games: group.games
        )
        let req = request(path: "/v1/groups", method: "POST", token: token, body: try encoder.encode(body))
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }

    func updateSetup(token: String, remoteId: String, group: GroupRound) async throws -> RemoteGroup {
        let body = PlayersBody(players: group.remotePlayers(), games: group.games)
        let req = request(path: "/v1/groups/\(remoteId)", method: "PATCH", token: token, body: try encoder.encode(body))
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }

    func fetch(token: String, remoteId: String) async throws -> RemoteGroup {
        let req = request(path: "/v1/groups/\(remoteId)", method: "GET", token: token)
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }

    func listMine(token: String) async throws -> [RemoteGroup] {
        let req = request(path: "/v1/groups", method: "GET", token: token)
        return try await perform(req, as: RemoteGroupList.self).groups
    }

    func join(token: String, code: String) async throws -> RemoteGroup {
        let req = request(path: "/v1/groups/join", method: "POST", token: token, body: try encoder.encode(JoinBody(code: code)))
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }

    func postScore(token: String, remoteId: String, playerId: UUID, hole: Int, strokes: Int?) async throws -> RemoteGroup {
        let body = ScoreBody(playerId: playerId.uuidString.lowercased(), hole: hole, strokes: strokes)
        let req = request(path: "/v1/groups/\(remoteId)/score", method: "POST", token: token, body: try encoder.encode(body))
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }

    func finish(token: String, remoteId: String) async throws -> RemoteGroup {
        let req = request(path: "/v1/groups/\(remoteId)/finish", method: "POST", token: token, body: Data("{}".utf8))
        return try await perform(req, as: RemoteGroupEnvelope.self).group
    }
}
