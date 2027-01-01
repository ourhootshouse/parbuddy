import Combine
import Foundation
import UIKit

/// Why a diagnostics report was uploaded.
enum DiagnosticsUploadReason: String {
    case connectionFailed = "connection_failed"
    case inputAttachFailed = "input_attach_failed"
    case sessionStateChanged = "session_state_changed"
    case streaming = "streaming"
    case periodic = "periodic"
    case manual = "manual"
    case displayProblem = "display_problem"
    case background = "background"
    case crashPreviousLaunch = "crash_previous_launch"
    case error = "error"
}

struct DiagnosticsUploadPayload: Codable, Equatable {
    struct Event: Codable, Equatable {
        let at: String
        let message: String
    }

    var installId: String
    var reason: String
    var appVersion: String
    var appBuild: String
    var deviceModel: String
    var iosVersion: String
    var glassesState: String
    var sessionState: String
    var inputAttachStatus: String
    var registration: String
    var glassesMode: String?
    var lastFailure: String?
    var devices: [String]
    var permissions: [String: String]
    var checklist: [GlassesStatusItem]?
    var crashReport: String?
    var note: String?
    var clientTime: String
    var events: [Event]
    var glassesHealth: GlassesHealthReport?
}

/// Pure helpers, kept separate so they can be unit tested.
enum DiagnosticsUploadPolicy {
    static let sharingKey = "parbuddy.shareDiagnosticsWithDeveloper"
    static let installIdKey = "parbuddy.diagnosticsInstallId"
    /// Near-live streaming cadence during an active glasses round (only uploads if new events arrived).
    static let streamingInterval: TimeInterval = 15
    /// Slower heartbeat cadence when only viewing the Glasses tab without an active round.
    static let periodicInterval: TimeInterval = 120
    static let debounceInterval: TimeInterval = 3
    /// Urgent debounce for display stops, permission denials, and errors.
    static let urgentDebounceInterval: TimeInterval = 1.0

    /// Sharing is on unless the user turned it off.
    static func sharingEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: sharingKey) as? Bool ?? true
    }

    static func installId(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: installIdKey), existing.count >= 8 { return existing }
        let fresh = UUID().uuidString
        defaults.set(fresh, forKey: installIdKey)
        return fresh
    }

    /// Classifies a diagnostics log line into an automatic upload trigger, if any.
    static func suppressesAutomaticUpload(_ reason: DiagnosticsUploadReason, glassesMode: GlassesHUDMode) -> Bool {
        reason == .inputAttachFailed && glassesMode == .simulated
    }

    static func trigger(for message: String) -> DiagnosticsUploadReason? {
        let lower = message.lowercased()
        if lower.hasPrefix("glasses input #") { return nil }
        if lower.hasPrefix("glasses display state: stopped") || lower.hasPrefix("glasses display state: stopping") { return .displayProblem }
        if lower.hasPrefix("glasses display:"),
           lower.contains("failed") || lower.contains("stopped") || lower.contains("recovery limit") || lower.contains("deferred") {
            return .displayProblem
        }
        // Missing microphone audio is not a glasses Inputs failure.
        if lower.hasPrefix("voice recognizer state:"), lower.contains("no audio input") { return nil }
        if lower.hasPrefix("glasses inputs retry limit reached") { return .inputAttachFailed }
        if lower.contains("input"), lower.contains("fail") || lower.contains("error") || lower.contains("unavailable") || lower.contains("returned nil") || lower.contains("denied") {
            return .inputAttachFailed
        }
        if lower.hasPrefix("network error:") || lower.hasPrefix("audio session error:") || lower.hasPrefix("voice error:") || lower.contains("permission denied") {
            return .error
        }
        if lower.hasPrefix("device session state:") { return .sessionStateChanged }
        if lower.contains("session"), lower.contains("fail") || lower.contains("error") { return .connectionFailed }
        if lower.contains("failed"),
           lower.contains("connect") || lower.contains("registration") || lower.contains("pairing")
            || lower.contains("meta ai") || lower.contains("callback") || lower.contains("sdk")
            || lower.contains("display") || lower.contains("permission") {
            return .connectionFailed
        }
        if lower.hasPrefix("connect skipped") { return .connectionFailed }
        return nil
    }

    /// Removes coordinate-looking text so reports never carry a location.
    static func scrubLocation(_ text: String) -> String {
        var out = text
        let patterns = [
            #"\b(?i:lat|lon|lng|latitude|longitude)\s*[:=]\s*-?\d{1,3}\.\d+"#,
            #"-?\d{1,2}\.\d{4,}\s*,\s*-?\d{1,3}\.\d{4,}"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(out.startIndex..., in: out)
                out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: "[redacted]")
            }
        }
        return out
    }

    static var deviceModel: String {
        var system = utsname()
        uname(&system)
        let mirror = Mirror(reflecting: system.machine)
        let id = mirror.children.reduce(into: "") { acc, element in
            guard let value = element.value as? Int8, value != 0 else { return }
            acc.append(Character(UnicodeScalar(UInt8(value))))
        }
        return id.isEmpty ? UIDevice.current.model : id
    }
}

