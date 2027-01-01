import Combine
import Foundation

/// Pass/fail bar for a glasses round. Defaults match the agreed bar and can be
/// changed from the Worker's GET /v1/config (glasses_health).
struct GlassesHealthBar: Codable, Equatable {
    /// Maximum device-ended sessions per 10 minutes. 0 means no drops allowed.
    var maxDeviceDropsPer10Min: Double = 0
    /// Minimum share of the round the yardage display was up, in percent.
    var minDisplayUptimePercent: Double = 99
    /// Maximum p95 HUD update latency, in seconds.
    var maxP95HUDLatencySeconds: Double = 2
    /// Maximum score entries opened by a stray or guarded input.
    var maxUnintendedScoreEntries: Int = 0

    static let standard = GlassesHealthBar()
}

struct GlassesHealthReport: Codable, Equatable {
    var roundId: String
    var glassesMode: String
    var chaos: Bool
    var startedAt: Date
    var endedAt: Date?
    var durationSeconds: Double
    var sessionUptimePercent: Double
    var displayUptimePercent: Double
    var deviceEndedSessions: Int
    var reconnects: Int
    var dropsPer10Min: Double
    var reconnectSeconds: [Double]
    var averageReconnectSeconds: Double?
    var hudLatencyP50: Double?
    var hudLatencyP95: Double?
    var hudSamples: Int
    var displayBlankSeconds: Double
    var longestBlankSeconds: Double
    var inputsBySourceType: [String: Int]
    var strayOrIgnoredInputs: Int
    var scoreEntriesOpened: Int
    var scoreEntriesByInput: [String: Int]
    var unintendedScoreEntries: Int
    var displayOnlySwitches: Int
    var backgroundCount: Int
    var passed: Bool
    var failures: [String]
    var bar: GlassesHealthBar

    var plainEnglish: String {
        var lines: [String] = []
        lines.append("Glasses health: \(passed ? "Pass" : "Fail")")
        lines.append(String(format: "Round length %.0f s. Session up %.1f%%. Display up %.1f%%.", durationSeconds, sessionUptimePercent, displayUptimePercent))
        lines.append(String(format: "Device-ended sessions: %d (%.2f per 10 min). Reconnects: %d.", deviceEndedSessions, dropsPer10Min, reconnects))
        if let averageReconnectSeconds {
            lines.append(String(format: "Average time to reconnect: %.1f s.", averageReconnectSeconds))
        }
        if let hudLatencyP50, let hudLatencyP95 {
            lines.append(String(format: "HUD update latency p50 %.2f s, p95 %.2f s (%d updates).", hudLatencyP50, hudLatencyP95, hudSamples))
        } else {
            lines.append("No HUD update latency samples.")
        }
        lines.append(String(format: "Display blank %.1f s, longest blank %.1f s.", displayBlankSeconds, longestBlankSeconds))
        lines.append("Stray or ignored inputs: \(strayOrIgnoredInputs). Score entries opened: \(scoreEntriesOpened), unintended: \(unintendedScoreEntries).")
        lines.append("Display-only fallback switches: \(displayOnlySwitches). Times backgrounded: \(backgroundCount).")
        if !inputsBySourceType.isEmpty {
            let parts = inputsBySourceType.keys.sorted().map { "\($0) \(inputsBySourceType[$0] ?? 0)" }
            lines.append("Inputs: " + parts.joined(separator: ", ") + ".")
        }
        if !failures.isEmpty {
            lines.append("Why it failed: " + failures.joined(separator: "; "))
        }
        return lines.joined(separator: "\n")
    }
}

enum GlassesHealthMath {
    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        if sorted.count == 1 { return sorted[0] }
        let rank = p * Double(sorted.count - 1)
        let low = Int(rank.rounded(.down))
        let high = min(low + 1, sorted.count - 1)
        let frac = rank - Double(low)
        return sorted[low] + (sorted[high] - sorted[low]) * frac
    }
}

/// Records glasses reliability during one round.
@MainActor
final class GlassesHealthRecorder: ObservableObject {
    static let shared = GlassesHealthRecorder()

    @Published private(set) var latest: GlassesHealthReport?
    @Published private(set) var bar: GlassesHealthBar = .standard

