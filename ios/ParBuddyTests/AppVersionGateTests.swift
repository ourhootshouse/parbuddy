import Foundation
import XCTest
@testable import ParBuddy

private final class GateTestURLProtocol: URLProtocol {
    static let lock = NSLock()
    static var reasons: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var data = request.httpBody
        if data == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                collected.append(buffer, count: n)
            }
            data = collected
        }
        if let data,
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let reason = object["reason"] as? String {
            Self.lock.lock()
            Self.reasons.append(reason)
            Self.lock.unlock()
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"reportId":"TEST01"}"#.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func reset() {
        lock.lock(); reasons = []; lock.unlock()
    }

    static func captured() -> [String] {
        lock.lock(); defer { lock.unlock() }
        return reasons
    }
}

private final class GateTestFetch {
    var data = Data(#"{"min_build":35,"testflight_url":"https://testflight.apple.com"}"#.utf8)
    var status = 200
    var offline = false
}

@MainActor
final class AppVersionGateTests: XCTestCase {
    func testOnlyBuildsBelowMinimumRequireUpdate() {
        XCTAssertTrue(AppVersionPolicy.requiresUpdate(currentBuild: "34", minBuild: 35))
        XCTAssertTrue(AppVersionPolicy.requiresUpdate(currentBuild: "9", minBuild: 10))
        XCTAssertFalse(AppVersionPolicy.requiresUpdate(currentBuild: "35", minBuild: 35))
        XCTAssertFalse(AppVersionPolicy.requiresUpdate(currentBuild: "36", minBuild: 35))
        XCTAssertFalse(AppVersionPolicy.requiresUpdate(currentBuild: "34", minBuild: 0))
        XCTAssertFalse(AppVersionPolicy.requiresUpdate(currentBuild: "unknown", minBuild: 35))
    }

