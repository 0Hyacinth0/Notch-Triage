import XCTest

@testable import NotchTriage

final class LyricsOverlayPlacementTests: XCTestCase {
    func testHiddenNotchPanelReservesScreenSafeArea() {
        XCTAssertEqual(
            NotchLayout.lyricsTopOffset(menuBarHeight: 32, safeAreaTop: 48, gap: 6, hidesNotchPanel: true),
            54
        )
    }

    func testHiddenNotchPanelKeepsLyricsBelowMenuBarWithOldNegativeGap() {
        XCTAssertEqual(
            NotchLayout.lyricsTopOffset(menuBarHeight: 32, safeAreaTop: 0, gap: -12, hidesNotchPanel: true),
            32
        )
    }

    func testVisibleNotchPanelKeepsConfiguredOffset() {
        XCTAssertEqual(
            NotchLayout.lyricsTopOffset(menuBarHeight: 32, safeAreaTop: 48, gap: -12, hidesNotchPanel: false),
            20
        )
    }
}