/// Persists failed diagnostics uploads when the phone is offline so they are retried later.
final class DiagnosticsOfflineQueue {
    private let fileURL: URL
    private let maxItems = 20

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            let folder = dir.appendingPathComponent("ParBuddyDiagnostics", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            self.fileURL = folder.appendingPathComponent("offline-queue.json")
        }
    }

    func load() -> [DiagnosticsUploadPayload] {
        guard let data = try? Data(contentsOf: fileURL),
              let items = try? JSONDecoder().decode([DiagnosticsUploadPayload].self, from: data) else {
            return []
        }
        return items
    }

    func enqueue(_ payload: DiagnosticsUploadPayload) {
        var items = load()
        items.append(payload)
        if items.count > maxItems {
            items.removeFirst(items.count - maxItems)
        }
        save(items)
    }

    func replace(with items: [DiagnosticsUploadPayload]) {
        if items.isEmpty {
            try? FileManager.default.removeItem(at: fileURL)
        } else {
            save(items)
        }
    }

    private func save(_ items: [DiagnosticsUploadPayload]) {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }
}

/// Uploads ParBuddy diagnostics reports to the Worker.
///
/// iOS background execution notes:
/// - Every upload wraps its network call in UIApplication.beginBackgroundTask, which grants ~30s
///   after the user backgrounds ParBuddy to finish flushing the latest report.
/// - During an active glasses round, ParBuddy holds bluetooth-central and audio background modes
///   (for the glasses connection and Speak/Listen), so the 15s near-live streaming loop continues
///   while the glasses session is active. If iOS suspends an idle app, queued reports flush on the
///   next foreground or reconnect.
@MainActor
final class DiagnosticsUploader: ObservableObject {
    static let shared = DiagnosticsUploader()

    @Published private(set) var lastReportId: String?
    @Published private(set) var lastUploadDate: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isUploading = false
    @Published private(set) var queuedCount = 0

    private let diagnostics: PairingDiagnostics
    private let defaults: UserDefaults
    private let baseURL: URL
    private let session: URLSession
    private let offlineQueue: DiagnosticsOfflineQueue

    /// Actual mode of the current round, including the default simulated mode and restored rounds.
    var currentGlassesMode: GlassesHUDMode?

    private var effectiveGlassesMode: GlassesHUDMode {
        currentGlassesMode
            ?? GlassesHUDMode(rawValue: defaults.string(forKey: "parbuddy.glassesHUDMode") ?? "")
            ?? .simulated
    }

    private var glassesTabVisible = false
    private var roundActiveWithGlasses = false
    private var lastUploadedEntryID: UUID?
    private var lastUploadedEntryCount = 0
    private var pendingReason: DiagnosticsUploadReason?
    private var debounceTask: Task<Void, Never>?
    private var periodicTask: Task<Void, Never>?
    private var cancellables: Set<AnyCancellable> = []
    private var started = false
    private var lifecycleObservers: [NSObjectProtocol] = []

