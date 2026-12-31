import XCTest
@testable import ParBuddy

final class SocialTests: XCTestCase {
    func testInviteParserHandlesUniversalAndCustomLinks() {
        let https = URL(string: "https://parbuddy.ourhootshouse.workers.dev/invite/AbC12345")!
        XCTAssertEqual(SocialInviteParser.parseInviteCode(from: https), "abc12345")

        let custom = URL(string: "parbuddy://invite/xyz98765")!
        XCTAssertEqual(SocialInviteParser.parseInviteCode(from: custom), "xyz98765")

        let wrongHost = URL(string: "https://evil.example.com/invite/abc12345")!
        XCTAssertNil(SocialInviteParser.parseInviteCode(from: wrongHost))

        let tooShort = URL(string: "parbuddy://invite/ab")!
        XCTAssertNil(SocialInviteParser.parseInviteCode(from: tooShort))
    }

    func testInitialsFormatting() {
        XCTAssertEqual(SocialFormatting.initials(for: "Joshua Inoa", fallbackHandle: "josh"), "JI")
        XCTAssertEqual(SocialFormatting.initials(for: "Corey", fallbackHandle: "corey"), "CO")
        XCTAssertEqual(SocialFormatting.initials(for: "", fallbackHandle: "@ace99"), "AC")
    }

    func testRoundSettingsDecodesLegacyPayloadWithShareLiveDefaultTrue() throws {
        let legacyJson = """
        {"trackPutts":true,"trackFIR":false,"trackGIR":true,"trackPenalties":false,"distanceUnit":"yards","keepScreenOn":true,"glassesHUDMode":"simulated","voiceYardageAnnouncements":false}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(RoundSettings.self, from: legacyJson)
        XCTAssertTrue(decoded.shareLiveWithFriends)
        XCTAssertFalse(decoded.trackFIR)
        XCTAssertFalse(decoded.voiceYardageAnnouncements)
    }

    func testFeedResponseDecoding() throws {
        let json = """
        {
          "liveRounds": [{
            "id": "r-1",
            "user": {"id": "u-1", "handle": "joshua", "displayName": "Joshua Inoa", "handicap": 12.4},
            "courseName": "Dyker Beach",
            "teeName": "White",
            "holeCount": 18,
            "status": "active",
            "thru": 3,
            "totalStrokes": 10,
            "totalPar": 11,
            "toPar": -1,
            "scores": [{"hole": 1, "par": 4, "strokes": 4}, {"hole": 2, "par": 4, "strokes": 3}, {"hole": 3, "par": 3, "strokes": 3}],
            "lastEventText": "Joshua Inoa made Birdie on #2 (-1 thru 2)",
            "startedAt": "2026-12-31T10:00:00.000Z",
            "endedAt": null,
            "updatedAt": "2026-12-31T10:45:00.000Z"
          }],
          "recentRounds": [],
          "clips": [{
            "id": "c-1",
            "user": {"id": "u-1", "handle": "joshua", "displayName": "Joshua Inoa", "handicap": 12.4},
            "isMine": false,
            "roundId": "r-1",
            "videoPath": "/v1/clips/c-1/video",
            "caption": "Pure 8-iron ace!",
            "courseName": "Dyker Beach",
            "hole": 3,
            "club": "8i",
            "highlightTag": "hole_in_one",
            "sizeBytes": 1234567,
            "likeCount": 2,
            "likedByMe": true,
            "createdAt": "2026-12-31T10:45:00.000Z"
          }]
        }
        """.data(using: .utf8)!
        let feed = try JSONDecoder().decode(FriendsFeedResponse.self, from: json)
        XCTAssertEqual(feed.liveRounds.count, 1)
        XCTAssertEqual(feed.liveRounds[0].toParText, "-1")
        XCTAssertTrue(feed.liveRounds[0].isLive)
        XCTAssertEqual(feed.clips.count, 1)
        XCTAssertEqual(feed.clips[0].highlightTag, .holeInOne)
        XCTAssertEqual(feed.clips[0].highlightTag.label, "Hole in one!")
    }
}