    private var active = false
    private var roundId = ""
    private var mode = "live"
    private var chaos = false
    private var startedAt = Date()
    private var sessionUp = false
    private var displayUp = false
    private var sessionUpSeconds = 0.0
    private var displayUpSeconds = 0.0
    private var lastTick = Date()
    private var blankStarted: Date?
    private var longestBlank = 0.0
    private var blankSeconds = 0.0
    private var drops = 0
    private var reconnects = 0
    private var dropAt: Date?
    private var reconnectSeconds: [Double] = []
    private var pendingHUDAt: Date?
    private var latencies: [Double] = []
    private var inputs: [String: Int] = [:]
    private var stray = 0
    private var scoreOpened = 0
    private var scoreByInput: [String: Int] = [:]
    private var unintended = 0
    private var fallbackSwitches = 0
    private var backgrounds = 0
    private var lastInputLabel = "unknown"
    private var lastInputIgnored = false
    private var adoptedChaos = false

    var isActive: Bool { active }
    var syncLiveState: (() -> (session: Bool, display: Bool))?

    func setBar(_ bar: GlassesHealthBar) {
        self.bar = bar
    }

    func adopt(_ report: GlassesHealthReport) {
        latest = report
        adoptedChaos = true
        persist(report)
    }

    func startRound(id: String, mode: String, chaos: Bool, now: Date = Date()) {
        active = true
        roundId = id
        self.mode = mode
        self.chaos = chaos
        startedAt = now
        lastTick = now
        sessionUp = false
        displayUp = false
        sessionUpSeconds = 0
        displayUpSeconds = 0
        blankStarted = now
        longestBlank = 0
        blankSeconds = 0
        drops = 0
        reconnects = 0
        dropAt = nil
        reconnectSeconds = []
        pendingHUDAt = nil
        latencies = []
        inputs = [:]
        stray = 0
        scoreOpened = 0
        scoreByInput = [:]
        unintended = 0
        fallbackSwitches = 0
        backgrounds = 0
        adoptedChaos = false
        lastInputLabel = "unknown"
        lastInputIgnored = false
        if mode == "live", let state = syncLiveState?() {
            sessionUp = state.session
            if state.session && state.display {
                displayUp = true
                blankStarted = nil
            }
        }
        latest = snapshot(now: now, ended: false)
    }

    func tick(now: Date = Date()) {
        guard active else { return }
        let dt = max(0, now.timeIntervalSince(lastTick))
        if sessionUp { sessionUpSeconds += dt }
        if displayUp { displayUpSeconds += dt } else { blankSeconds += dt }
        lastTick = now
        if !displayUp, let blankStarted {
            longestBlank = max(longestBlank, now.timeIntervalSince(blankStarted))
        }
    }

    func sessionStarted(now: Date = Date()) {
        tick(now: now)
        if let dropAt {
            reconnects += 1
            reconnectSeconds.append(now.timeIntervalSince(dropAt))
            self.dropAt = nil
        }
        sessionUp = true
    }

    func sessionEndedByDevice(now: Date = Date()) {
        tick(now: now)
        drops += 1
        dropAt = now
        sessionUp = false
        setDisplayUp(false, now: now)
    }

    func displayVisible(_ visible: Bool, now: Date = Date()) {
        tick(now: now)
        setDisplayUp(visible && sessionUp, now: now)
    }

    private func setDisplayUp(_ up: Bool, now: Date) {
        if displayUp && !up {
            blankStarted = now
        } else if !displayUp && up {
            if let blankStarted {
                longestBlank = max(longestBlank, now.timeIntervalSince(blankStarted))
            }
            blankStarted = nil
        }
        displayUp = up
    }

    func hudRequested(now: Date = Date()) {
        guard active else { return }
        if pendingHUDAt == nil { pendingHUDAt = now }
    }

    func hudUnchanged() {
        pendingHUDAt = nil
    }

    func hudAcknowledged(now: Date = Date()) {
        tick(now: now)
        guard active else { return }
        if let pendingHUDAt {
            latencies.append(max(0, now.timeIntervalSince(pendingHUDAt)))
            self.pendingHUDAt = nil
        }
        setDisplayUp(sessionUp, now: now)
    }

    func input(source: String, type: String, ignored: Bool, now: Date = Date()) {
        guard active else { return }
        let key = "\(source)/\(type)"
        inputs[key, default: 0] += 1
        if ignored { stray += 1 }
        lastInputLabel = key
        lastInputIgnored = ignored
    }

    /// A glasses-driven score entry opened. Unintended when the input that caused it was guarded,
    /// or when it came from a Neural Band select.
    func scoreEntryOpened(by input: String? = nil, unintended: Bool = false) {
        guard active else { return }
        scoreOpened += 1
        let label = input ?? lastInputLabel
        scoreByInput[label, default: 0] += 1
        if unintended || lastInputIgnored || label.hasPrefix("neuralBand/select") {
            self.unintended += 1
        }
    }

