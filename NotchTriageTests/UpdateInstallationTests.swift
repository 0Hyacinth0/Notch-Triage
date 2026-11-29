import XCTest

@testable import NotchTriage

final class UpdateInstallationTests: XCTestCase {
    private enum LaunchError: Error { case refused }

    @MainActor
    func testLaunchFailureRestoresPreviousApp() async throws {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let installed = directory.appendingPathComponent("NotchTriage.app")
        let replacement = directory.appendingPathComponent("staging")
        let staged = replacement.appendingPathComponent("NotchTriage.app")
        defer { try? manager.removeItem(at: directory) }
        try manager.createDirectory(at: installed, withIntermediateDirectories: true)
        try manager.createDirectory(at: staged, withIntermediateDirectories: true)
        let marker = "version.txt"
        try Data("old".utf8).write(to: installed.appendingPathComponent(marker))
        try Data("new".utf8).write(to: staged.appendingPathComponent(marker))

        let update = PreparedAppUpdate(appURL: staged, replacementDirectory: replacement)
        do {
            try await update.install(replacing: installed) { url in
                XCTAssertEqual(try String(contentsOf: url.appendingPathComponent(marker), encoding: .utf8), "new")
                throw LaunchError.refused
            }
            XCTFail("Expected launch failure")
        } catch LaunchError.refused {
            XCTAssertEqual(try String(contentsOf: installed.appendingPathComponent(marker), encoding: .utf8), "old")
            XCTAssertFalse(try manager.contentsOfDirectory(atPath: directory.path).contains {
                $0.hasPrefix(".notch-triage-backup-")
            })
        }
    }
}
