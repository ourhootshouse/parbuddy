import XCTest
@testable import ParBuddy

final class Build3Tests: XCTestCase {
    func testInstantBundledSearchFiltersOnEveryKeystroke() {
        let catalog = [
            CourseSummary(id: "demo-overpeck", name: "Overpeck Golf Course", city: "Teaneck, NJ", location: LatLon(lat: 40.88, lon: -73.99), source: "demo", holeCount: 18),
            CourseSummary(id: "demo-mosholu", name: "Mosholu Golf Course", city: "Bronx, NY", location: LatLon(lat: 40.89, lon: -73.88), source: "demo", holeCount: 18),
            CourseSummary(id: "demo-van-cortlandt", name: "Van Cortlandt Park Golf Course", city: "Bronx, NY", location: LatLon(lat: 40.90, lon: -73.89), source: "demo", holeCount: 18),
            CourseSummary(id: "demo-pebble-beach", name: "Pebble Beach Golf Links", city: "Pebble Beach, CA", location: LatLon(lat: 36.57, lon: -121.95), source: "demo", holeCount: 18),
        ]

        XCTAssertEqual(CourseSearch.filter(catalog, query: "").count, 4)
        XCTAssertEqual(CourseSearch.filter(catalog, query: "O").map(\.id), ["demo-overpeck"])
        XCTAssertEqual(CourseSearch.filter(catalog, query: "ov").map(\.id), ["demo-overpeck"])
        XCTAssertEqual(CourseSearch.filter(catalog, query: "Overpeck").map(\.id), ["demo-overpeck"])
        XCTAssertEqual(Set(CourseSearch.filter(catalog, query: "Bronx").map(\.id)), ["demo-mosholu", "demo-van-cortlandt"])
        XCTAssertTrue(CourseSearch.filter(catalog, query: "zzzz-no-match").isEmpty)
        XCTAssertEqual(CourseSearch.emptyHint, "No courses matched — try Overpeck, Mosholu, or Van Cortlandt")
    }

    func testBundledSearchKeepsLocalMatchesWhenRemoteIsEmpty() {
        let bundled = [
            CourseSummary(id: "demo-overpeck", name: "Overpeck Golf Course", city: "Teaneck, NJ", location: LatLon(lat: 40.88, lon: -73.99), source: "demo", holeCount: 18),
        ]
        let visible = CourseSearch.visibleResults(bundled: bundled, remote: [], query: "Over")
        XCTAssertEqual(visible.map(\.id), ["demo-overpeck"])
    }

    func testCourseAPIBundledCatalogContainsLocalNYCNJCourses() {
        let api = CourseAPI()
        let all = api.bundledSummaries(matching: "")
        XCTAssertGreaterThanOrEqual(all.count, 6)
        XCTAssertEqual(api.bundledSummaries(matching: "Overpeck").map(\.id), ["demo-overpeck"])
        XCTAssertEqual(api.bundledSummaries(matching: "Mosholu").map(\.id), ["demo-mosholu"])
        XCTAssertEqual(api.bundledSummaries(matching: "Van Cortlandt").map(\.id), ["demo-van-cortlandt"])
        XCTAssertTrue(api.bundledSummaries(matching: "no-such-course").isEmpty)
        XCTAssertNotNil(api.bundledCourse(id: CourseSearch.featuredCourseId))
    }

    @MainActor
    func testCourseSearchControllerFiltersImmediatelyWithoutWaitingForRemote() {
        let controller = CourseSearchController(api: CourseAPI())
        XCTAssertFalse(controller.results.isEmpty)
        controller.queryChanged("Overpeck")
        XCTAssertEqual(controller.results.map(\.id), ["demo-overpeck"])
        XCTAssertFalse(controller.showEmptyState)
        controller.queryChanged("zzzz-no-match")
        XCTAssertTrue(controller.results.isEmpty)
        XCTAssertTrue(controller.showEmptyState)
        controller.queryChanged("")
        XCTAssertGreaterThanOrEqual(controller.results.count, 6)
    }

    @MainActor
    func testSimulatedGlassesModeStateAndPairingConfirmation() async {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let mock = MockGlassesBridge()
        let session = RoundSession(store: store, glasses: mock, defaults: defaults)

        XCTAssertEqual(session.glassesMode, .simulated)
        XCTAssertEqual(session.glassesConnectionState, .simulated)
        XCTAssertTrue(session.hudPreviewVisible)

        session.setGlassesMode(.off)
        XCTAssertEqual(session.glassesMode, .off)
        XCTAssertEqual(session.glassesConnectionState, .offline)
        XCTAssertFalse(session.hudPreviewVisible)
        XCTAssertEqual(defaults.string(forKey: "parbuddy.glassesHUDMode"), "off")

        session.toggleSimulatedGlasses()
        XCTAssertEqual(session.glassesMode, .simulated)
        XCTAssertEqual(session.glassesConnectionState, .simulated)

        session.requestPairing()
        XCTAssertTrue(session.showPairingConfirmation)
        session.useSimulatedGlassesInstead()
        XCTAssertFalse(session.showPairingConfirmation)
        XCTAssertEqual(session.glassesMode, .simulated)

        session.cyclePreviewHole()
        XCTAssertEqual(session.previewHole, 8)
        session.previewScorePrompt()
        XCTAssertEqual(session.previewSnapshot.scorePromptStrokes, 4)
        session.togglePreviewSleep()
        XCTAssertTrue(session.previewSnapshot.sleeping)
        session.togglePreviewSleep()
        XCTAssertFalse(session.hudSleeping)
    }

    @MainActor
    func testStartRoundHonorsSimulatedGlassesAndVoiceSettings() {
        let defaults = UserDefaults(suiteName: "parbuddy.tests.\(UUID().uuidString)")!
        let store = RoundStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)
        session.startRound(
            course: sampleCourse(),
            setup: RoundSetup(
                teeId: "white",
                settings: RoundSettings(
                    glassesHUDMode: .simulated,
                    voiceYardageAnnouncements: false
                )
            )
        )
        XCTAssertEqual(session.round?.resolvedSettings.glassesHUDMode, .simulated)
        XCTAssertEqual(session.glassesMode, .simulated)
        XCTAssertFalse(session.voiceAnnouncementsEnabled)
        XCTAssertEqual(session.previewSnapshot.hole, 1)
        session.finishRound()
    }

    func testRoundSettingsDecodeLegacyPayloadWithoutNewKeys() throws {
        let json = """
        {"trackPutts":true,"trackFIR":false,"trackGIR":true,"trackPenalties":false,"distanceUnit":"meters","keepScreenOn":false}
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(RoundSettings.self, from: json)
        XCTAssertEqual(settings.distanceUnit, .meters)
        XCTAssertFalse(settings.keepScreenOn)
        XCTAssertFalse(settings.trackFIR)
        XCTAssertEqual(settings.glassesHUDMode, .simulated)
        XCTAssertTrue(settings.voiceYardageAnnouncements)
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
