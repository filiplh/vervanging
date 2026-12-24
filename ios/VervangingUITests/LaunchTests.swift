import XCTest

/// The app starts and shows its first screen, Spelers (#100), with its tab selected (#302).
///
/// The app gets its own empty storage folder through `VERVANGING_STORAGE_DIR` (read by debug builds only), as in the
/// other UI tests, so a match left running in the simulator's own app data cannot change which screen opens first
/// and the test never reads or writes that data (#283).
final class LaunchTests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("launch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
    }

    @MainActor override func tearDown() async throws {
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    @MainActor
    func testLaunchShowsTheFirstScreen() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
    }

    /// A clean launch selects Spelers, the first of the two tabs (#302).
    @MainActor
    func testLaunchSelectsSpelers() {
        app.launch()
        app.waitUntilOnScreen()
        XCTAssertTrue(app.tabButton("Spelers").isSelected, "Spelers is selected")
        XCTAssertFalse(app.tabButton("Match").isSelected, "Match is not selected")
    }
}
