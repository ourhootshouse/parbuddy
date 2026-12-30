import XCTest
@testable import ParBuddy

final class Build4Tests: XCTestCase {
    func testHUDPreviewModeDefaultsToThroughTheLens() {
        XCTAssertEqual(HUDPreviewMode.default, .throughTheLens)
        XCTAssertEqual(HUDPreviewMode.throughTheLens.title, "Through the Lens")
        XCTAssertEqual(HUDPreviewMode.rawOptical.title, "Raw Optical")
        XCTAssertEqual(HUDPreviewMode.allCases, [.throughTheLens, .rawOptical])
    }

    @MainActor
    func testHUDPreviewControlsWorkIndependentlyOfPreviewMode() {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)

        XCTAssertEqual(session.hudPreviewMode, .throughTheLens)
        session.hudPreviewMode = .rawOptical
        XCTAssertEqual(session.hudPreviewMode, .rawOptical)

        session.cyclePreviewHole()
        XCTAssertEqual(session.previewHole, 8)
        XCTAssertFalse(session.previewSnapshot.sleeping)
        session.previewScorePrompt()
        XCTAssertEqual(session.previewSnapshot.scorePromptStrokes, 4)
        session.togglePreviewSleep()
        XCTAssertTrue(session.previewSnapshot.sleeping)
        session.togglePreviewSleep()
        XCTAssertFalse(session.previewSnapshot.sleeping)

