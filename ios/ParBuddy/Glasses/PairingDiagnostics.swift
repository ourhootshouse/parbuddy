import AVFoundation
import Combine
import CoreBluetooth
import Foundation
import UIKit
import os

enum PairingDiagnosticsFormat {
    static func maskToken(_ token: String?) -> String {
        guard let token, !token.isEmpty else { return "Missing" }
        if token.count <= 4 { return "••••" }
        return "••••" + String(token.suffix(4))
    }

    static func redactedURL(_ url: URL) -> String {
        guard var c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "[unreadable URL]" }
        c.user = nil
        c.password = nil
        if c.fragment != nil { c.fragment = "REDACTED" }
        let safeNames: Set<String> = ["metaWearablesAction", "permission", "error", "error_code", "errorCode"]
        c.queryItems = c.queryItems?.map { item in
            if safeNames.contains(item.name), let value = item.value,
               value.range(of: #"^[A-Za-z0-9_.-]{1,64}$"#, options: .regularExpression) != nil {
                return item
            }
            return URLQueryItem(name: item.name, value: item.value == nil ? nil : "REDACTED")
        }
        return c.string ?? "[unreadable URL]"
    }

    static func sanitize(_ text: String, clientToken: String? = PairingDiagnosticsFormat.config("ClientToken")) -> String {
        var out = text
        if let token = clientToken, !token.isEmpty {
            out = out.replacingOccurrences(of: token, with: maskToken(token))
            let parts = token.split(separator: "|")
            if parts.count > 1, let secret = parts.last, secret.count >= 8 {
                out = out.replacingOccurrences(of: String(secret), with: "REDACTED")
            }
        }
        if let regex = try? NSRegularExpression(pattern: #"[A-Za-z][A-Za-z0-9+.-]*://[^\s\"<>]+"#) {
            let ns = out as NSString
            for match in regex.matches(in: out, range: NSRange(location: 0, length: ns.length)).reversed() {
                let raw = ns.substring(with: match.range)
                if let url = URL(string: raw) {
                    out = (out as NSString).replacingCharacters(in: match.range, with: redactedURL(url))
                }
            }
        }
        return out
    }

    static func config(_ key: String, bundle: Bundle = .main) -> String? {
        (bundle.object(forInfoDictionaryKey: "MWDAT") as? [String: Any])?[key] as? String
    }

    static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var parts = [
            "domain=\(ns.domain)",
            "code=\(ns.code)",
            "type=\(errorType(error))",
            "description=\(ns.localizedDescription)",
        ]
        if let reason = ns.localizedFailureReason { parts.append("reason=\(reason)") }
        if let suggestion = ns.localizedRecoverySuggestion { parts.append("suggestion=\(suggestion)") }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            parts.append("underlying=\(underlying.domain) \(underlying.code): \(underlying.localizedDescription)")
        }
        for key in ns.userInfo.keys.sorted() where ![NSLocalizedDescriptionKey, NSLocalizedFailureReasonErrorKey, NSLocalizedRecoverySuggestionErrorKey, NSUnderlyingErrorKey].contains(key) {
            let lower = key.lowercased()
            if lower.contains("token") || lower.contains("secret") || lower.contains("signature") || lower.contains("password") || lower.contains("url") {
                parts.append("\(key)=REDACTED")
            } else if let value = ns.userInfo[key] {
                parts.append("\(key)=\(value)")
            }
        }
        return sanitize(parts.joined(separator: "; "))
    }

    private static func errorType(_ error: Error) -> String {
        if type(of: error) == NSError.self || (error as Any) is NSError && String(reflecting: type(of: error)).contains("NSError") {
            return String(describing: type(of: error))
        }
        // Swift enums describe their case; avoid dumping NSError userInfo.
        let described = String(reflecting: error)
        return described.count > 200 ? String(describing: type(of: error)) : described
    }

    static func timestamp(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }
}

struct PairingLogEntry: Codable, Identifiable, Equatable {
    var id = UUID()
    let date: Date
    let message: String

    var line: String { "\(PairingDiagnosticsFormat.timestamp(date))  \(message)" }
}

struct PairingFailure: Identifiable, Equatable {
    let id = UUID()
    let step: String
    let code: String
    let details: String
    let nextSteps: String

