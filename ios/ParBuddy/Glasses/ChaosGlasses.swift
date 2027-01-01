import Foundation

/// Deterministic generator so chaos runs are repeatable from a seed.
struct ChaosRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound + 1)
        return range.lowerBound + Int(next() % span)
    }
    mutating func chance(_ percent: Int) -> Bool { int(1...100) <= percent }
}

enum ChaosEventKind: String, Equatable {
    case deviceEndedSession
    case rapidRepeatedEnds
    case neuralBandTap
    case inputsPermissionDenied
    case inputsCommunicationError
    case displayStoppedAfterSleepClear
    case slowDisplayAck
    case droppedDisplayAck
    case background
    case foreground
    case yardageChange
}

struct ChaosEvent: Equatable {
    var at: Double
    var kind: ChaosEventKind
}

enum ChaosScenario {
    /// Builds a 10-minute timeline that includes every failure seen in Corey's logs.
    static func timeline(seed: UInt64, duration: Double = 600) -> [ChaosEvent] {
        var rng = ChaosRandom(seed: seed)
        var events: [ChaosEvent] = []
        var t = 8.0
        while t < duration - 5 {
            events.append(ChaosEvent(at: t, kind: .deviceEndedSession))
            if rng.chance(35) {
                // Rapid repeated ends, like the restart storm.
                let burst = rng.int(2...4)
                for i in 1...burst {
                    events.append(ChaosEvent(at: t + Double(i) * 0.6, kind: .rapidRepeatedEnds))
                }
            }
            t += Double(rng.int(10...30))
        }
        // Neural Band taps: select plus a zero-distance drag.
        t = 12
        while t < duration {
            events.append(ChaosEvent(at: t, kind: .neuralBandTap))
            t += Double(rng.int(7...18))
        }
        events.append(ChaosEvent(at: 20, kind: .inputsPermissionDenied))
        events.append(ChaosEvent(at: 45, kind: .inputsCommunicationError))
        t = 16
        while t < duration {
            events.append(ChaosEvent(at: t, kind: .displayStoppedAfterSleepClear))
            t += Double(rng.int(20...40))
        }
        t = 9
        while t < duration {
            events.append(ChaosEvent(at: t, kind: rng.chance(50) ? .slowDisplayAck : .droppedDisplayAck))
            t += Double(rng.int(15...35))
        }
        events.append(ChaosEvent(at: 70, kind: .background))
        events.append(ChaosEvent(at: 78, kind: .foreground))
        events.append(ChaosEvent(at: 240, kind: .background))
        events.append(ChaosEvent(at: 252, kind: .foreground))
        t = 4
        while t < duration {
            events.append(ChaosEvent(at: t, kind: .yardageChange))
            t += 3
        }
        return events.sorted { $0.at == $1.at ? $0.kind.rawValue < $1.kind.rawValue : $0.at < $1.at }
    }
}

struct ChaosRunResult: Equatable {
    var longestBlankWhileSessionUp: Double
    var restartStorms: Int
    var minimumRestartGap: Double
    var fallbackActivated: Bool
    var phantomScoreEntries: Int
    var health: GlassesHealthReport
    var eventsApplied: Int
}

/// Simulated glasses plus the same reconnect, input-guard, and fallback rules the live bridge uses.
@MainActor
final class ChaosGlassesEngine {
    let seed: UInt64
    private(set) var now: Double = 0
    private var sessionUp = false
    private var displayUp = false
    private var inputsActive = false
    private var inputsDenied = false
    private var controlsEnabled = true
    private var scorePromptOpen = false
    private var reconnect = GlassesSessionReconnectPolicy()
    private var fallback = GlassesDisplayOnlyFallback()
    private var nextRetryAt: Double?
    private var startInFlight = false
    private var lastStartAt: Double?
    private var restartGaps: [Double] = []
    private var storms = 0
    private var blankWhileUp = 0.0
    private var blankUpStarted: Double?
    private var longestBlankWhileUp = 0.0
    private var phantom = 0
    private var inputsActiveSince: Date?
    private var lastAction: GlassesInputAction?
    private var lastActionAt: Date?
    private var pendingAckAt: Double?
    private var dropAck = false
    private let health = GlassesHealthRecorder()
    private let epoch = Date(timeIntervalSince1970: 1_800_000_000)

    init(seed: UInt64) {
        self.seed = seed
    }

    private func date(_ t: Double) -> Date { epoch.addingTimeInterval(t) }

    private var events: [ChaosEvent] = []
    private var eventIndex = 0
    private var runDuration = 600.0

