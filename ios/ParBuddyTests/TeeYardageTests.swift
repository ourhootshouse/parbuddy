import XCTest
@testable import ParBuddy

final class TeeYardageTests: XCTestCase {
    private struct BundleFile: Decodable {
        var courses: [CourseDetail]
    }

    private func bundledCourses() throws -> [CourseDetail] {
        let bundle = Bundle(for: TeeYardageTests.self)
        let url = try XCTUnwrap(
            Bundle.main.url(forResource: "demo-courses", withExtension: "json")
                ?? bundle.url(forResource: "demo-courses", withExtension: "json")
        )
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(BundleFile.self, from: data).courses
    }

    private func course(_ id: String) throws -> CourseDetail {
        let found = try XCTUnwrap(bundledCourses().first(where: { $0.id == id }))
        return found.normalizedTees()
    }

    /// Expected totals from published scorecards:
    /// Pebble Beach: GolfPass https://www.golfpass.com/courses/15191-pebble-beach-golf-linkstm/scorecard-and-layout
    /// Bethpage Black: https://en.wikipedia.org/wiki/Bethpage_Black_Course
    /// Dyker Beach: https://thegrint.com/golf-courses/us/new-york/dyker-beach-golf-course/dyker-beach-golf-course
    func testPebbleBeachTeesHaveTheirOwnTotals() throws {
        let pebble = try course("demo-pebble-beach")
        let expected: [(String, Int, Double, Int)] = [
            ("blue", 6802, 74.9, 144),
            ("gold", 6472, 73.4, 137),
            ("white", 6083, 71.7, 135),
            ("green", 5547, 68.7, 126),
            ("red", 5125, 67.3, 124),
        ]
        XCTAssertEqual(pebble.tees.map(\.id), expected.map(\.0))
        for (id, total, rating, slope) in expected {
            XCTAssertEqual(pebble.totalYards(teeId: id), total, id)
            let tee = try XCTUnwrap(pebble.tees.first(where: { $0.id == id }))
            XCTAssertEqual(tee.rating, rating, id)
            XCTAssertEqual(tee.slope, slope, id)
            let teed = pebble.applying(teeId: id)
            XCTAssertEqual(teed.holes.compactMap(\.yards).reduce(0, +), total, "per-hole yardages for \(id)")
        }
        XCTAssertEqual(Set(expected.map { pebble.totalYards(teeId: $0.0) }).count, expected.count)
        XCTAssertEqual(pebble.holes[0].teeYards?["blue"], 378)
        XCTAssertEqual(pebble.holes[17].teeYards?["red"], 454)
    }

    func testBethpageAndDykerTeesHaveTheirOwnTotals() throws {
        let bethpage = try course("demo-bethpage-black")
        XCTAssertEqual(bethpage.tees.map(\.id), ["blue", "white", "red"])
        XCTAssertEqual(bethpage.totalYards(teeId: "blue"), 7468)
        XCTAssertEqual(bethpage.totalYards(teeId: "white"), 6684)
        XCTAssertEqual(bethpage.totalYards(teeId: "red"), 6223)
        XCTAssertEqual(bethpage.totalPar, 71)

        let dyker = try course("demo-dyker-beach")
        XCTAssertEqual(dyker.tees.map(\.id), ["blue", "white", "red"])
        XCTAssertEqual(dyker.totalYards(teeId: "blue"), 6438)
        XCTAssertEqual(dyker.totalYards(teeId: "white"), 6176)
        XCTAssertEqual(dyker.totalYards(teeId: "red"), 5366)
        XCTAssertEqual(dyker.totalPar, 71)
    }

    func testEveryBundledCourseHasDistinctTeeTotalsAndPerHoleYardages() throws {
        for course in try bundledCourses().map({ $0.normalizedTees() }) {
            var totals: [Int] = []
            for tee in course.tees {
                let total = course.totalYards(teeId: tee.id)
                XCTAssertGreaterThan(total, 0, "\(course.id) \(tee.id)")
                totals.append(total)
                if course.tees.count > 1 {
                    for hole in course.holes {
                        XCTAssertNotNil(hole.teeYards?[tee.id], "\(course.id) hole \(hole.number) missing \(tee.id)")
                    }
                }
            }
            XCTAssertEqual(Set(totals).count, totals.count, "\(course.id) has duplicate tee totals: \(totals)")
        }
    }

