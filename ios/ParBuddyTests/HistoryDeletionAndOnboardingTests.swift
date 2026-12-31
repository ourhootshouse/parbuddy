import XCTest
@testable import ParBuddy

@MainActor
final class HistoryDeletionAndOnboardingTests: XCTestCase {
    private var directory: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        suiteName = "ParBuddyTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(GlassesHUDMode.off.rawValue, forKey: "parbuddy.glassesHUDMode")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        directory = nil
        super.tearDown()
    }

    private func makeCourse() -> CourseDetail {
        let course = CourseDetail(
            id: "demo",
            name: "Test",
            city: nil,
            location: LatLon(lat: 0, lon: 0),
            source: "demo",
            holeCount: 1,
            tees: [TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: [
                HoleGeometry(
                    number: 1, par: 4, yards: 380,
                    tee: LatLon(lat: 1, lon: 1),
                    green: GreenPoints(
                        front: LatLon(lat: 1.1, lon: 1),
                        center: LatLon(lat: 1.2, lon: 1),
                        back: LatLon(lat: 1.3, lon: 1)
                    )
                ),
            ]
        )
        return course
    }

    private func makeRound(_ store: RoundStore, name: String) throws -> GolfRound {
        let clipID = UUID()
        let original = "\(name)-\(clipID.uuidString).mov"
        let tracer = "tracer-\(clipID.uuidString).mp4"
        try Data("original".utf8).write(to: store.clipURL(fileName: original))
        try Data("tracer".utf8).write(to: store.clipURL(fileName: tracer))
        return GolfRound(
            id: UUID(),
            course: makeCourse(),
            teeId: "white",
            startedAt: Date(timeIntervalSince1970: 1_700_000_000),
            endedAt: Date(timeIntervalSince1970: 1_700_010_000),
            currentHole: 1,
            scores: [HoleScore(hole: 1, strokes: 4, putts: 2, fairway: .hit, gir: .hit)],
            clips: [ShotClip(id: clipID, hole: 1, createdAt: Date(timeIntervalSince1970: 1_700_000_100), fileName: original, tracerFileName: tracer)]
        )
    }

    private func exists(_ store: RoundStore, _ round: GolfRound) -> [Bool] {
        round.clips.flatMap { clip in
            [clip.fileName, clip.tracerFileName!].map {
                FileManager.default.fileExists(atPath: store.clipURL(fileName: $0).path)
            }
        }
    }

    func testDeleteSingleRoundRemovesMediaAndPersists() throws {
        let store = RoundStore(directory: directory)
        let first = try makeRound(store, name: "first")
        let second = try makeRound(store, name: "second")
        store.saveRounds([first, second])
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)

        XCTAssertTrue(session.deleteHistory(ids: [first.id]))
        XCTAssertEqual(session.history.map(\.id), [second.id])
        XCTAssertEqual(exists(store, first), [false, false])
        XCTAssertEqual(exists(store, second), [true, true])
        XCTAssertEqual(RoundStore(directory: directory).loadRounds().map(\.id), [second.id])
    }

    func testDeleteMultipleRoundsPreservesSharedAndActiveMedia() throws {
        let store = RoundStore(directory: directory)
        let first = try makeRound(store, name: "first")
        let second = try makeRound(store, name: "second")
        var third = try makeRound(store, name: "third")
        let active = try makeRound(store, name: "active")
        third.clips.append(first.clips[0])
        var sharedActive = second
        sharedActive.clips.append(active.clips[0])
        store.saveRounds([first, sharedActive, third])
        store.saveActiveRound(active)
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)

        XCTAssertTrue(session.deleteHistory(ids: [first.id, second.id]))
        XCTAssertEqual(session.history.map(\.id), [third.id])
        XCTAssertEqual(exists(store, first), [true, true])
        XCTAssertEqual(exists(store, second), [false, false])
        XCTAssertEqual(exists(store, active), [true, true])
        XCTAssertEqual(store.loadActiveRound()?.id, active.id)
    }

    func testDeleteAllHistoryKeepsActiveRound() throws {
        let store = RoundStore(directory: directory)
        let first = try makeRound(store, name: "first")
        var second = try makeRound(store, name: "second")
        // A tracer exported after the round finished may be missing from metadata.
        let unlinked = second
        second.clips[0].tracerFileName = nil
        let active = try makeRound(store, name: "active")
        store.saveRounds([first, second])
        store.saveActiveRound(active)
        let session = RoundSession(store: store, glasses: MockGlassesBridge(), defaults: defaults)

        XCTAssertTrue(session.deleteAllHistory())
        XCTAssertTrue(session.history.isEmpty)
        XCTAssertTrue(RoundStore(directory: directory).loadRounds().isEmpty)
        XCTAssertEqual(exists(store, first), [false, false])
        XCTAssertEqual(exists(store, unlinked), [false, false])
        XCTAssertEqual(exists(store, active), [true, true])
        XCTAssertEqual(session.round?.id, active.id)
        XCTAssertTrue(session.deleteAllHistory())

        // A late export must not recreate media for a deleted round.
        let clip = first.clips[0]
        let late = try XCTUnwrap(clip.tracerFileName)
        try Data("late tracer".utf8).write(to: store.clipURL(fileName: late))
        session.attachTracer(clip: clip, fileName: late)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.clipURL(fileName: late).path))
    }

    func testDeletionHandlesMissingMediaAndRejectsOutsidePaths() throws {
        let store = RoundStore(directory: directory)
        let missing = try makeRound(store, name: "missing")
        try FileManager.default.removeItem(at: store.clipURL(fileName: missing.clips[0].fileName))
        store.saveRounds([missing])
        XCTAssertTrue(try store.deleteHistory(ids: [UUID()]).map(\.id) == [missing.id])
        _ = try store.deleteHistory(ids: [missing.id])
        XCTAssertTrue(store.loadRounds().isEmpty)

        var unsafe = try makeRound(store, name: "unsafe")
        let outside = directory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: outside)
        unsafe.clips[0].fileName = "../keep.txt"
        store.saveRounds([unsafe])

        XCTAssertThrowsError(try store.deleteHistory(ids: [unsafe.id]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
        XCTAssertEqual(store.loadRounds().map(\.id), [unsafe.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.clipURL(fileName: unsafe.clips[0].tracerFileName!).path))
    }

    func testOnboardingPersistsDismissalAndCanReopen() {
        let first = OnboardingState(defaults: defaults)
        XCTAssertFalse(first.hasDismissed)
        XCTAssertFalse(first.isPresented)
        first.presentIfNeeded()
        XCTAssertTrue(first.isPresented)

        first.dismiss()
        XCTAssertFalse(first.isPresented)
        XCTAssertTrue(first.hasDismissed)

        let relaunched = OnboardingState(defaults: UserDefaults(suiteName: suiteName)!)
        relaunched.presentIfNeeded()
        XCTAssertFalse(relaunched.isPresented)

        relaunched.reopen()
        XCTAssertTrue(relaunched.isPresented)
        relaunched.dismiss()
        XCTAssertFalse(relaunched.isPresented)
        XCTAssertTrue(relaunched.hasDismissed)
    }
}
