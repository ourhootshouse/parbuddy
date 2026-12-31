import XCTest
import MWDATInputs
@testable import ParBuddy

final class GlassesInputMappingTests: XCTestCase {
    private func action(_ input: GlassesInput) -> GlassesInputAction {
        var mapper = GlassesInputMapper()
        return mapper.action(for: input)
    }

    func testSwipeUpAndDownNudgeScore() {
        XCTAssertEqual(action(.nav(.up, .captouch)), .scoreNudge(1))
        XCTAssertEqual(action(.nav(.down, .captouch)), .scoreNudge(-1))
        XCTAssertEqual(action(.nav(.up, .neuralBand)), .scoreNudge(1))
    }

    func testSwipeRightAndLeftChangeHoles() {
        XCTAssertEqual(action(.nav(.right, .captouch)), .holeStep(1))
        XCTAssertEqual(action(.nav(.left, .captouch)), .holeStep(-1))
        XCTAssertEqual(action(.nav(.right, .neuralBand)), .holeStep(1))
        XCTAssertEqual(action(.nav(.left, .neuralBand)), .holeStep(-1))
    }

    func testTapPinchAndActionButton() {
        XCTAssertEqual(action(.select(.captouch)), .scoreConfirm)
        XCTAssertEqual(action(.select(.neuralBand)), .scoreConfirm)
        XCTAssertEqual(action(.button(.action, .actionButton)), .scorePrompt)
    }

    func testCaptureButtonGestures() {
        XCTAssertEqual(action(.capture(.hold, .captureButton)), .voice)
        XCTAssertEqual(action(.capture(.doublePress, .captureButton)), .voice)
        XCTAssertEqual(action(.capture(.shortPress, .captureButton)), .captureClip)
    }

    func testBackIsIgnored() {
        XCTAssertEqual(action(.back(.captouch)), .none)
    }

    func testSDKEventsConvertToGlassesInputs() {
        XCTAssertEqual(GlassesInput(.nav(direction: .right, source: .captouch, timestampMs: 1)), .nav(.right, .captouch))
        XCTAssertEqual(GlassesInput(.select(source: .neuralBand, timestampMs: 2)), .select(.neuralBand))
        XCTAssertEqual(GlassesInput(.button(.action, source: .actionButton, timestampMs: 3)), .button(.action, .actionButton))
        XCTAssertEqual(GlassesInput(.capture(.hold, source: .captureButton, timestampMs: 4)), .capture(.hold, .captureButton))
        XCTAssertEqual(GlassesInput(.drag(action: .move, x: 1, y: 2, dx: 3, dy: 4, source: .neuralBandDrag, timestampMs: 5)),
                       .drag(.move, dx: 3, dy: 4, .neuralBandDrag))
    }

    func testDragResolvesToSwipeOnLift() {
        var mapper = GlassesInputMapper()
        XCTAssertEqual(mapper.action(for: .drag(.down, dx: 0, dy: 0, .neuralBandDrag)), .none)
        XCTAssertEqual(mapper.action(for: .drag(.move, dx: 30, dy: 2, .neuralBandDrag)), .none)
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: 10, dy: 0, .neuralBandDrag)), .holeStep(1))

        XCTAssertEqual(mapper.action(for: .drag(.down, dx: 0, dy: 0, .neuralBandDrag)), .none)
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: -40, dy: 3, .neuralBandDrag)), .holeStep(-1))

        XCTAssertEqual(mapper.action(for: .drag(.down, dx: 0, dy: 0, .neuralBandDrag)), .none)
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: 1, dy: -50, .neuralBandDrag)), .scoreNudge(1))

        XCTAssertEqual(mapper.action(for: .drag(.down, dx: 0, dy: 0, .neuralBandDrag)), .none)
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: 1, dy: 50, .neuralBandDrag)), .scoreNudge(-1))
    }

    func testSmallDragIsNotASwipe() {
        var mapper = GlassesInputMapper()
        _ = mapper.action(for: .drag(.down, dx: 0, dy: 0, .neuralBandDrag))
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: 5, dy: -4, .neuralBandDrag)), .none)
        // A lift without a preceding down is ignored.
        XCTAssertEqual(mapper.action(for: .drag(.up, dx: 80, dy: 0, .neuralBandDrag)), .none)
    }

    func testActionLogDescriptions() {
        XCTAssertEqual(GlassesInputAction.holeStep(1).logDescription, "next hole")
        XCTAssertEqual(GlassesInputAction.holeStep(-1).logDescription, "previous hole")
        XCTAssertEqual(GlassesInput(.nav(direction: .left, source: .captouch, timestampMs: 0)).logDescription, "nav left from captouch")
    }

    @MainActor
    func testDiagnosticsReportShowsInputsStatus() {
        let diagnostics = PairingDiagnostics()
        diagnostics.setInputsStatus("Failed: Input permission not granted")
        XCTAssertTrue(diagnostics.report.contains("Glasses inputs: Failed: Input permission not granted"))
    }
}