    func testCourseWithoutPerTeeDataCollapsesToSingleCourseTee() throws {
        let holes = (1...18).map { n in
            HoleGeometry(
                number: n,
                par: 4,
                yards: 400,
                tee: LatLon(lat: 40.0, lon: -74.0),
                green: GreenPoints(
                    front: LatLon(lat: 40.003, lon: -74.0),
                    center: LatLon(lat: 40.0031, lon: -74.0),
                    back: LatLon(lat: 40.0032, lon: -74.0)
                )
            )
        }
        let course = CourseDetail(
            id: "osm:way:1",
            name: "Old OSM Course",
            city: nil,
            location: LatLon(lat: 40, lon: -74),
            source: "osm",
            holeCount: 18,
            tees: [TeeSet(id: "blue", name: "Blue", rating: nil, slope: nil), TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: holes
        )
        let normalized = course.normalizedTees()
        XCTAssertEqual(normalized.tees.map(\.id), [CourseDetail.courseTeeId])
        XCTAssertEqual(normalized.tees.first?.name, "Course")
        XCTAssertEqual(normalized.totalYards(teeId: CourseDetail.courseTeeId), 7200)
    }

    func testCourseWithoutAnyYardageUsesMappedDistance() {
        let hole = HoleGeometry(
            number: 1,
            par: 4,
            yards: nil,
            tee: LatLon(lat: 40.0, lon: -74.0),
            green: GreenPoints(
                front: LatLon(lat: 40.003, lon: -74.0),
                center: LatLon(lat: 40.0031, lon: -74.0),
                back: LatLon(lat: 40.0032, lon: -74.0)
            )
        )
        let course = CourseDetail(
            id: "osm:way:2",
            name: "Mapped",
            city: nil,
            location: LatLon(lat: 40, lon: -74),
            source: "osm",
            holeCount: 9,
            tees: [TeeSet(id: "blue", name: "Blue", rating: nil, slope: nil), TeeSet(id: "white", name: "White", rating: nil, slope: nil)],
            holes: Array(repeating: hole, count: 9)
        )
        let normalized = course.normalizedTees()
        let measured = GeoMath.yards(from: hole.tee, to: hole.green.center)
        XCTAssertGreaterThan(measured, 300)
        XCTAssertEqual(normalized.totalYards(teeId: CourseDetail.courseTeeId), measured * 9)
    }

    func testTeeWithoutScorecardDoesNotBorrowAnotherTeesYardage() {
        var holes: [HoleGeometry] = []
        for n in 1...9 {
            var hole = HoleGeometry(
                number: n,
                par: 4,
                yards: 400,
                tee: LatLon(lat: 40.0, lon: -74.0),
                green: GreenPoints(
                    front: LatLon(lat: 40.003, lon: -74.0),
                    center: LatLon(lat: 40.0031, lon: -74.0),
                    back: LatLon(lat: 40.0032, lon: -74.0)
                )
            )
            hole.teeYards = ["blue": 420, "white": 380]
            holes.append(hole)
        }
        let course = CourseDetail(
            id: "partial",
            name: "Partial",
            city: nil,
            location: LatLon(lat: 40, lon: -74),
            source: "demo",
            holeCount: 9,
            tees: [
                TeeSet(id: "blue", name: "Blue", rating: nil, slope: nil),
                TeeSet(id: "white", name: "White", rating: nil, slope: nil),
                TeeSet(id: "red", name: "Red", rating: nil, slope: nil),
            ],
            holes: holes
        )
        XCTAssertEqual(course.totalYards(teeId: "blue"), 3780)
        XCTAssertEqual(course.totalYards(teeId: "white"), 3420)
        XCTAssertEqual(course.totalYards(teeId: "red"), 0)
        XCTAssertEqual(course.normalizedTees().tees.map(\.id), ["blue", "white"])
    }

    func testTeePreviewUsesSelectedTeeScorecardYardage() throws {
        let pebble = try course("demo-pebble-beach")
        let red = pebble.applying(teeId: "red")
        let hole = try XCTUnwrap(red.holes.first)
        XCTAssertEqual(hole.yards, 310)
        let preview = GeoMath.teePreviewYardages(hole: hole)
        XCTAssertEqual(preview.center, 310)
        XCTAssertLessThan(preview.front ?? 0, 310)
        XCTAssertGreaterThan(preview.back ?? 0, 310)

        let blue = pebble.applying(teeId: "blue")
        XCTAssertEqual(GeoMath.teePreviewYardages(hole: try XCTUnwrap(blue.holes.first)).center, 378)
    }

    func testBundledCourseLookupIsNormalized() throws {
        let api = CourseAPI()
        let pebble = try XCTUnwrap(api.bundledCourse(id: "demo-pebble-beach"))
        XCTAssertEqual(pebble.tees.count, 5)
        XCTAssertNotEqual(pebble.totalYards(teeId: "blue"), pebble.totalYards(teeId: "red"))
    }
}