    init(
        diagnostics: PairingDiagnostics? = nil,
        defaults: UserDefaults = .standard,
        baseURL: URL = CourseAPI.defaultBaseURL,
        session: URLSession = .shared,
        offlineQueue: DiagnosticsOfflineQueue = DiagnosticsOfflineQueue()
    ) {
        self.diagnostics = diagnostics ?? PairingDiagnostics.shared
        self.defaults = defaults
        self.baseURL = baseURL
        self.session = session
        self.offlineQueue = offlineQueue
        self.queuedCount = offlineQueue.load().count
    }

    /// Starts observing the diagnostics log. Safe to call more than once.
    func start() {
        guard !started else { return }
        started = true
        diagnostics.$entries
            .dropFirst()
            .sink { [weak self] entries in
                guard let self, let last = entries.last else { return }
                guard let reason = DiagnosticsUploadPolicy.trigger(for: last.message) else { return }
                self.scheduleAutomaticUpload(reason: reason)
            }
            .store(in: &cancellables)
        let center = NotificationCenter.default
        lifecycleObservers = [
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.appDidEnterBackground() }
            },
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.updatePeriodicLoop()
                    await self?.flushOfflineQueue()
                }
            },
        ]
        Task { [weak self] in
            await self?.flushOfflineQueue()
        }
    }

    /// Uploads the latest log immediately when the app goes to the background during a glasses round,
    /// so a tester switching apps still leaves a report behind.
    func appDidEnterBackground() async {
        guard periodicEligible, DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) else { return }
        diagnostics.log("ParBuddy moved to the background")
        _ = await upload(reason: .background, note: nil, crashReport: nil)
    }

    func setGlassesTabVisible(_ visible: Bool) {
        glassesTabVisible = visible
        updatePeriodicLoop()
    }

    func setRoundActive(glassesModeOn: Bool) {
        let started = glassesModeOn && !roundActiveWithGlasses
        roundActiveWithGlasses = glassesModeOn
        updatePeriodicLoop()
        if started, DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) {
            Task { [weak self] in _ = await self?.upload(reason: .streaming, note: "glasses round started", crashReport: nil) }
        }
    }

    private var periodicEligible: Bool { glassesTabVisible || roundActiveWithGlasses }

    private func updatePeriodicLoop() {
        periodicTask?.cancel()
        periodicTask = nil
        guard periodicEligible else { return }
        let interval = roundActiveWithGlasses ? DiagnosticsUploadPolicy.streamingInterval : DiagnosticsUploadPolicy.periodicInterval
        periodicTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled, let self else { return }
                await self.periodicTick()
            }
        }
    }

    func periodicTick() async {
        guard periodicEligible else { return }
        await flushOfflineQueue()
        if roundActiveWithGlasses {
            // Near-live streaming: upload every 15s, batched, ONLY if there are new events.
            guard hasNewEvents else { return }
            _ = await upload(reason: .streaming, note: nil, crashReport: nil)
        } else {
            guard hasNewEvents else { return }
            _ = await upload(reason: .periodic, note: nil, crashReport: nil)
        }
    }

    var hasNewEvents: Bool {
        let entries = diagnostics.entries
        guard let last = entries.last else { return false }
        if let lastUploadedEntryID, last.id == lastUploadedEntryID, entries.count == lastUploadedEntryCount { return false }
        return true
    }

    private func scheduleAutomaticUpload(reason: DiagnosticsUploadReason) {
        guard DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) else { return }
        if DiagnosticsUploadPolicy.suppressesAutomaticUpload(reason, glassesMode: effectiveGlassesMode) { return }
        if pendingReason == nil || reason == .connectionFailed || reason == .inputAttachFailed || reason == .displayProblem || reason == .error {
            pendingReason = reason
        }
        debounceTask?.cancel()
        let urgent = reason == .displayProblem || reason == .inputAttachFailed || reason == .connectionFailed || reason == .sessionStateChanged || reason == .error
        let wait = urgent ? DiagnosticsUploadPolicy.urgentDebounceInterval : DiagnosticsUploadPolicy.debounceInterval
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, let reason = self.pendingReason else { return }
            self.pendingReason = nil
            self.debounceTask = nil
            _ = await self.upload(reason: reason, note: nil, crashReport: nil)
        }
    }

    private var healthTask: Task<Void, Never>?

    /// Upload the glasses health score every 2 minutes while a tracked round is active.
    func startHealthUploads() {
        healthTask?.cancel()
        healthTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120 * 1_000_000_000)
                guard !Task.isCancelled, let self else { return }
                guard GlassesHealthRecorder.shared.isActive else { return }
                _ = await self.upload(reason: .periodic, note: "glasses health", crashReport: nil)
            }
        }
    }

    func stopHealthUploads() {
        healthTask?.cancel()
        healthTask = nil
    }

    func uploadHealth(note: String) async {
        _ = await upload(reason: .periodic, note: note, crashReport: nil, force: false)
    }

    /// Manual "Send logs now" / "Send to developer". Works even when automatic sharing is off.
    @discardableResult
    func sendNow(note: String? = nil) async -> Result<String, Error> {
        await upload(reason: .manual, note: note, crashReport: nil, force: true)
    }

    /// Uploads a crash breadcrumb or MetricKit diagnostic captured from the previous launch.
    @discardableResult
    func uploadCrashReport(_ summary: String) async -> Result<String, Error> {
        await upload(reason: .crashPreviousLaunch, note: "previous launch crash report", crashReport: summary, force: false)
    }

    /// Retries any reports that were queued while offline.
    func flushOfflineQueue() async {
        let queued = offlineQueue.load()
        guard !queued.isEmpty else {
            queuedCount = 0
            return
        }
        var remaining: [DiagnosticsUploadPayload] = []
        var stopped = false
        for payload in queued {
            if payload.reason == DiagnosticsUploadReason.inputAttachFailed.rawValue, payload.glassesMode == GlassesHUDMode.simulated.rawValue {
                continue
            }
            if stopped {
                remaining.append(payload)
                continue
            }
            do {
                _ = try await postPayload(payload)
            } catch {
                remaining.append(payload)
                stopped = true
            }
        }
        offlineQueue.replace(with: remaining)
        queuedCount = remaining.count
    }

    @discardableResult
    private func upload(
        reason: DiagnosticsUploadReason,
        note: String?,
        crashReport: String?,
        force: Bool = false
    ) async -> Result<String, Error> {
        if !force && !DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) {
            return .failure(DiagnosticsUploadError.sharingDisabled)
        }
        if !force && DiagnosticsUploadPolicy.suppressesAutomaticUpload(reason, glassesMode: effectiveGlassesMode) {
            return .failure(DiagnosticsUploadError.suppressedInSimulatedMode)
        }
        if isUploading && !force {
            scheduleAutomaticUpload(reason: reason)
            return .failure(DiagnosticsUploadError.busy)
        }
        isUploading = true
        defer { isUploading = false }

        var backgroundTask: UIBackgroundTaskIdentifier = .invalid
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ParBuddyDiagnosticsUpload") {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }
        defer {
            if backgroundTask != .invalid {
                UIApplication.shared.endBackgroundTask(backgroundTask)
                backgroundTask = .invalid
            }
        }

        let entriesSnapshot = diagnostics.entries
        let payload = makePayload(reason: reason, note: note, entries: entriesSnapshot, crashReport: crashReport)
        do {
            let reportId = try await postPayload(payload)
            lastReportId = reportId
            lastUploadDate = Date()
            lastError = nil
            lastUploadedEntryID = entriesSnapshot.last?.id
            lastUploadedEntryCount = entriesSnapshot.count
            if queuedCount > 0 {
                await flushOfflineQueue()
            }
            return .success(reportId)
        } catch {
            lastError = error.localizedDescription
            offlineQueue.enqueue(payload)
            queuedCount = offlineQueue.load().count
            return .failure(error)
        }
    }

    private func postPayload(_ payload: DiagnosticsUploadPayload) async throws -> String {
        var request = URLRequest(url: baseURL.appendingPathComponent("v1/diagnostics"))
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token = KeychainTokenStore.load() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try Self.encodeBounded(payload)
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw DiagnosticsUploadError.badResponse }
        guard (200..<300).contains(http.statusCode) else { throw DiagnosticsUploadError.http(http.statusCode) }
        struct Reply: Decodable { let reportId: String }
        let reply = try JSONDecoder().decode(Reply.self, from: data)
        return reply.reportId
    }

    func makePayload(
        reason: DiagnosticsUploadReason,
        note: String?,
        entries: [PairingLogEntry]? = nil,
        crashReport: String? = nil
    ) -> DiagnosticsUploadPayload {
        let info = Bundle.main.infoDictionary ?? [:]
        let list = entries ?? diagnostics.entries
        var inputStatus = diagnostics.inputsStatus
        if diagnostics.lastInputsFailure != "None" {
            inputStatus += "; last error: " + diagnostics.lastInputsFailure
        }
        let scrub = DiagnosticsUploadPolicy.scrubLocation
        let checklist = GlassesStatusEvaluator.evaluate(diagnostics: diagnostics)
        return DiagnosticsUploadPayload(
            installId: DiagnosticsUploadPolicy.installId(defaults: defaults),
            reason: reason.rawValue,
            appVersion: info["CFBundleShortVersionString"] as? String ?? "?",
            appBuild: info["CFBundleVersion"] as? String ?? "?",
            deviceModel: DiagnosticsUploadPolicy.deviceModel,
            iosVersion: UIDevice.current.systemVersion,
            glassesState: "\(diagnostics.connection); registration=\(diagnostics.registration)",
            sessionState: diagnostics.sessionState,
            inputAttachStatus: String(scrub(PairingDiagnosticsFormat.sanitize(inputStatus)).prefix(280)),
            registration: diagnostics.registration,
            glassesMode: reason == .inputAttachFailed ? effectiveGlassesMode.rawValue : (currentGlassesMode?.rawValue ?? defaults.string(forKey: "parbuddy.glassesHUDMode")),
            lastFailure: diagnostics.failure.map { scrub($0.details) },
            devices: diagnostics.devices.map { scrub($0) },
            permissions: diagnostics.permissions.mapValues { scrub($0) },
            checklist: checklist,
            crashReport: crashReport.map { String(scrub($0).prefix(3800)) },
            note: note.map { scrub($0) },
            clientTime: PairingDiagnosticsFormat.timestamp(Date()),
            events: list.suffix(200).map {
                DiagnosticsUploadPayload.Event(at: PairingDiagnosticsFormat.timestamp($0.date), message: scrub($0.message))
            },
            glassesHealth: GlassesHealthRecorder.shared.currentReport()
        )
    }
}

