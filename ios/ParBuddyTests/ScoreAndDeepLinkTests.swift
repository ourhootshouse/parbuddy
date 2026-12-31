import XCTest
@testable import ParBuddy

final class ScoreAndDeepLinkTests: XCTestCase {
    func testClassicScoreMarks() {
        XCTAssertEqual(ScoreMark.mark(strokes: 2, par: 4), .eagleOrBetter)
        XCTAssertEqual(ScoreMark.mark(strokes: 3, par: 4), .birdie)
        XCTAssertEqual(ScoreMark.mark(strokes: 4, par: 4), .par)
        XCTAssertEqual(ScoreMark.mark(strokes: 5, par: 4), .bogey)
        XCTAssertEqual(ScoreMark.mark(strokes: 7, par: 4), .doubleOrWorse)
    }

    func testDeepLinkValidation() {
        XCTAssertTrue(DeepLinkValidator.isValidMetaCallback(URL(string: "parbuddy://callback?metaWearablesAction=register")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "https://evil.example/?metaWearablesAction=register")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "parbuddy://callback")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "other://callback?metaWearablesAction=register")!))
    }

    func testUniversalLinkValidation() {
        XCTAssertTrue(DeepLinkValidator.isValidMetaCallback(URL(string: "https://parbuddy.ourhootshouse.workers.dev/mwdat/callback?metaWearablesAction=register")!))
        XCTAssertTrue(DeepLinkValidator.isValidMetaCallback(URL(string: "https://parbuddy.ourhootshouse.workers.dev/mwdat/callback?metaWearablesAction=requestPermission&permission=camera")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "https://parbuddy.ourhootshouse.workers.dev/mwdat/callback")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "https://parbuddy.ourhootshouse.workers.dev/privacy?metaWearablesAction=register")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "http://parbuddy.ourhootshouse.workers.dev/mwdat/callback?metaWearablesAction=register")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "https://parbuddy.ourhootshouse.workers.dev.evil.example/mwdat/callback?metaWearablesAction=register")!))
        XCTAssertFalse(DeepLinkValidator.isValidMetaCallback(URL(string: "https://evil.example/?metaWearablesAction=register")!))
    }
}
