import XCTest
@testable import ParBuddy

final class YardagePhraseTests: XCTestCase {
    func testLiveYardageReadsMiddleFrontAndBack() {
        let phrase = YardagePhrase(hole: 1, par: 5, center: 486, front: 472, back: 503, toPar: "E")
        XCTAssertEqual(phrase.text(), "Hole 1, par 5. 486 yards to the middle, 472 front, 503 back. You're even.")
    }

    func testScoresAreSpokenNaturally() {
        XCTAssertEqual(YardagePhrase.score("E"), "You're even.")
        XCTAssertEqual(YardagePhrase.score("0"), "You're even.")
        XCTAssertEqual(YardagePhrase.score("+1"), "You're 1 over par.")
        XCTAssertEqual(YardagePhrase.score("+3"), "You're 3 over par.")
        XCTAssertEqual(YardagePhrase.score("-2"), "You're 2 under par.")
        XCTAssertEqual(YardagePhrase.score("−1"), "You're 1 under par.")
        XCTAssertNil(YardagePhrase.score(nil))
        XCTAssertNil(YardagePhrase.score(""))
    }

    func testOffCourseAndMissingGPSUseTeePreview() {
        var phrase = YardagePhrase(hole: 1, par: 5, center: 486, front: 472, back: 503, position: .offCourse)
        phrase.playsLike = 495
        XCTAssertEqual(phrase.text(), "Hole 1, par 5. Here's a preview from the tee. 486 yards to the middle, 472 front, 503 back.")

        phrase.position = .gpsUnavailable
        XCTAssertEqual(phrase.text(), "Hole 1, par 5. GPS isn't available, so here's a preview from the tee. 486 yards to the middle, 472 front, 503 back.")
    }

    func testMetersAndSingularUnits() {
        XCTAssertEqual(
            YardagePhrase(hole: 3, par: 3, center: 140, front: 132, back: 148, unit: .meters).text(),
            "Hole 3, par 3. 140 meters to the middle, 132 front, 148 back."
        )
        XCTAssertEqual(YardagePhrase(hole: 3, par: 3, center: 1).text(), "Hole 3, par 3. 1 yard to the middle.")
        XCTAssertEqual(YardagePhrase(hole: 3, par: 3, center: 1, unit: .meters).text(), "Hole 3, par 3. 1 meter to the middle.")
    }

    func testMissingAndStaleYardages() {
        XCTAssertEqual(
            YardagePhrase(hole: 2, par: 4, center: nil, front: 100, back: 120).text(),
            "Hole 2, par 4. I don't have your yardage yet."
        )
        XCTAssertEqual(
            YardagePhrase(hole: 2, par: 4, center: 150, toPar: "+2", isStale: true).text(),
            "Hole 2, par 4. The GPS signal is weak right now. Try again in a moment. You're 2 over par."
        )
        XCTAssertEqual(
            YardagePhrase(hole: 2, par: 4, center: 150, front: nil, back: 160).text(),
            "Hole 2, par 4. 150 yards to the middle, 160 back."
        )
    }

    func testOnlyOneShortExtraHint() {
        var phrase = YardagePhrase(hole: 7, par: 4, center: 150, front: 140, back: 160)
        phrase.hazard = YardagePhrase.Hazard(kind: "a bunker", side: "left", distance: 130)
        XCTAssertEqual(phrase.text(), "Hole 7, par 4. 150 yards to the middle, 140 front, 160 back. Watch for a bunker on the left, 130 yards ahead.")

        phrase.playsLike = 158
        XCTAssertEqual(phrase.text(), "Hole 7, par 4. 150 yards to the middle, 140 front, 160 back. It plays like 158.")

        phrase.playsLike = 151
        phrase.hazard = YardagePhrase.Hazard(kind: "water", side: nil, distance: 0)
        XCTAssertEqual(phrase.text(), "Hole 7, par 4. 150 yards to the middle, 140 front, 160 back.")
    }

    func testVoiceSelectionPrefersPremiumThenEnhancedUSEnglish() {
        let basic = SpeechVoiceCandidate(identifier: "basic", language: "en-US", quality: 1)
        let enhanced = SpeechVoiceCandidate(identifier: "enhanced", language: "en-US", quality: 2)
        let premium = SpeechVoiceCandidate(identifier: "premium", language: "en-US", quality: 3)
        let british = SpeechVoiceCandidate(identifier: "british", language: "en-GB", quality: 3)
        let novelty = SpeechVoiceCandidate(identifier: "novelty", language: "en-US", quality: 3, isNovelty: true)

        XCTAssertEqual(SpeechVoiceSelector.best([basic, enhanced, british, premium, novelty]), premium)
        XCTAssertEqual(SpeechVoiceSelector.best([basic, enhanced, british, novelty]), enhanced)
        XCTAssertEqual(SpeechVoiceSelector.best([british, novelty, basic]), basic)
        XCTAssertNil(SpeechVoiceSelector.best([british, novelty]))
    }
}
