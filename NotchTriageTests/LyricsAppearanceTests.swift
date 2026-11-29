import XCTest

@testable import NotchTriage

final class LyricsAppearanceTests: XCTestCase {
    func testExistingPreferencesKeepTheirAppearance() throws {
        let data = Data("""
        {
          "enabled": true, "fontFamily": "System", "fontSize": 34,
          "highlight": {"red": 1, "green": 1, "blue": 1, "opacity": 1},
          "resting": {"red": 1, "green": 1, "blue": 1, "opacity": 0.5},
          "glow": 0.6, "lift": 8, "width": 800, "gap": 12,
          "offset": -0.25, "motion": "wave", "showNext": true
        }
        """.utf8)
        let appearance = try JSONDecoder().decode(LyricsAppearance.self, from: data)

        XCTAssertEqual(appearance.fontSize, 34)
        XCTAssertEqual(appearance.offset, -0.25)
        XCTAssertEqual(appearance.motion, .wave)
        XCTAssertEqual(appearance.weight, .automatic)
        XCTAssertEqual(appearance.letterSpacing, 0)
        XCTAssertEqual(appearance.outline, 0)
        XCTAssertEqual(appearance.backdrop, 0)
        XCTAssertEqual(appearance.transition, .fade)
        XCTAssertEqual(appearance.supportingColor, appearance.resting)
        XCTAssertEqual(appearance.sideSensitivity, 1)
    }

    func testCustomizedAppearanceRoundTripsAndReservesSpaceForLargerSupportingText() throws {
        let baseline = LyricsAppearance()
        var appearance = baseline
        appearance.fontWeight = .bold
        appearance.tracking = 5
        appearance.secondaryScale = 1.6
        appearance.secondaryOpacity = 0.7
        appearance.secondaryColor = .white
        appearance.outlineWidth = 3
        appearance.backdropOpacity = 0.5
        appearance.lineTransition = .rise
        appearance.elasticStrength = 0.8
        appearance.shineWidth = 1.5
        appearance.ornamentOpacity = 0.4
        appearance.ornamentSensitivity = 1.5

        let data = try JSONEncoder().encode(appearance)
        XCTAssertEqual(try JSONDecoder().decode(LyricsAppearance.self, from: data), appearance)
        XCTAssertGreaterThan(
            LyricsDisplayMetrics.secondaryHeight(appearance, count: 3),
            LyricsDisplayMetrics.secondaryHeight(baseline, count: 3)
        )
    }

    func testWordMotionRequiresTimingOrExplicitEstimation() {
        let timed = LyricsDocument.demo.lines.first
        let untimed = LyricLine(start: 0, end: 4, text: "Test")
        var appearance = LyricsAppearance()
        XCTAssertTrue(appearance.animatesWords(in: timed, reduceMotion: false))
        XCTAssertFalse(appearance.animatesWords(in: untimed, reduceMotion: false))

        appearance.estimatedAnimation = true
        XCTAssertTrue(appearance.animatesWords(in: untimed, reduceMotion: false))
        XCTAssertFalse(appearance.animatesWords(in: timed, reduceMotion: true))
        XCTAssertFalse(appearance.animatesWords(in: untimed, reduceMotion: true))
        XCTAssertFalse(appearance.animatesWords(in: nil, reduceMotion: false))
    }

    func testLongLineWidthRangeAccountsForEffectsAndScreenLimits() {
        var appearance = LyricsAppearance()
        appearance.fontSize = 96
        appearance.dockScale = 1.2
        appearance.sideEffect = .audio
        let screenWidth: CGFloat = 1_200
        let range = LyricsDisplayMetrics.contentWidthRange(appearance, screenWidth: screenWidth)

        XCTAssertGreaterThan(range.lowerBound, 200)
        XCTAssertLessThan(range.upperBound, 2_000)
        let actualWidth = LyricsDisplayMetrics.width(contentWidth: range.upperBound, appearance: appearance)
        XCTAssertLessThanOrEqual(actualWidth, screenWidth - 8)
    }

}
