import Foundation

struct SmartConditionsAPI {
    var baseURL: URL

    init(baseURL: URL = CourseAPI.defaultBaseURL) {
        self.baseURL = baseURL
    }

    func fetchConditions(player: LatLon, green: LatLon) async -> WeatherConditions? {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/conditions"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.5f", player.lat)),
            URLQueryItem(name: "lon", value: String(format: "%.5f", player.lon)),
            URLQueryItem(name: "greenLat", value: String(format: "%.5f", green.lat)),
            URLQueryItem(name: "greenLon", value: String(format: "%.5f", green.lon)),
        ]
        guard let url = components?.url else { return nil }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return nil
            }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ConditionsEnvelope.self, from: data).conditions
        } catch {
            return nil
        }
    }

    func fetchHazards(near center: LatLon, radiusMeters: Int = 900) async -> [CourseHazard] {
        var components = URLComponents(
            url: baseURL.appendingPathComponent("v1/hazards"),
            resolvingAgainstBaseURL: false
        )
        components?.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.5f", center.lat)),
            URLQueryItem(name: "lon", value: String(format: "%.5f", center.lon)),
            URLQueryItem(name: "radius", value: String(radiusMeters)),
        ]
        guard let url = components?.url else { return [] }
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 10
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                return []
            }
            return try JSONDecoder().decode(HazardsEnvelope.self, from: data).hazards
        } catch {
            return []
        }
    }
}

private struct ConditionsEnvelope: Codable {
    var conditions: WeatherConditions
}

private struct HazardsEnvelope: Codable {
    var hazards: [CourseHazard]
}