    var yardageVisible: Bool { displayUp && sessionUp && !scorePromptOpen }
    var scorePromptVisible: Bool { scorePromptOpen }
    var longestBlankWhileSessionUp: Double {
        var value = longestBlankWhileUp
        if let start = blankUpStarted { value = max(value, now - start) }
        return value
    }

    func begin(duration: Double = 600) {
        runDuration = duration
        events = ChaosScenario.timeline(seed: seed, duration: duration)
        eventIndex = 0
        health.startRound(id: "chaos-\(seed)", mode: "simulated", chaos: true, now: date(0))
        startSession(automatic: false)
    }

    func advancePublic(to target: Double) {
        let end = min(target, runDuration)
        while now < end - 0.0001 {
            let next = min(end, now + 0.25)
            advance(to: next)
            while eventIndex < events.count && events[eventIndex].at <= now + 0.0001 {
                apply(events[eventIndex])
                eventIndex += 1
            }
        }
    }

    func finish() -> ChaosRunResult {
        advancePublic(to: runDuration)
        closeBlank(at: runDuration)
        let report = health.finishRound(now: date(runDuration))!
        let minGap = restartGaps.min() ?? .infinity
        return ChaosRunResult(
            longestBlankWhileSessionUp: longestBlankWhileUp,
            restartStorms: storms,
            minimumRestartGap: minGap,
            fallbackActivated: !controlsEnabled,
            phantomScoreEntries: phantom,
            health: report,
            eventsApplied: events.count
        )
    }

    func run(duration: Double = 600) -> ChaosRunResult {
        begin(duration: duration)
        return finish()
    }

    private func unusedRun(duration: Double = 600) -> ChaosRunResult {
        health.startRound(id: "chaos-\(seed)", mode: "simulated", chaos: true, now: date(0))
        startSession(automatic: false)
        let events = ChaosScenario.timeline(seed: seed, duration: duration)
        var index = 0
        let step = 0.25
        while now < duration {
            let target = min(duration, now + step)
            advance(to: target)
            while index < events.count && events[index].at <= now + 0.0001 {
                apply(events[index])
                index += 1
            }
        }
        closeBlank(at: duration)
        let report = health.finishRound(now: date(duration))!
        let minGap = restartGaps.min() ?? .infinity
        return ChaosRunResult(
            longestBlankWhileSessionUp: longestBlankWhileUp,
            restartStorms: storms,
            minimumRestartGap: minGap,
            fallbackActivated: !controlsEnabled,
            phantomScoreEntries: phantom,
            health: report,
            eventsApplied: events.count
        )
    }

    private func advance(to target: Double) {
        // Complete scheduled reconnects and acknowledgements in time order.
        while true {
            var next: Double?
            if let retry = nextRetryAt, retry <= target { next = retry }
            if let ack = pendingAckAt, ack <= target, next == nil || ack < next! { next = ack }
            guard let at = next else { break }
            stepClock(to: at)
            if let ack = pendingAckAt, abs(ack - at) < 0.0001 {
                pendingAckAt = nil
                if dropAck {
                    dropAck = false
                    // Dropped ack: display stops showing the update.
                    setDisplay(false)
                    recoverDisplay()
                } else if sessionUp {
                    health.hudAcknowledged(now: date(now))
                    setDisplay(true)
                }
            } else if let retry = nextRetryAt, abs(retry - at) < 0.0001 {
                nextRetryAt = nil
                startSession(automatic: true)
            }
        }
        stepClock(to: target)
    }

    private func stepClock(to target: Double) {
        if sessionUp && !displayUp {
            if blankUpStarted == nil { blankUpStarted = now }
        }
        now = target
        health.tick(now: date(now))
    }

    private func closeBlank(at t: Double) {
        if let start = blankUpStarted {
            longestBlankWhileUp = max(longestBlankWhileUp, t - start)
            blankUpStarted = nil
        }
    }

    private func setDisplay(_ up: Bool) {
        if sessionUp && !up {
            if blankUpStarted == nil { blankUpStarted = now }
        } else if up || !sessionUp {
            closeBlank(at: now)
        }
        displayUp = up
        health.displayVisible(up, now: date(now))
    }

    private func startSession(automatic: Bool) {
        if startInFlight || sessionUp { return }
        if automatic && !reconnect.allowsAutomaticStart(now: date(now)) {
            scheduleReconnect()
            return
        }
        startInFlight = true
        if let lastStartAt {
            let gap = now - lastStartAt
            restartGaps.append(gap)
            if gap < 1.5 { storms += 1 }
        }
        lastStartAt = now
        startInFlight = false
        sessionUp = true
        reconnect.sessionStarted(now: date(now))
        health.sessionStarted(now: date(now))
        inputsDenied = false
        inputsActive = controlsEnabled
        inputsActiveSince = inputsActive ? date(now) : nil
        setDisplay(true)
        requestHUD()
    }

