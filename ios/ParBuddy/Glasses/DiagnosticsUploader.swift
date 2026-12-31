import Combine
import Foundation
import UIKit

/// Why a diagnostics report was uploaded.
enum DiagnosticsUploadReason: String {
    case connectionFailed = "connection_failed"
    case inputAttachFailed = "input_attach_failed"
    case sessionStateChanged = "session_state_changed"
    case periodic = "periodic"
    case manual = "manual"
    case displayProblem = "display_problem"
    case background = "background"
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
    var note: String?
    var clientTime: String
    var events: [Event]
}

/// Pure helpers, kept separate so they can be unit tested.
enum DiagnosticsUploadPolicy {
    static let sharingKey = "parbuddy.shareDiagnosticsWithDeveloper"
    static let installIdKey = "parbuddy.diagnosticsInstallId"
    static let periodicInterval: TimeInterval = 120
    static let debounceInterval: TimeInterval = 6
    /// Display problems upload quickly so a blank HUD is captured while it is happening.
    static let urgentDebounceInterval: TimeInterval = 1.5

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
    static func trigger(for message: String) -> DiagnosticsUploadReason? {
        let lower = message.lowercased()
        if lower.hasPrefix("glasses input #") { return nil }
        if lower.hasPrefix("glasses display state: stopped") || lower.hasPrefix("glasses display state: stopping") { return .displayProblem }
        if lower.hasPrefix("glasses display:"),
           lower.contains("failed") || lower.contains("stopped") || lower.contains("recovery limit") || lower.contains("deferred") {
            return .displayProblem
        }
        if lower.hasPrefix("glasses inputs retry limit reached") { return .inputAttachFailed }
        if lower.contains("input"), lower.contains("fail") || lower.contains("error") || lower.contains("unavailable") || lower.contains("returned nil") {
            return .inputAttachFailed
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
            out = out.replacingOccurrences(of: pattern, with: "[location removed]", options: .regularExpression)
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

@MainActor
final class DiagnosticsUploader: ObservableObject {
    static let shared = DiagnosticsUploader()

    @Published private(set) var lastReportId: String?
    @Published private(set) var lastUploadDate: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isUploading = false

    private let diagnostics: PairingDiagnostics
    private let defaults: UserDefaults
    private let baseURL: URL
    private let session: URLSession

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
        session: URLSession = .shared
    ) {
        self.diagnostics = diagnostics ?? PairingDiagnostics.shared
        self.defaults = defaults
        self.baseURL = baseURL
        self.session = session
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
                Task { @MainActor in self?.updatePeriodicLoop() }
            },
        ]
    }

    /// Uploads the latest log when the app goes to the background during a glasses round,
    /// so a tester switching apps still leaves a report behind.
    func appDidEnterBackground() async {
        guard periodicEligible, DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) else { return }
        diagnostics.log("ParBuddy moved to the background")
        _ = await upload(reason: .background, note: nil)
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
            Task { [weak self] in _ = await self?.upload(reason: .periodic, note: "glasses round started") }
        }
    }

    private var periodicEligible: Bool { glassesTabVisible || roundActiveWithGlasses }

    private func updatePeriodicLoop() {
        if periodicEligible {
            guard periodicTask == nil else { return }
            periodicTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(DiagnosticsUploadPolicy.periodicInterval * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    await self.periodicTick()
                }
            }
        } else {
            periodicTask?.cancel()
            periodicTask = nil
        }
    }

    func periodicTick() async {
        guard periodicEligible else { return }
        // Upload every tick during an active glasses round, even with no new events, so a
        // quiet or blank-HUD stretch still leaves a report showing the glasses state.
        let fresh = hasNewEvents
        _ = await upload(reason: .periodic, note: fresh ? nil : "heartbeat: no new glasses events")
    }

    var hasNewEvents: Bool {
        let entries = diagnostics.entries
        guard let last = entries.last else { return false }
        if let lastUploadedEntryID, last.id == lastUploadedEntryID, entries.count == lastUploadedEntryCount { return false }
        if lastUploadedEntryID == nil { return true }
        return true
    }

    private func scheduleAutomaticUpload(reason: DiagnosticsUploadReason) {
        guard DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) else { return }
        // Keep the most specific reason if several arrive during the debounce window.
        if pendingReason == nil || reason == .connectionFailed || reason == .inputAttachFailed || reason == .displayProblem {
            pendingReason = reason
        }
        debounceTask?.cancel()
        let wait = reason == .displayProblem ? DiagnosticsUploadPolicy.urgentDebounceInterval : DiagnosticsUploadPolicy.debounceInterval
        debounceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self, let reason = self.pendingReason else { return }
            self.pendingReason = nil
            self.debounceTask = nil
            _ = await self.upload(reason: reason, note: nil)
        }
    }

    /// Manual "Send to developer". Works even when automatic sharing is off, because the user asked for it.
    @discardableResult
    func sendNow(note: String? = nil) async -> Result<String, Error> {
        await upload(reason: .manual, note: note, force: true)
    }

    @discardableResult
    private func upload(reason: DiagnosticsUploadReason, note: String?, force: Bool = false) async -> Result<String, Error> {
        if !force && !DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults) {
            return .failure(DiagnosticsUploadError.sharingDisabled)
        }
        if isUploading && !force {
            // Try again shortly so a burst still ends with the latest log.
            scheduleAutomaticUpload(reason: reason)
            return .failure(DiagnosticsUploadError.busy)
        }
        isUploading = true
        defer { isUploading = false }

        let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "ParBuddyDiagnosticsUpload")
        defer {
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        }

        let entriesSnapshot = diagnostics.entries
        let payload = makePayload(reason: reason, note: note, entries: entriesSnapshot)
        do {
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
            lastReportId = reply.reportId
            lastUploadDate = Date()
            lastError = nil
            lastUploadedEntryID = entriesSnapshot.last?.id
            lastUploadedEntryCount = entriesSnapshot.count
            return .success(reply.reportId)
        } catch {
            lastError = error.localizedDescription
            return .failure(error)
        }
    }

    func makePayload(reason: DiagnosticsUploadReason, note: String?, entries: [PairingLogEntry]? = nil) -> DiagnosticsUploadPayload {
        let info = Bundle.main.infoDictionary ?? [:]
        let list = entries ?? diagnostics.entries
        var inputStatus = diagnostics.inputsStatus
        if diagnostics.lastInputsFailure != "None" {
            inputStatus += "; last error: " + diagnostics.lastInputsFailure
        }
        let scrub = DiagnosticsUploadPolicy.scrubLocation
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
            glassesMode: defaults.string(forKey: "parbuddy.glassesHUDMode"),
            lastFailure: diagnostics.failure.map { scrub($0.details) },
            devices: diagnostics.devices.map { scrub($0) },
            permissions: diagnostics.permissions.mapValues { scrub($0) },
            note: note.map { scrub($0) },
            clientTime: PairingDiagnosticsFormat.timestamp(Date()),
            events: list.suffix(200).map {
                DiagnosticsUploadPayload.Event(at: PairingDiagnosticsFormat.timestamp($0.date), message: scrub($0.message))
            }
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
    case busy
    case badResponse
    case http(Int)

    var errorDescription: String? {
        switch self {
        case .sharingDisabled: return "Diagnostics sharing is turned off."
        case .busy: return "An upload is already in progress."
        case .badResponse: return "Unexpected server response."
        case .http(let code): return "Server returned \(code)."
        }
    }
}