    var message: String {
        "\(step) failed.\nError code: \(code)\n\n\(nextSteps)"
    }

    static func make(step: String, error: Error) -> PairingFailure {
        let ns = error as NSError
        let description = (String(describing: error) + " " + ns.localizedDescription).lowercased()
        var next = "Accept the ParBuddy tester invite from Meta in the email, then update the Meta AI app. Make sure you are signed in to Meta AI with the same Meta account, turn on your glasses, and try pairing again."
        if description.contains("metaainotinstalled") || description.contains("meta_ai_not_installed") {
            next = "Install or update the Meta AI app from the App Store, sign in, and try pairing again."
        } else if description.contains("permission") {
            next = "Allow ParBuddy to use the glasses camera in the Meta AI app, then try again. You can still play a round using only your iPhone."
        } else if description.contains("noeligibledevice") || description.contains("notconnected") || description.contains("devicenotworn") {
            next = "Turn on and unfold your glasses, put them on, and check that Bluetooth is on and the glasses appear as connected in Meta AI. Accept the ParBuddy tester invite from Meta in the email, then update the Meta AI app and try again."
        } else if description.contains("network") || ns.domain == NSURLErrorDomain {
            next = "Check your internet connection and try pairing again."
        }
        return PairingFailure(
            step: step,
            code: "\(ns.domain) \(ns.code) (\(String(describing: error)))",
            details: PairingDiagnosticsFormat.describe(error),
            nextSteps: next
        )
    }
}

@MainActor
final class PairingDiagnostics: ObservableObject {
    static let shared = PairingDiagnostics(defaults: .standard)

    @Published private(set) var entries: [PairingLogEntry] = []
    @Published private(set) var failure: PairingFailure?
    @Published var showFailureAlert = false
    @Published private(set) var registration = "Unknown"
    @Published private(set) var connection = "Not connected"
    @Published private(set) var sessionState = "No session"
    @Published private(set) var devices: [String] = []
    @Published private(set) var permissions: [String: String] = [:]
    @Published private(set) var inputsStatus = "Not attached yet"
    /// True after Meta reports InputsError.permissionDenied (Inputs capability not enabled for the app).
    @Published private(set) var inputsPermissionDenied = false
    @Published private(set) var lastInputsFailure = "None"

