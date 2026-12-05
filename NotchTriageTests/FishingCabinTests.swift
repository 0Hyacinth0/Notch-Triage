import XCTest
@testable import NotchTriage

final class FishingCabinTests: XCTestCase {
    @MainActor func testHiddenCabinPausesFishingAndKeepsCatchInBasket() {
        let suite = "FishingCabinTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let cabin = FishingCabinState(defaults: defaults)

        cabin.update(now: 100)
        cabin.suspend(now: 107)
        XCTAssertFalse(cabin.active)
        cabin.update(now: 3_600)
        XCTAssertEqual(cabin.count, 0)
        cabin.update(now: 3_611)
        XCTAssertEqual(cabin.count, 1)
        cabin.update(now: 3_612)
        XCTAssertEqual(cabin.count, 1)

        cabin.miniature = true
        let reopened = FishingCabinState(defaults: defaults)
        XCTAssertEqual(reopened.basket, cabin.basket)
        XCTAssertEqual(reopened.width, 136)
    }
}
