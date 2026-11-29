import XCTest

@testable import NotchTriage

final class LyricsInterludeTests: XCTestCase {
    func testDemoProvidesCueOnlyBetweenSungLines() throws {
        let demo = LyricsDocument.demo
        XCTAssertNil(demo.interludeProgress(at: 2))
        XCTAssertEqual(try XCTUnwrap(demo.interludeProgress(at: 6)), 0.5, accuracy: 0.001)
        XCTAssertNil(demo.interludeProgress(at: 8))
        XCTAssertNil(demo.interludeProgress(at: 12.7))
        XCTAssertNil(demo.interludeProgress(at: 17.8))
    }

    func testPlainLyricsCueFirstEntranceAndAvoidGuessingLaterPauses() throws {
        let lyrics = LyricsDocument(lines: [
            LyricLine(start: 16, end: 30, text: "First"),
            LyricLine(start: 30, end: 36, text: "Second")
        ], source: "Test")
        XCTAssertNil(lyrics.interludeProgress(at: 3))
        XCTAssertEqual(try XCTUnwrap(lyrics.interludeProgress(at: 13)), 0.5, accuracy: 0.001)
        XCTAssertNil(lyrics.interludeProgress(at: 27))
        XCTAssertNil(lyrics.interludeProgress(at: 31))
    }

    func testLegacyAudioOptInAndExplicitModeStayIndependent() throws {
        var appearance = LyricsAppearance()
        XCTAssertEqual(appearance.resolvedSideEffect, .off)
        appearance.ornaments = true
        XCTAssertEqual(appearance.resolvedSideEffect, .interlude)
        appearance.spectrumEnabled = true
        appearance.ornamentStyle = .waveform
        XCTAssertEqual(appearance.resolvedSideEffect, .audio)
        XCTAssertEqual(appearance.ornament, .waveform)
        appearance.sideEffect = .off
        let reloaded = try JSONDecoder().decode(LyricsAppearance.self, from: JSONEncoder().encode(appearance))
        XCTAssertEqual(reloaded.resolvedSideEffect, .off)
        XCTAssertTrue(reloaded.capturesSpectrum)
    }
    func testCueStyleDefaultsToBladeAndPersistsAcrossModes() throws {
        var appearance = LyricsAppearance()
        XCTAssertEqual(appearance.resolvedCueStyle, .blade)

        appearance.sideEffect = .interlude
        appearance.cueStyle = .orbit
        let data = try JSONEncoder().encode(appearance)
        var restored = try JSONDecoder().decode(LyricsAppearance.self, from: data)
        XCTAssertEqual(restored.resolvedCueStyle, .orbit)
        restored.sideEffect = .audio
        XCTAssertEqual(restored.ornament, .pulse)
        XCTAssertEqual(restored.resolvedCueStyle, .orbit)
    }

}