    private func scheduleReconnect() {
        guard nextRetryAt == nil else { return }
        let delay = reconnect.automaticRetryDelay(now: date(now))
        nextRetryAt = now + max(delay, 0)
    }

    private func endSession() {
        guard sessionUp else { return }
        sessionUp = false
        inputsActive = false
        pendingAckAt = nil
        setDisplay(false)
        health.sessionEndedByDevice(now: date(now))
        reconnect.sessionEndedByDevice(now: date(now))
        if controlsEnabled, fallback.recordDrop(now: date(now)) {
            controlsEnabled = false
            inputsActive = false
            health.displayOnlySwitch()
        }
        scheduleReconnect()
    }

    private func requestHUD() {
        guard sessionUp else {
            // HUD updates must not bypass backoff.
            if reconnect.allowsAutomaticStart(now: date(now)) {
                startSession(automatic: true)
            } else {
                scheduleReconnect()
            }
            return
        }
        health.hudRequested(now: date(now))
        if pendingAckAt == nil {
            pendingAckAt = now + 0.35
            dropAck = false
        }
    }

    private func recoverDisplay() {
        guard sessionUp else { return }
        // Recovery restarts the display and re-pushes the yardage.
        pendingAckAt = now + 0.7
        dropAck = false
        health.hudRequested(now: date(now))
    }

    private func apply(_ event: ChaosEvent) {
        switch event.kind {
        case .deviceEndedSession, .rapidRepeatedEnds:
            if sessionUp { endSession() }
        case .neuralBandTap:
            guard sessionUp else { return }
            if !inputsActive || !controlsEnabled {
                // The tap still arrived, but inputs were down or display-only mode ignored it.
                health.input(source: "neuralBandDrag", type: "drag", ignored: true, now: date(now))
                health.input(source: "neuralBand", type: "select", ignored: true, now: date(now))
                return
            }
            // Zero-distance drag followed by select from the Neural Band.
            health.input(source: "neuralBandDrag", type: "drag", ignored: true, now: date(now))
            let select = GlassesInputAction.scoreConfirm
            var ignored = false
            if GlassesInputGuard.isSettling(inputsActiveSince: inputsActiveSince, now: date(now)) {
                ignored = true
            } else if GlassesInputGuard.isDuplicate(action: select, lastAction: lastAction, lastAt: lastActionAt, now: date(now)) {
                ignored = true
            } else if !GlassesInputGuard.selectMayOpenScoreEntry(source: .neuralBand) {
                ignored = true
            }
            health.input(source: "neuralBand", type: "select", ignored: ignored, now: date(now))
            if !ignored {
                lastAction = select
                lastActionAt = date(now)
                if !scorePromptOpen {
                    scorePromptOpen = true
                    phantom += 1
                    health.scoreEntryOpened(by: "neuralBand/select", unintended: true)
                }
            }
        case .inputsPermissionDenied:
            inputsDenied = true
            inputsActive = false
        case .inputsCommunicationError:
            inputsActive = false
        case .displayStoppedAfterSleepClear:
            // The app no longer clears the HUD for sleep, but a stopped display can still happen.
            guard sessionUp else { return }
            setDisplay(false)
            recoverDisplay()
        case .slowDisplayAck:
            guard sessionUp else { return }
            health.hudRequested(now: date(now))
            pendingAckAt = now + 1.2
            dropAck = false
        case .droppedDisplayAck:
            guard sessionUp else { return }
            health.hudRequested(now: date(now))
            pendingAckAt = now + 0.4
            dropAck = true
        case .background:
            health.backgrounded()
        case .foreground:
            if sessionUp {
                health.hudRequested(now: date(now))
                pendingAckAt = now + 0.3
            }
        case .yardageChange:
            requestHUD()
        }
    }
}

enum ChaosGlassesSetting {
    static let key = "parbuddy.chaosGlassesEnabled"
    static let seedKey = "parbuddy.chaosGlassesSeed"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        if ProcessInfo.processInfo.arguments.contains("-UITestChaosGlasses") { return true }
        return defaults.bool(forKey: key)
    }

    static func seed(defaults: UserDefaults = .standard) -> UInt64 {
        let stored = defaults.object(forKey: seedKey) as? Int ?? 1830
        return UInt64(stored)
    }
}