    private let defaults: UserDefaults?
    private let storageKey = "parbuddy.pairingDiagnostics"
    private let limit = 200
    private let logger = OSLog(subsystem: "com.ourhootshouse.parbuddy", category: "pairing")

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        if let data = defaults?.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode([PairingLogEntry].self, from: data) {
            entries = Array(saved.suffix(limit))
        }
    }

    func log(_ message: String) {
        let safe = PairingDiagnosticsFormat.sanitize(message)
        // HUD updates retry the session automatically; keep repeated attempts from hiding pairing events.
        if safe.hasPrefix("Starting glasses session") || safe.hasPrefix("Creating glasses session failed") || safe.hasPrefix("Starting glasses session failed") {
            if entries.suffix(4).contains(where: { $0.message == safe }) { return }
        }
        entries.append(PairingLogEntry(date: Date(), message: safe))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
        os_log("%{public}@", log: logger, type: .default, safe)
        save()
    }

    func fail(_ step: String, error: Error) {
        let f = PairingFailure.make(step: step, error: error)
        let safe = PairingFailure(step: f.step, code: PairingDiagnosticsFormat.sanitize(f.code), details: f.details, nextSteps: f.nextSteps)
        failure = safe
        showFailureAlert = true
        log("\(step) failed: \(f.details)")
    }

    func beginAttempt() {
        failure = nil
        showFailureAlert = false
    }

    func succeeded() {
        failure = nil
        showFailureAlert = false
    }

    func clearLog() {
        entries = []
        save()
    }

    private func save() {
        guard let defaults, let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: storageKey)
    }

    func update(registration: String? = nil, connected: Bool? = nil, session: String? = nil) {
        if let registration, registration != self.registration {
            self.registration = registration
            log("Registration state: \(registration)")
        }
        if let connected {
            let value = connected ? "Connected" : "Not connected"
            if value != connection {
                connection = value
                log("Connection state: \(value)")
            }
        }
        if let session, session != sessionState {
            sessionState = session
            log("Device session state: \(session)")
        }
    }

    func setInputsStatus(_ value: String) {
        let safe = PairingDiagnosticsFormat.sanitize(value)
        guard inputsStatus != safe else { return }
        inputsStatus = safe
    }

    func setInputsPermissionDenied(_ value: Bool) {
        guard inputsPermissionDenied != value else { return }
        inputsPermissionDenied = value
    }

    func recordInputsFailure(_ value: String) {
        lastInputsFailure = "\(PairingDiagnosticsFormat.timestamp(Date()))  \(PairingDiagnosticsFormat.sanitize(value))"
    }

    func updateDevices(_ values: [String]) {
        guard values != devices else { return }
        devices = values
        log(values.isEmpty ? "Devices discovered: none" : "Devices discovered: \(values.joined(separator: "; "))")
    }

    func setPermission(_ name: String, _ value: String) {
        let safe = PairingDiagnosticsFormat.sanitize(value)
        guard permissions[name] != safe else { return }
        permissions[name] = safe
        log("Permission \(name): \(safe)")
    }

    static let metaAIScheme = "fb-viewapp"

    static var metaAIInstalled: Bool {
        guard let url = URL(string: "\(metaAIScheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    func refreshPhonePermissions() {
        let bt: String
        switch CBManager.authorization {
        case .allowedAlways: bt = "allowed"
        case .denied: bt = "denied"
        case .restricted: bt = "restricted"
        case .notDetermined: bt = "not determined"
        @unknown default: bt = "unknown"
        }
        setPermission("iPhone Bluetooth", bt)
        setPermission("iPhone camera", Self.capture(AVCaptureDevice.authorizationStatus(for: .video)))
        setPermission("iPhone microphone", Self.capture(AVCaptureDevice.authorizationStatus(for: .audio)))
    }

    private static func capture(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "allowed"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not determined"
        @unknown default: return "unknown"
        }
    }

    static var sdkVersion: String {
        let bundle = Bundle(identifier: "com.facebook.MWDATCore")
            ?? Bundle.main.privateFrameworksURL.flatMap { Bundle(url: $0.appendingPathComponent("MWDATCore.framework")) }
        if let v = bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String, !v.isEmpty {
            return v
        }
        return "1.2.0"
    }

    var summary: [(String, String)] {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "?"
        let build = info["CFBundleVersion"] as? String ?? "?"
        return [
            ("App version/build", "\(version) (\(build))"),
            ("iOS", UIDevice.current.systemVersion),
            ("MetaAppID", PairingDiagnosticsFormat.config("MetaAppID") ?? "Missing"),
            ("ClientToken", PairingDiagnosticsFormat.maskToken(PairingDiagnosticsFormat.config("ClientToken"))),
            ("AppLinkURLScheme / Universal Link", PairingDiagnosticsFormat.config("AppLinkURLScheme") ?? "Missing"),
            ("TeamID", PairingDiagnosticsFormat.config("TeamID") ?? "Missing"),
            ("Meta AI app", Self.metaAIInstalled ? "Installed" : "Not detected (\(Self.metaAIScheme)://)"),
            ("MWDAT SDK version", Self.sdkVersion),
            ("Registration", registration),
            ("Connection", connection),
            ("Device session", sessionState),
            ("Glasses inputs", inputsStatus),
            ("Last glasses inputs error", lastInputsFailure),
        ]
    }

    var report: String {
        var lines = ["ParBuddy Glasses Diagnostics", "Generated: \(PairingDiagnosticsFormat.timestamp(Date()))", ""]
        lines += summary.map { "\($0.0): \($0.1)" }
        lines += ["", "Devices discovered:"]
        lines += devices.isEmpty ? ["None"] : devices.map { "- \($0)" }
        lines += ["", "Permissions:"]
        lines += permissions.keys.sorted().map { "- \($0): \(permissions[$0] ?? "")" }
        if let failure {
            lines += ["", "Last pairing failure:", failure.message, failure.details]
        }
        lines += ["", "Pairing log:"]
        lines += entries.isEmpty ? ["No events recorded"] : entries.map(\.line)
        return PairingDiagnosticsFormat.sanitize(lines.joined(separator: "\n"))
    }
}