extension DiagnosticsUploader {
    /// Keep the newest events and stay below the Worker's 64 KB request limit.
    static func encodeBounded(_ original: DiagnosticsUploadPayload) throws -> Data {
        var payload = original
        payload.events = payload.events.map {
            DiagnosticsUploadPayload.Event(at: $0.at, message: String($0.message.prefix(1000)))
        }
        payload.lastFailure = payload.lastFailure.map { String($0.prefix(1000)) }
        payload.note = payload.note.map { String($0.prefix(2000)) }
        payload.crashReport = payload.crashReport.map { String($0.prefix(3800)) }
        let encoder = JSONEncoder()
        var data = try encoder.encode(payload)
        while data.count > 60 * 1024 && !payload.events.isEmpty {
            payload.events.removeFirst(max(1, payload.events.count / 8))
            data = try encoder.encode(payload)
        }
        return data
    }
}

enum DiagnosticsUploadError: LocalizedError {
    case sharingDisabled
    case suppressedInSimulatedMode
    case busy
    case badResponse
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .sharingDisabled: return "Diagnostics sharing is turned off."
        case .suppressedInSimulatedMode: return "Automatic input reports are not sent in simulated glasses mode."
        case .busy: return "An upload is already in progress."
        case .badResponse: return "Unexpected server response."
        case .http(let code): return "Server returned \(code)."
        }
    }
}
