import XCTest

final class VideoWishTests: XCTestCase {
    func testDescriptionSplitsIntoWantedAndUnwantedParts() {
        let cases: [(String, [String], [String])] = [
            ("coding tutorials on building AI agents, no hype or news", ["coding tutorials", "on building AI agents"], ["hype", "news"]),
            ("no hype, news or reaction videos, only Node.js coding tutorials", ["Node.js coding tutorials"], ["hype", "news", "reaction videos"]),
            ("coding tutorials with no slop and news", ["coding tutorials"], ["slop", "news"]),
        ]
        for (text, wanted, unwanted) in cases {
            let wish = VideoWish(text)
            XCTAssertEqual(wish.wanted, wanted, text)
            XCTAssertEqual(wish.unwanted, unwanted, text)
        }
    }
}