    func testGateBlocksOldBuildAndUnblocksOnCurrentBuild() async {
        let fetch = GateTestFetch()
        let old = AppVersionGate(currentBuild: "34", presentsWindow: false) { (fetch.data, fetch.status) }
        await old.check()
        XCTAssertEqual(old.requiredConfig?.min_build, 35)

        let current = AppVersionGate(currentBuild: "35", presentsWindow: false) { (fetch.data, fetch.status) }
        await current.check()
        XCTAssertNil(current.requiredConfig)

        fetch.data = Data(#"{"min_build":0}"#.utf8)
        await old.check()
        XCTAssertNil(old.requiredConfig)
    }

    func testFailedOfflineAndInvalidChecksNeverBlock() async {
        let fetch = GateTestFetch()
        let valid = fetch.data
        let gate = AppVersionGate(currentBuild: "34", presentsWindow: false) {
            if fetch.offline { throw URLError(.notConnectedToInternet) }
            return (fetch.data, fetch.status)
        }

        await gate.check()
        XCTAssertNotNil(gate.requiredConfig)

        fetch.offline = true
        await gate.check()
        XCTAssertNil(gate.requiredConfig)

        fetch.offline = false
        fetch.status = 503
        await gate.check()
        XCTAssertNil(gate.requiredConfig)

        fetch.status = 200
        fetch.data = Data("not json".utf8)
        await gate.check()
        XCTAssertNil(gate.requiredConfig)

        fetch.data = valid
        await gate.check()
        XCTAssertNotNil(gate.requiredConfig)
    }

    func testTestFlightOpensAppAndFallsBackToWeb() {
        var opened: [String] = []
        AppVersionPolicy.openTestFlight(nil) { url, completion in
            opened.append(url.absoluteString)
            completion(url.scheme == "https")
        }
        XCTAssertEqual(opened, ["itms-beta://", "https://testflight.apple.com"])

        opened = []
        let invite = AppVersionConfig(min_build: 35, testflight_url: "https://testflight.apple.com/join/example", testflight_app_url: nil)
        AppVersionPolicy.openTestFlight(invite) { url, completion in
            opened.append(url.absoluteString)
            completion(true)
        }
        XCTAssertEqual(opened, ["itms-beta://"])
        XCTAssertEqual(AppVersionPolicy.webURL(for: invite).absoluteString, "https://testflight.apple.com/join/example")

        let invalid = AppVersionConfig(min_build: 35, testflight_url: "https://example.com", testflight_app_url: "other://")
        XCTAssertEqual(AppVersionPolicy.appURL(for: invalid), AppVersionPolicy.defaultAppURL)
        XCTAssertEqual(AppVersionPolicy.webURL(for: invalid), AppVersionPolicy.defaultWebURL)
    }

    private func makeUploader(mode: String?) -> (DiagnosticsUploader, PairingDiagnostics, DiagnosticsOfflineQueue) {
        let suite = "AppVersionGateTests.(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        if let mode { defaults.set(mode, forKey: "parbuddy.glassesHUDMode") }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let queue = DiagnosticsOfflineQueue(fileURL: dir.appendingPathComponent("queue.json"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [GateTestURLProtocol.self]
        let diagnostics = PairingDiagnostics(defaults: defaults)
        let uploader = DiagnosticsUploader(
            diagnostics: diagnostics,
            defaults: defaults,
            baseURL: URL(string: "https://parbuddy.test")!,
            session: URLSession(configuration: config),
            offlineQueue: queue
        )
        return (uploader, diagnostics, queue)
    }

    func testSimulatedModeDoesNotUploadAutomaticInputFailuresButAllowsManualLogs() async throws {
        GateTestURLProtocol.reset()
        let (uploader, diagnostics, _) = makeUploader(mode: "simulated")
        uploader.start()
        diagnostics.log("Glasses inputs attach failed: not supported")
        try await Task.sleep(nanoseconds: 1_600_000_000)
        XCTAssertFalse(GateTestURLProtocol.captured().contains("input_attach_failed"))

        let manual = await uploader.sendNow(note: "test manual")
        guard case .success = manual else { return XCTFail("Manual diagnostics should still send") }
        XCTAssertEqual(GateTestURLProtocol.captured(), ["manual"])
    }

    func testLiveModeStillUploadsAutomaticInputFailures() async throws {
        GateTestURLProtocol.reset()
        let (uploader, diagnostics, _) = makeUploader(mode: "live")
        uploader.start()
        diagnostics.log("Glasses inputs attach failed: not supported")
        for _ in 0..<30 {
            if GateTestURLProtocol.captured().contains("input_attach_failed") { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertEqual(GateTestURLProtocol.captured(), ["input_attach_failed"])
    }

    func testQueuedSimulatedInputFailuresAreDropped() async {
        GateTestURLProtocol.reset()
        let (uploader, _, queue) = makeUploader(mode: "simulated")
        queue.enqueue(uploader.makePayload(reason: .inputAttachFailed, note: nil))
        let live = makeUploader(mode: "live").0
        queue.enqueue(live.makePayload(reason: .connectionFailed, note: nil))
        await uploader.flushOfflineQueue()
        XCTAssertEqual(GateTestURLProtocol.captured(), ["connectionFailed"].map { _ in "connection_failed" })
        XCTAssertTrue(queue.load().isEmpty)
    }

    func testDefaultSimulatedModeAndAudioInputDoNotTriggerFalseInputReports() {
        let (uploader, _, _) = makeUploader(mode: nil)
        XCTAssertEqual(uploader.makePayload(reason: .inputAttachFailed, note: nil).glassesMode, "simulated")
        XCTAssertTrue(DiagnosticsUploadPolicy.suppressesAutomaticUpload(.inputAttachFailed, glassesMode: .simulated))
        XCTAssertFalse(DiagnosticsUploadPolicy.suppressesAutomaticUpload(.inputAttachFailed, glassesMode: .live))
        XCTAssertFalse(DiagnosticsUploadPolicy.suppressesAutomaticUpload(.manual, glassesMode: .simulated))
        XCTAssertFalse(DiagnosticsUploadPolicy.suppressesAutomaticUpload(.connectionFailed, glassesMode: .simulated))
        XCTAssertNil(DiagnosticsUploadPolicy.trigger(for: #"Voice recognizer state: standbyWakeWord -> unavailable("No audio input") (in=MicrophoneBuiltIn, out=Speaker)"#))
    }
}
