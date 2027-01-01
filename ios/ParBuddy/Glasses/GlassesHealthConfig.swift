import Foundation

/// Loads the glasses health pass bar from GET /v1/config.
enum GlassesHealthConfig {
    struct Envelope: Decodable {
        var glasses_health: RemoteBar?
    }

    struct RemoteBar: Decodable {
        var max_device_drops_per_10_min: Double?
        var min_display_uptime_percent: Double?
        var max_p95_hud_latency_seconds: Double?
        var max_unintended_score_entries: Int?
    }

    static func bar(from data: Data) -> GlassesHealthBar? {
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              let remote = envelope.glasses_health else { return nil }
        var bar = GlassesHealthBar.standard
        if let value = remote.max_device_drops_per_10_min { bar.maxDeviceDropsPer10Min = value }
        if let value = remote.min_display_uptime_percent { bar.minDisplayUptimePercent = value }
        if let value = remote.max_p95_hud_latency_seconds { bar.maxP95HUDLatencySeconds = value }
        if let value = remote.max_unintended_score_entries { bar.maxUnintendedScoreEntries = value }
        return bar
    }

    @MainActor
    static func refresh() async {
        var request = URLRequest(url: CourseAPI.defaultBaseURL.appendingPathComponent("v1/config"))
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 8
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let bar = bar(from: data) else { return }
        GlassesHealthRecorder.shared.setBar(bar)
    }
}