        session.hudPreviewMode = .throughTheLens
        session.cyclePreviewHole()
        XCTAssertEqual(session.previewHole, 9)
        XCTAssertEqual(session.hudPreviewMode, .throughTheLens)
    }

    func testShotCapturePolicyNeverAutoGeneratesSyntheticClipForRealSources() {
        XCTAssertFalse(ShotCapturePolicy.shouldAutoGenerateSyntheticClip(source: .iPhoneCamera))
        XCTAssertFalse(ShotCapturePolicy.shouldAutoGenerateSyntheticClip(source: .photosLibrary))
        XCTAssertFalse(ShotCapturePolicy.shouldAutoGenerateSyntheticClip(source: .metaGlasses))
        XCTAssertTrue(ShotCapturePolicy.shouldAutoGenerateSyntheticClip(source: .simulatorDemo))
        XCTAssertFalse(ShotCapturePolicy.showsMetaGlassesCamera(mode: .simulated, glassesConnected: true))
        XCTAssertFalse(ShotCapturePolicy.showsMetaGlassesCamera(mode: .off, glassesConnected: true))
        XCTAssertFalse(ShotCapturePolicy.showsMetaGlassesCamera(mode: .live, glassesConnected: false))
        XCTAssertTrue(ShotCapturePolicy.showsMetaGlassesCamera(mode: .live, glassesConnected: true))
        XCTAssertTrue(ShotCapturePolicy.showsSimulatorDemoClip(isSimulator: true))
        XCTAssertFalse(ShotCapturePolicy.showsSimulatorDemoClip(isSimulator: false))
    }

    @MainActor
    func testSimulatedClipButtonDoesNotOfferGlassesCamera() {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)
        XCTAssertEqual(session.glassesMode, .simulated)
        XCTAssertFalse(session.canRecordWithGlassesCamera)
    }

    func testImportedSwingVideoCopiesIntoRoundClipsFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = RoundStore(directory: dir)
        let source = dir.appendingPathComponent("camera-roll-swing.mov")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("fake-mov-bytes".utf8).write(to: source)

        let fileName = ShotClipImport.destinationFileName(hole: 4, source: source, id: UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!)
        XCTAssertTrue(fileName.hasPrefix("h4-"))
        XCTAssertTrue(fileName.hasSuffix(".mov"))
        let destination = store.clipURL(fileName: fileName)
        try ShotClipImport.copyVideo(from: source, to: destination)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        XCTAssertEqual(try Data(contentsOf: destination), Data("fake-mov-bytes".utf8))
        XCTAssertEqual(ShotClipImport.preferredExtension(for: URL(fileURLWithPath: "/tmp/swing.MP4")), "mp4")
    }

    @MainActor
    func testIngestShotVideoAttachesClipWithoutSyntheticFallback() throws {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)
        session.startRound(course: sampleCourse(), setup: RoundSetup(teeId: "white"))

        let source = FileManager.default.temporaryDirectory.appendingPathComponent("real-swing-\(UUID().uuidString).mp4")
        try Data("real-iphone-swing".utf8).write(to: source)
        let clip = try session.ingestShotVideo(from: source, sourceKind: .iPhoneCamera)
        XCTAssertEqual(session.round?.clips.first?.id, clip.id)
        XCTAssertEqual(clip.hole, 1)
        let saved = store.clipURL(fileName: clip.fileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertEqual(try Data(contentsOf: saved), Data("real-iphone-swing".utf8))
        session.finishRound()
    }

    @MainActor
    func testGlassesRecordingRefusesWhenHardwareIsNotConnected() async {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)
        session.startRound(course: sampleCourse(), setup: RoundSetup(teeId: "white"))
        let clip = await session.recordGlassesShotClip()
        XCTAssertNil(clip)
        XCTAssertTrue(session.round?.clips.isEmpty ?? false)
        XCTAssertNotNil(session.lastError)
        session.finishRound()
    }

    func testBroadcastTracerTapersAndManualHandlesBuildArc() {
        let tee = ShotTracerMath.tracerStrokeWidth(t: 0, base: 8)
        let mid = ShotTracerMath.tracerStrokeWidth(t: 0.5, base: 8)
        let land = ShotTracerMath.tracerStrokeWidth(t: 1, base: 8)
        XCTAssertGreaterThan(tee, mid)
        XCTAssertGreaterThan(mid, land)
        XCTAssertEqual(ShotTracerMath.landingPulse(progress: 0.2), 0)
        XCTAssertGreaterThan(ShotTracerMath.landingPulse(progress: 1), 0)

        let handles = ShotTracerMath.normalizedHandles(
            start: TracePoint(x: -0.2, y: 1.4, t: 0),
            apex: TracePoint(x: 0.5, y: 0.22, t: 0.5),
            land: TracePoint(x: 0.91, y: 0.77, t: 1)
        )
        XCTAssertEqual(handles.0.x, 0.02, accuracy: 0.0001)
        XCTAssertEqual(handles.0.y, 0.98, accuracy: 0.0001)
        let arc = ShotTracerMath.arcFromManualSeeds(launch: handles.0, apex: handles.1, landing: handles.2)
        XCTAssertEqual(arc.start.x, handles.0.x)
        XCTAssertEqual(arc.apex.y, 0.22, accuracy: 0.0001)
        XCTAssertEqual(arc.end.x, handles.2.x)
        let midPoint = ShotTracerMath.point(on: arc, t: 0.5)
        XCTAssertGreaterThan(midPoint.x, arc.start.x)
        XCTAssertLessThan(midPoint.x, arc.end.x)
    }

    func testPrivacyUsageStringsMatchBuild4CaptureFlow() throws {
        let plistURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ParBuddy/Info.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["NSCameraUsageDescription"] as? String, "ParBuddy uses the camera to record golf swings for Shot Tracer videos.")
        XCTAssertEqual(plist["NSPhotoLibraryUsageDescription"] as? String, "ParBuddy uses your photo library so you can import golf swing videos for Shot Tracer.")
        XCTAssertEqual(plist["NSPhotoLibraryAddUsageDescription"] as? String, "ParBuddy saves shot clips and tracer videos to Photos when you tap Save.")
        XCTAssertNotNil(plist["NSSpeechRecognitionUsageDescription"])
        XCTAssertNotNil(plist["UILaunchScreen"])
        let modes = try XCTUnwrap(plist["UIBackgroundModes"] as? [String])
        XCTAssertFalse(modes.contains("processing"))
    }

    private func sampleCourse() -> CourseDetail {
        CourseDetail(
            id: "demo-overpeck",
            name: "Overpeck Golf Course",
            city: "Teaneck, NJ",
            location: LatLon(lat: 40.88, lon: -73.99),
            source: "demo",
            holeCount: 1,
            tees: [TeeSet(id: "white", name: "White", rating: 70.7, slope: 121)],
            holes: [
                HoleGeometry(
                    number: 1, par: 4, yards: 380,
                    tee: LatLon(lat: 40.88, lon: -73.99),
                    green: GreenPoints(
                        front: LatLon(lat: 40.881, lon: -73.99),
                        center: LatLon(lat: 40.8812, lon: -73.99),
                        back: LatLon(lat: 40.8814, lon: -73.99)
                    )
                ),
            ]
        )
    }
}
