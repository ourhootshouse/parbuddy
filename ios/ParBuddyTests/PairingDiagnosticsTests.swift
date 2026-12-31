import XCTest
@testable import ParBuddy

@MainActor
final class PairingDiagnosticsTests: XCTestCase {
    func testMasksClientTokenToLastFourCharacters() {
        XCTAssertEqual(PairingDiagnosticsFormat.maskToken("AR|123|abcdefgh9876"), "••••9876")
        XCTAssertEqual(PairingDiagnosticsFormat.maskToken(nil), "Missing")
        XCTAssertEqual(PairingDiagnosticsFormat.maskToken(""), "Missing")
        XCTAssertEqual(PairingDiagnosticsFormat.maskToken("abc"), "••••")
    }

    func testRedactsCallbackTokensAndKeepsAction() {
        let url = URL(string: "https://user:password@parbuddy.ourhootshouse.workers.dev/mwdat/callback?metaWearablesAction=completeRegistration&token=secret123&signature=abc#fragmentsecret")!
        let safe = PairingDiagnosticsFormat.redactedURL(url)
        XCTAssertTrue(safe.contains("parbuddy.ourhootshouse.workers.dev/mwdat/callback"))
        XCTAssertTrue(safe.contains("metaWearablesAction=completeRegistration"))
        XCTAssertTrue(safe.contains("token=REDACTED"))
        for secret in ["secret123", "abc", "password", "fragmentsecret"] {
            XCTAssertFalse(safe.contains(secret), "Leaked \(secret): \(safe)")
        }
    }

    func testLogsRedactErrorsAndUrls() {
        let diagnostics = PairingDiagnostics()
        let error = NSError(domain: "TestDomain", code: 42, userInfo: [
            NSLocalizedDescriptionKey: "Failed for parbuddy://callback?metaWearablesAction=register&token=hidden",
            "access_token": "anotherSecret",
        ])
        diagnostics.fail("Pairing", error: error)
        let text = diagnostics.entries.map(\.message).joined(separator: "\n")
        XCTAssertTrue(text.contains("domain=TestDomain"))
        XCTAssertTrue(text.contains("code=42"))
        XCTAssertFalse(text.contains("hidden"))
        XCTAssertFalse(text.contains("anotherSecret"))
        XCTAssertEqual(diagnostics.showFailureAlert, true)
        XCTAssertTrue(diagnostics.failure?.message.contains("TestDomain 42") == true)
        XCTAssertTrue(diagnostics.failure?.nextSteps.contains("Accept the ParBuddy tester invite") == true)

        let embedded = "AR|123|abcdefgh9876"
        let sanitized = PairingDiagnosticsFormat.sanitize("token \(embedded)", clientToken: embedded)
        XCTAssertEqual(sanitized, "token ••••9876")
    }

    func testLogIsBoundedPersistedAndDeduplicatesState() {
        let suite = "PairingDiagnosticsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let diagnostics = PairingDiagnostics(defaults: defaults)
        diagnostics.update(registration: "registered")
        diagnostics.update(registration: "registered")
        XCTAssertEqual(diagnostics.entries.count, 1)
        for i in 0..<205 { diagnostics.log("event \(i)") }
        XCTAssertEqual(diagnostics.entries.count, 200)
        XCTAssertEqual(PairingDiagnostics(defaults: defaults).entries, diagnostics.entries)
        diagnostics.clearLog()
        XCTAssertTrue(PairingDiagnostics(defaults: defaults).entries.isEmpty)
    }

    func testAppDeclaresMetaAIQueryScheme() {
        let schemes = Bundle.main.object(forInfoDictionaryKey: "LSApplicationQueriesSchemes") as? [String]
        XCTAssertTrue(schemes?.contains(PairingDiagnostics.metaAIScheme) == true)
        let report = PairingDiagnostics().report
        XCTAssertTrue(report.contains("MWDAT SDK version"))
        if let token = PairingDiagnosticsFormat.config("ClientToken"), !token.isEmpty {
            XCTAssertFalse(report.contains(token))
        }
    }
}
