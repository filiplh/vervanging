import XCTest

/// The app starts and shows its first screen, Spelers (#100), with its tab selected (#302), unless a match is running:
/// then it opens on that match, at its last saved block, with Match selected (#303).
///
/// The app gets its own empty storage folder through `VERVANGING_STORAGE_DIR` (read by debug builds only), as in the
/// other UI tests, so a match left running in the simulator's own app data cannot change which screen opens first
/// and the test never reads or writes that data (#283). The tests that need a saved match play it in the app and end the
/// app for real (`terminate()`), then launch it again on the same folder.
final class LaunchTests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!
    /// When the last Wissel tap was sent: taps are kept more than 600 ms apart, so none is taken as a double tap.
    private var lastWissel = Date.distantPast

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("launch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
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

    /// A clean launch (an empty store) selects Spelers, the first of the two tabs (#302), shows Match beside it, and
    /// the empty roster offers Toevoegen (C2 of #303), on the iPhone 17 Pro and on the Duo's outer screen alike.
    @MainActor
    func testLaunchSelectsSpelers() {
        app.launch()
        app.waitUntilOnScreen()
        XCTAssertTrue(app.tabButton("Spelers").isSelected, "Spelers is selected")
        XCTAssertFalse(app.tabButton("Match").isSelected, "Match is not selected")
        XCTAssertTrue(app.tabButton("Match").isHittable, "Match is visible")
        XCTAssertEqual(app.tabButton("Match").label, "Match")
        XCTAssertTrue(app.buttons["spelers.emptyAdd"].appears(timeout: 5), "the empty roster offers Toevoegen")
    }

    /// A saved running match opens at its last saved block, with Match selected and Spelers beside it (#303), after the
    /// app was ended for real and launched again.
    @MainActor
    func testASavedRunningMatchOpensAtItsLastBlockWithMatchSelected() throws {
        try plantRoster()
        startMatch()
        for block in 2...3 { tapWissel(expecting: "Blok \(block) van 12") }

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Blok 3 van 12"].appears(timeout: 10), "the app opens on the match at block 3")
        app.waitUntilOnScreen(tab: "Match")
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "on the live screen")
        XCTAssertTrue(app.tabButton("Match").isSelected, "Match is selected")
        XCTAssertFalse(app.tabButton("Spelers").isSelected, "Spelers is not selected")
        XCTAssertTrue(app.tabButton("Spelers").isHittable, "Spelers is there to pick")
    }

    /// A completed match opens on Spelers, as a clean launch does (#303), after the app was ended for real and launched
    /// again; Match then shows a new setup, with nothing to go back to.
    @MainActor
    func testACompletedMatchOpensSpelers() throws {
        try plantRoster()
        startMatch()
        for block in 2...12 { tapWissel(expecting: "Blok \(block) van 12") }
        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.buttons["live.newMatch"].appears(timeout: 5), "the result")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10), "the app opens on Spelers")
        app.waitUntilOnScreen()
        XCTAssertTrue(app.tabButton("Spelers").isSelected, "Spelers is selected")
        XCTAssertFalse(app.tabButton("Match").isSelected, "Match is not selected")
        app.openTab("Match")
        XCTAssertTrue(app.buttons["setup.start"].appears(timeout: 5), "Match shows a new setup")
        XCTAssertFalse(app.buttons["setup.backToMatch"].exists, "no match to go back to")
    }

    // MARK: - Helpers

    private func plantRoster() throws {
        let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore"]
        let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21"]
        let players = (0..<10).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": 11, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
        let setup: [String: Any] = ["version": 1, "useHistory": false, "startingFive": [1, 2, 3, 4, 5]]
        try JSONSerialization.data(withJSONObject: setup).write(to: storageDir.appendingPathComponent("setup.json"))
    }

    /// Opens Match and taps Start with the planted basisvijf: the live screen opens at block 1.
    @MainActor private func startMatch() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.openTab("Match")
        let start = app.buttons["setup.start"]
        for _ in 0..<12 where !(start.exists && start.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(start.isHittable, "Start can be tapped")
        start.tap()
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
    }

    /// Taps Wissel (or Einde match) more than 600 ms after the last tap, and waits for the next block's title.
    @MainActor private func tapWissel(expecting title: String) {
        let wait = 0.7 - Date().timeIntervalSince(lastWissel)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let button = app.buttons["live.wissel"]
        XCTAssertTrue(button.appears(timeout: 5))
        button.tap()
        lastWissel = Date()
        XCTAssertTrue(app.staticTexts[title].appears(timeout: 5), title)
    }
}
