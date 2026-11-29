import XCTest

@testable import NotchTriage

final class BackgroundRefreshSchedulerTests: XCTestCase {
    @MainActor
    func testResumePreservesUpdateDeadlineAndRetry() {
        var now: TimeInterval = 0
        var checks = 0
        let scheduler = BackgroundRefreshScheduler(jobs: [
            .init(
                id: .updates,
                compactInterval: 6 * 60 * 60,
                interactiveInterval: 6 * 60 * 60,
                refreshOnResume: false,
                action: { checks += 1 }
            )
        ], now: { now })
        scheduler.start()
        defer { scheduler.stop() }

        scheduler.setSuspended(true)
        now = 60 * 60
        scheduler.setSuspended(false)
        XCTAssertEqual(checks, 0)
        scheduler.setSuspended(true)
        now = 6 * 60 * 60
        scheduler.setSuspended(false)
        XCTAssertEqual(checks, 1)

        scheduler.reschedule(.updates, after: 15 * 60)
        scheduler.setSuspended(true)
        now += 15 * 60
        scheduler.setSuspended(false)
        XCTAssertEqual(checks, 2)
    }
}
