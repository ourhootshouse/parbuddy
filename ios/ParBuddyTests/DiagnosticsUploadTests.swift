import XCTest
@testable import ParBuddy

@MainActor
final class DiagnosticsUploadTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let suite = "DiagnosticsUploadTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    func testSharingIsOnByDefaultAndRespectsOptOut() {
        let defaults = freshDefaults()
        XCTAssertTrue(DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults))
        defaults.set(false, forKey: DiagnosticsUploadPolicy.sharingKey)
        XCTAssertFalse(DiagnosticsUploadPolicy.sharingEnabled(defaults: defaults))
    }

    func testInstallIdIsStable() {
        let defaults = freshDefaults()
        let first = DiagnosticsUploadPolicy.installId(defaults: defaults)
        XCTAssertGreaterThanOrEqual(first.count, 8)
        XCTAssertEqual(first, DiagnosticsUploadPolicy.installId(defaults: defaults))
    }

    func testTriggersClassifyGlassesFailuresAndSessionChanges() {
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Connecting to glasses failed: domain=X code=1"), .connectionFailed)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Meta AI registration failed: denied"), .connectionFailed)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Creating glasses session failed: timeout"), .connectionFailed)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Glasses inputs attach failed: not supported"), .inputAttachFailed)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Device session state: Stopped"), .sessionStateChanged)
        XCTAssertNil(DiagnosticsUploadPolicy.trigger(for: "Glasses connected"))
        XCTAssertNil(DiagnosticsUploadPolicy.trigger(for: "Devices discovered: none"))
    }

    func testDisplayStopAndSendFailuresTriggerAnUpload() {
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Glasses display state: stopped"), .displayProblem)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Glasses display: send failed (HUD update): capability not active; state stopped"), .displayProblem)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Glasses display: recovery limit reached (display stopped); will retry on the next session start"), .displayProblem)
        XCTAssertNil(DiagnosticsUploadPolicy.trigger(for: "Glasses display state: started"))
        XCTAssertNil(DiagnosticsUploadPolicy.trigger(for: "Glasses display: HUD cleared for sleep"))
    }

    func testPayloadExcludesLocationAndIncludesState() {
        let defaults = freshDefaults()
        let diagnostics = PairingDiagnostics(defaults: defaults)
        diagnostics.log("Connecting to glasses failed near lat=40.7829, lon=-73.9654")
        diagnostics.update(registration: "Registered", connected: false, session: "Stopped")
        let uploader = DiagnosticsUploader(diagnostics: diagnostics, defaults: defaults)
        let payload = uploader.makePayload(reason: .connectionFailed, note: nil)
        XCTAssertEqual(payload.reason, "connection_failed")
        XCTAssertEqual(payload.sessionState, "Stopped")
        XCTAssertTrue(payload.glassesState.contains("Not connected"))
        XCTAssertFalse(payload.events.isEmpty)
        let encoded = String(data: try! JSONEncoder().encode(payload), encoding: .utf8)!
        XCTAssertFalse(encoded.contains("40.7829"))
        XCTAssertFalse(encoded.contains("73.9654"))
        XCTAssertEqual(payload.installId, DiagnosticsUploadPolicy.installId(defaults: defaults))
    }

    func testDeviceModelIsPopulated() {
        XCTAssertFalse(DiagnosticsUploadPolicy.deviceModel.isEmpty)
    }

    func testStreamingIntervalAndNewErrorTriggers() {
        XCTAssertEqual(DiagnosticsUploadPolicy.streamingInterval, 15)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Network error: GET /v1/courses failed: offline"), .error)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Audio session error: Speak setup failed"), .error)
        XCTAssertEqual(DiagnosticsUploadPolicy.trigger(for: "Voice error: recognition stopped"), .error)
    }

    func testOfflineQueuePersistsAndFlushes() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diag-queue-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let queueURL = dir.appendingPathComponent("queue.json")
        let queue = DiagnosticsOfflineQueue(fileURL: queueURL)
        let defaults = freshDefaults()
        let diagnostics = PairingDiagnostics(defaults: defaults)
        let uploader = DiagnosticsUploader(diagnostics: diagnostics, defaults: defaults, offlineQueue: queue)
        let payload = uploader.makePayload(reason: .manual, note: "offline test", crashReport: "Test crash breadcrumb")
        XCTAssertEqual(payload.crashReport, "Test crash breadcrumb")
        XCTAssertEqual(payload.checklist?.count, 7)

        queue.enqueue(payload)
        XCTAssertEqual(queue.load().count, 1)
        queue.replace(with: [])
        XCTAssertTrue(queue.load().isEmpty)
        try? FileManager.default.removeItem(at: dir)
    }

    func testGlassesStatusChecklistEvaluatesAllSevenItems() {
        let defaults = freshDefaults()
        let diagnostics = PairingDiagnostics(defaults: defaults)
        let items = GlassesStatusEvaluator.evaluate(
            diagnostics: diagnostics,
            glassesMode: .simulated,
            glassesConnected: true,
            supportsDisplay: true
        )
        XCTAssertEqual(items.count, 7)
        XCTAssertEqual(items.map(\.id), ["meta_ai", "connected", "session", "display", "inputs", "mic_speech", "location"])
        // In simulated mode, the first 5 glasses items should be green.
        XCTAssertTrue(items.prefix(5).allSatisfy(\.ok))
    }
}