    func displayOnlySwitch() {
        guard active else { return }
        fallbackSwitches += 1
    }

    func backgrounded() {
        guard active else { return }
        backgrounds += 1
    }

    @discardableResult
    func finishRound(now: Date = Date()) -> GlassesHealthReport? {
        guard active else { return latest }
        if adoptedChaos, let latest {
            active = false
            return latest
        }
        tick(now: now)
        active = false
        let report = snapshot(now: now, ended: true)
        latest = report
        persist(report)
        return report
    }

    func currentReport(now: Date = Date()) -> GlassesHealthReport? {
        if active && adoptedChaos { return latest }
        if active {
            tick(now: now)
            return snapshot(now: now, ended: false)
        }
        return latest
    }

    private func snapshot(now: Date, ended: Bool) -> GlassesHealthReport {
        let duration = max(0.001, now.timeIntervalSince(startedAt))
        let sessionPct = min(100, sessionUpSeconds / duration * 100)
        let displayPct = min(100, displayUpSeconds / duration * 100)
        let dropsPer10 = Double(drops) / duration * 600
        let p50 = GlassesHealthMath.percentile(latencies, 0.50)
        let p95 = GlassesHealthMath.percentile(latencies, 0.95)
        var failures: [String] = []
        if dropsPer10 > bar.maxDeviceDropsPer10Min + 0.0001 {
            failures.append(String(format: "%.2f device drops per 10 min (limit %.2f)", dropsPer10, bar.maxDeviceDropsPer10Min))
        }
        if displayPct + 0.0001 < bar.minDisplayUptimePercent {
            failures.append(String(format: "display uptime %.1f%% (minimum %.1f%%)", displayPct, bar.minDisplayUptimePercent))
        }
        if let p95, p95 >= bar.maxP95HUDLatencySeconds {
            failures.append(String(format: "p95 HUD latency %.2f s (limit %.2f s)", p95, bar.maxP95HUDLatencySeconds))
        }
        if let pendingHUDAt, now.timeIntervalSince(pendingHUDAt) >= bar.maxP95HUDLatencySeconds {
            failures.append(String(format: "HUD update unacknowledged for %.2f s (limit %.2f s)", now.timeIntervalSince(pendingHUDAt), bar.maxP95HUDLatencySeconds))
        }
        if unintended > bar.maxUnintendedScoreEntries {
            failures.append("\(unintended) unintended score entries (limit \(bar.maxUnintendedScoreEntries))")
        }
        let avg = reconnectSeconds.isEmpty ? nil : reconnectSeconds.reduce(0, +) / Double(reconnectSeconds.count)
        return GlassesHealthReport(
            roundId: roundId,
            glassesMode: mode,
            chaos: chaos,
            startedAt: startedAt,
            endedAt: ended ? now : nil,
            durationSeconds: duration,
            sessionUptimePercent: sessionPct,
            displayUptimePercent: displayPct,
            deviceEndedSessions: drops,
            reconnects: reconnects,
            dropsPer10Min: dropsPer10,
            reconnectSeconds: reconnectSeconds,
            averageReconnectSeconds: avg,
            hudLatencyP50: p50,
            hudLatencyP95: p95,
            hudSamples: latencies.count,
            displayBlankSeconds: blankSeconds,
            longestBlankSeconds: longestBlank,
            inputsBySourceType: inputs,
            strayOrIgnoredInputs: stray,
            scoreEntriesOpened: scoreOpened,
            scoreEntriesByInput: scoreByInput,
            unintendedScoreEntries: unintended,
            displayOnlySwitches: fallbackSwitches,
            backgroundCount: backgrounds,
            passed: failures.isEmpty,
            failures: failures,
            bar: bar
        )
    }

    private func persist(_ report: GlassesHealthReport) {
        var history = Self.loadHistory()
        history.insert(report, at: 0)
        if history.count > 20 { history = Array(history.prefix(20)) }
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: "parbuddy.glassesHealthHistory")
        }
    }

    static func loadHistory() -> [GlassesHealthReport] {
        guard let data = UserDefaults.standard.data(forKey: "parbuddy.glassesHealthHistory"),
              let items = try? JSONDecoder().decode([GlassesHealthReport].self, from: data) else { return [] }
        return items
    }
}
