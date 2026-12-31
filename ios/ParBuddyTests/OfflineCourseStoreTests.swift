import XCTest
@testable import ParBuddy

final class OfflineCourseStoreTests: XCTestCase {
    private var tempDir: URL!
    private var store: OfflineCourseStore!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ParBuddyOfflineTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        store = OfflineCourseStore(directory: tempDir)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    private func sampleCourse(id: String = "test-overpeck", name: String = "Overpeck Test") -> CourseDetail {
        CourseDetail(
            id: id,
            name: name,
            city: "Teaneck, NJ",
            location: LatLon(lat: 40.8732, lon: -74.0005),
            source: "osm",
            holeCount: 2,
            tees: [
                TeeSet(id: "blue", name: "Blue", rating: 71.4, slope: 126),
                TeeSet(id: "white", name: "White", rating: 69.8, slope: 121),
            ],
            holes: [
                HoleGeometry(
                    number: 1,
                    par: 4,
                    yards: 390,
                    tee: LatLon(lat: 40.8730, lon: -74.0010),
                    green: GreenPoints(
                        front: LatLon(lat: 40.8760, lon: -74.0010),
                        center: LatLon(lat: 40.8762, lon: -74.0010),
                        back: LatLon(lat: 40.8764, lon: -74.0010)
                    ),
                    teeBoxes: [
                        "blue": LatLon(lat: 40.8728, lon: -74.0010),
                        "white": LatLon(lat: 40.8730, lon: -74.0010),
                    ],
                    teeYards: ["blue": 412, "white": 390]
                ),
                HoleGeometry(
                    number: 2,
                    par: 3,
                    yards: 165,
                    tee: LatLon(lat: 40.8766, lon: -74.0008),
                    green: GreenPoints(
                        front: LatLon(lat: 40.8780, lon: -74.0008),
                        center: LatLon(lat: 40.8781, lon: -74.0008),
                        back: LatLon(lat: 40.8782, lon: -74.0008)
                    ),
                    teeBoxes: nil,
                    teeYards: ["blue": 182, "white": 165]
                ),
            ]
        )
    }

    func testSaveLoadAndPreservesHoleGeometryAndTees() throws {
        let course = sampleCourse()
        let record = try store.save(course)

        XCTAssertTrue(store.isDownloaded(id: course.id))
        XCTAssertGreaterThan(record.sizeBytes, 0)
        XCTAssertEqual(store.totalSizeBytes(), record.sizeBytes)

        let loaded = try XCTUnwrap(store.load(id: course.id))
        XCTAssertEqual(loaded, course)
        XCTAssertEqual(loaded.holes.first?.teeYards?["blue"], 412)
        XCTAssertEqual(loaded.holes.first?.green.front, course.holes.first?.green.front)
    }

    func testListSummariesFilterAndDelete() throws {
        let c1 = sampleCourse(id: "course-a", name: "Bethpage Black")
        let c2 = sampleCourse(id: "course-b", name: "Van Cortlandt")
        try store.save(c1, downloadedAt: Date(timeIntervalSince1970: 1000))
        try store.save(c2, downloadedAt: Date(timeIntervalSince1970: 2000))

        let records = store.listRecords()
        XCTAssertEqual(records.map(\.id), ["course-b", "course-a"])

        let filtered = store.listSummaries(matching: "bethpage")
        XCTAssertEqual(filtered.map(\.id), ["course-a"])

        try store.delete(id: "course-a")
        XCTAssertFalse(store.isDownloaded(id: "course-a"))
        XCTAssertTrue(store.isDownloaded(id: "course-b"))

        try store.deleteAll()
        XCTAssertTrue(store.listRecords().isEmpty)
        XCTAssertEqual(store.totalSizeBytes(), 0)
    }

    func testCourseAPIFallsBackToOfflineStoreWhenNetworkFails() async throws {
        let course = sampleCourse(id: "offline-only-course", name: "No Signal Pines")
        try store.save(course)

        // Unreachable local URL forces network error so CourseAPI must return cached offline course.
        let api = CourseAPI(baseURL: URL(string: "http://127.0.0.1:1")!, offlineStore: store)
        let loaded = try await api.course(id: "offline-only-course")
        XCTAssertEqual(loaded, course)
    }
}
