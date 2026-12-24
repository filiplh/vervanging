import XCTest

/// The tab bar after turning the phone (#151): the owner saw the selected tab's glass highlight sit too high in the
/// side tab bar after a few turns on the iPhone Duo simulator. These tests turn the phone ten times (left, right and
/// back upright), wait after every turn between upright and landscape until the window has really turned (a turn
/// from one landscape side to the other keeps the window's shape, so geometry cannot confirm it; those turns only
/// wait for the screen to settle), and check that the selected tab is still
/// selected and hittable, that the other tab is not selected, and that each tab button is back where it was in the
/// same orientation. With `VERVANGING_SHOTS` set (as `TEST_RUNNER_VERVANGING_SHOTS` on the xcodebuild command line)
/// they save a screenshot after every turn.
///
/// ⚠ XCUITest cannot see the glass highlight itself: it is drawn by the system's tab bar and is not an accessibility
/// element. Whether it sits on the selected tab is only visible on the screenshots.
/// ⚠ The Duo simulator's outer screen does not turn (seen on 24 Nov 2026) and its inner screen cannot be unfolded from
/// a test. Each test runs its upright checks first and then skips the turns, with a reason, on a screen that does not
/// turn; they run on a phone that turns, such as the iPhone 17 Pro.
final class TabBarUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        // With `TEST_RUNNER_VERVANGING_APPEARANCE=dark` (or `light`) the tests run in that mode; otherwise in the
        // simulator's own.
        switch ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] {
        case "dark": XCUIDevice.shared.appearance = .dark
        case "light": XCUIDevice.shared.appearance = .light
        default: break
        }
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tabbar-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        if ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] != nil { XCUIDevice.shared.appearance = .light }
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    /// Ten turns on Spelers, then the same on Match: the selected tab stays selected, hittable and in its place.
    @MainActor
    func testTheSelectedTabStaysSelectedAndInPlaceAfterTurning() throws {
        launch()
        checkTabs(selected: "Spelers", other: "Match", "upright on Spelers")
        app.openTab("Match")
        XCTAssertTrue(waitUntil { self.tab("Match").isSelected }, "Match is selected after tapping it")
        checkTabs(selected: "Match", other: "Spelers", "upright on Match")
        app.openTab("Spelers")
        XCTAssertTrue(waitUntil { self.tab("Spelers").isSelected }, "Spelers is selected after tapping it")

        try skipUnlessTheScreenTurns()
        try turnTenTimes(selected: "Spelers", other: "Match", label: "spelers")
        app.openTab("Match")
        XCTAssertTrue(waitUntil { self.tab("Match").isSelected }, "Match is selected after tapping it")
        try turnTenTimes(selected: "Match", other: "Spelers", label: "match")
    }

    /// The owner's path before the glitch (#151): a played match (the live screen hides the tab bar), Nieuwe match
    /// (the tab bar comes back), then Spelers and ten turns. The tab bar hiding and coming back must not move it.
    @MainActor
    func testTheTabsStayInPlaceAfterAMatchHidTheTabBar() throws {
        try plantRoster()
        launch()
        let spelersBefore = tab("Spelers").frame, matchBefore = tab("Match").frame
        save("after-match-00-before")

        startMatch()
        playToTheEnd()
        newMatch()
        app.openTab("Spelers")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5))
        settle()
        save("after-match-01-spelers")
        checkTabs(selected: "Spelers", other: "Match", "after the match")
        assertSame(tab("Spelers").frame, spelersBefore, "Spelers sits where it sat before the match")
        assertSame(tab("Match").frame, matchBefore, "Match sits where it sat before the match")

        try skipUnlessTheScreenTurns()
        try turnTenTimes(selected: "Spelers", other: "Match", label: "after-match")
    }

    /// Turning while the live screen hides the tab bar (#151, review of #157): ten turns mid-match, the match played
    /// to the end, then Nieuwe match shows the tab bar again. Upright and turned to the left, both tabs sit where they
    /// sat before the match, Match stays selected, and Spelers can still be picked.
    @MainActor
    func testTheTabsComeBackInPlaceAfterTurningWhileTheTabBarWasHidden() throws {
        try plantRoster()
        launch()
        checkTabs(selected: "Spelers", other: "Match", "upright before the match")
        try skipUnlessTheScreenTurns()
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        let upright = (tab("Match").frame, tab("Spelers").frame)
        try turn(to: .landscapeLeft)
        let left = (tab("Match").frame, tab("Spelers").frame)
        try turn(to: .portrait)

        startMatch()
        save("hidden-00-live")
        XCTAssertTrue(waitUntil { !self.tabBarShows() }, "the live screen hides the tab bar")
        for (index, orientation) in turns.enumerated() {
            try turn(to: orientation)
            save(String(format: "hidden-%02d-%@", index + 1, key(orientation)))
            XCTAssertTrue(app.staticTexts["Blok 1 van 12"].exists, "the live screen stays at block 1 after turn \(index + 1)")
            XCTAssertFalse(tabBarShows(), "the tab bar stays hidden after turn \(index + 1)")
        }
        playToTheEnd()
        newMatch()
        settle()
        save("hidden-11-shown-portrait")
        checkTabs(selected: "Match", other: "Spelers", "after the tab bar came back")
        assertSame(tab("Match").frame, upright.0, "Match sits where it sat upright before the match")
        assertSame(tab("Spelers").frame, upright.1, "Spelers sits where it sat upright before the match")
        try turn(to: .landscapeLeft)
        save("hidden-12-shown-left")
        checkTabs(selected: "Match", other: "Spelers", "turned left after the tab bar came back")
        assertSame(tab("Match").frame, left.0, "Match sits where it sat turned left before the match")
        assertSame(tab("Spelers").frame, left.1, "Spelers sits where it sat turned left before the match")
        try turn(to: .portrait)
        app.openTab("Spelers")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5))
        checkTabs(selected: "Spelers", other: "Match", "Spelers picked after the tab bar came back")
    }

    // MARK: - The jersey and the basketball (#302)

    /// A clean launch shows exactly two tabs, Spelers then Match, with Spelers selected; tapping one selects it and
    /// opens its screen at once. Where the tabs sit depends on the screen: the app's bar at the bottom, where the
    /// system tab bar sat, on the iPhone 17 Pro; the rail on the right on the Duo's outer screen, clear of the roster
    /// and of Toevoegen.
    /// Saves a screenshot of each tab selected, for the marks (⚠ XCUITest cannot see which mark is drawn).
    @MainActor
    func testTwoTabsSpelersThenMatchWithSpelersSelected() throws {
        try plantRoster()
        launch()
        checkTabs(selected: "Spelers", other: "Match", "on launch")
        checkTabsRead("on launch")
        if app.isDuoOuterScreen {
            checkRail("on the Duo's outer screen")
            checkClearOfTheRoster()
        } else {
            checkBottomBar("on a phone")
        }
        save("tabs-spelers")

        app.openTab("Match")
        XCTAssertTrue(waitUntil { self.tab("Match").isSelected }, "Match is selected after tapping it")
        checkTabs(selected: "Match", other: "Spelers", "after tapping Match")
        XCTAssertFalse(app.navigationBars["Spelers"].exists, "Spelers' screen went with its tab")
        save("tabs-match")

        app.openTab("Spelers")
        XCTAssertTrue(waitUntil { self.tab("Spelers").isSelected }, "Spelers is selected again")
        checkTabs(selected: "Spelers", other: "Match", "back on Spelers")
        XCTAssertFalse(app.navigationBars["Match"].exists, "Match's screen went with its tab")
    }

    /// The phone bar stays at the bottom, behind the keyboard, instead of covering the plan while typing (#308).
    @MainActor
    func testThePhoneBarStaysAtTheBottomWhileTypingTheOpponent() throws {
        try plantRoster()
        launch()
        try XCTSkipIf(app.isDuoOuterScreen, "The Duo outer screen uses the side rail.")
        app.openTab("Match")
        checkBottomBar("before typing")
        let bar = app.tabBars.firstMatch
        let restingFrame = bar.frame

        tapReveal(app.textFields["setup.opponent"])
        let keyboard = app.keyboards.firstMatch
        let done = app.buttons["setup.keyboardDone"]
        XCTAssertTrue(keyboard.appearsAndStill(timeout: 5))
        XCTAssertTrue(done.appearsAndStill(timeout: 5))
        save("tabs-opponent-typing")
        assertSame(bar.frame, restingFrame, "the keyboard must not lift the bar over the plan")

        XCTAssertTrue(done.isHittable)
        done.tap()
        XCTAssertTrue(keyboard.waitUntilGone())
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"))
        assertSame(bar.frame, restingFrame, "the bar is back in place after Klaar")
        checkTabs(selected: "Match", other: "Spelers", "after Klaar")
        save("tabs-opponent-done")
    }

    /// On an empty roster (a clean install) the tabs are the same two, and Toevoegen in the page stays clear of them.
    @MainActor
    func testTheTabsOnAnEmptyRoster() throws {
        launch()
        checkTabs(selected: "Spelers", other: "Match", "on an empty roster")
        let add = app.buttons["spelers.emptyAdd"]
        XCTAssertTrue(add.appears(timeout: 5), "the empty roster offers Toevoegen")
        for title in ["Spelers", "Match"] {
            XCTAssertFalse(add.frame.intersects(tab(title).frame), "Toevoegen and \(title) do not overlap")
        }
        save("tabs-empty")
    }

    /// ⚠ The Duo's inner screen upright, in the debug canvas on an upright phone (the simulator cannot unfold the Duo):
    /// the two tabs sit side by side in the header, centred, above the navigation bar, Spelers on the left. The canvas
    /// is the whole window's size, so it runs on the Duo's outer screen too.
    @MainActor
    func testTheInnerScreenUprightCentresTheTabsInTheHeader() throws {
        try plantRoster()
        let canvas = launchInCanvas("669x951@50,0,20,0")
        let scale = canvas.frame.width / 669
        let spelers = tab("Spelers"), match = tab("Match")
        checkTabs(selected: "Spelers", other: "Match", "in the header", hittable: false)
        checkTabsRead("in the header")
        XCTAssertEqual(spelers.frame.midY, match.frame.midY, accuracy: 1, "the tabs sit side by side")
        XCTAssertLessThanOrEqual(spelers.frame.maxX, match.frame.minX + 1, "Spelers is left of Match")
        let pair = spelers.frame.union(match.frame)
        XCTAssertEqual(pair.midX, canvas.frame.midX, accuracy: 2, "the pair is centred")
        XCTAssertGreaterThanOrEqual(pair.minY, canvas.frame.minY + 50 * scale - 1, "the pair is below the status bar")
        let bar = app.navigationBars["Spelers"]
        XCTAssertTrue(bar.appears(timeout: 5))
        XCTAssertLessThanOrEqual(pair.maxY, bar.frame.minY + 1, "the pair is above the navigation bar")
        checkTargets(scale: scale, "in the header")
        saveCanvas(canvas, "tabs-inner-upright-spelers")
        tapInCanvas("Match")
        checkTabs(selected: "Match", other: "Spelers", "in the header after tapping Match", hittable: false)
        saveCanvas(canvas, "tabs-inner-upright-match")
        tapInCanvas("Spelers")
    }

    /// ⚠ The Duo's inner screen turned, in the debug canvas on a turned phone: the two tabs are stacked in the rail on
    /// the right, in the 83 pt column beside the time, Spelers above Match. On the Duo's outer screen, which does not
    /// turn, the canvas is drawn smaller on the upright screen; the checks are the same.
    @MainActor
    func testTheInnerScreenTurnedStacksTheTabsInTheRail() throws {
        try plantRoster()
        XCUIDevice.shared.orientation = .landscapeLeft
        let canvas = launchInCanvas("951x669@0,0,31,83")
        let scale = canvas.frame.width / 951
        checkTabs(selected: "Spelers", other: "Match", "in the rail", hittable: false)
        checkTabsRead("in the rail")
        checkRail("on the inner screen turned", in: canvas.frame, scale: scale)
        for title in ["Spelers", "Match"] {
            XCTAssertGreaterThanOrEqual(tab(title).frame.minX, canvas.frame.minX + (951 - 83) * scale - 1,
                                        "\(title) sits in the column on the right")
        }
        saveCanvas(canvas, "tabs-inner-turned-spelers")
        tapInCanvas("Match")
        checkTabs(selected: "Match", other: "Spelers", "in the rail after tapping Match", hittable: false)
        saveCanvas(canvas, "tabs-inner-turned-match")
        tapInCanvas("Spelers")
    }

    /// A fold moves the tabs between the phone's bar and the rail with the window: with the inner screen's
    /// threshold lowered (`VERVANGING_TABS_INNER_MIN`, debug builds) a turned phone has the inner screen's shape, so
    /// each turn moves the tabs the way unfolding and folding the Duo would. After every turn the selected tab is
    /// still selected and hittable, the other is hittable, and each sits where it sat before in that orientation. The
    /// screenshots after every turn show the highlight (⚠ XCUITest cannot see it).
    @MainActor
    func testAFoldMovesTheTabsAndKeepsTheSelection() throws {
        app.launchEnvironment["VERVANGING_TABS_INNER_MIN"] = "500x0"
        launch()
        try skipUnlessTheScreenTurns()
        checkBottomBar("upright")
        try turn(to: .landscapeLeft)
        XCTAssertTrue(waitUntil { self.tab("Spelers").frame.maxY <= self.tab("Match").frame.minY + 1 },
                      "turned, the tabs move to the rail")
        checkRail("turned like the inner screen")
        try turn(to: .portrait)
        checkBottomBar("upright again")
        try turnTenTimes(selected: "Spelers", other: "Match", label: "fold-spelers")
        app.openTab("Match")
        XCTAssertTrue(waitUntil { self.tab("Match").isSelected }, "Match is selected after tapping it")
        try turnTenTimes(selected: "Match", other: "Spelers", label: "fold-match")
    }

    // MARK: - Helpers

    /// Launches on Spelers and waits until its tab can be tapped (#254): the accessibility tree can show Spelers
    /// while the simulator still shows the home screen, and the tabs then read as not hittable.
    @MainActor private func launch() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Spelers"), "the Spelers tab can be tapped after launch")
    }

    /// Opens Match, picks the basisvijf and taps Start: the live screen opens at block 1, without the tab bar.
    @MainActor private func startMatch() {
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        for number in ["4", "7", "8", "10", "11"] { tapReveal(app.buttons["setup.basis.\(number)"]) }
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
    }

    /// Taps Wissel twelve times, more than 600 ms apart so none is taken as a double tap: the match ends.
    @MainActor private func playToTheEnd() {
        var last = Date.distantPast
        for _ in 1...12 {
            let wait = 0.7 - Date().timeIntervalSince(last)
            if wait > 0 { Thread.sleep(forTimeInterval: wait) }
            let wissel = app.buttons["live.wissel"]
            XCTAssertTrue(wissel.appears(timeout: 5))
            wissel.tap()
            last = Date()
        }
    }

    /// Taps Nieuwe match on the end screen: setup opens with the tab bar back.
    @MainActor private func newMatch() {
        let button = app.buttons["live.newMatch"]
        XCTAssertTrue(button.appears(timeout: 5))
        button.tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    /// The selected tab is selected and the other is not, and both are hittable (`hittable` false in the debug canvas,
    /// see ``tapInCanvas(_:)``).
    @MainActor private func checkTabs(selected: String, other: String, _ when: String, hittable: Bool = true) {
        XCTAssertTrue(tab(selected).isSelected, "\(selected) is selected \(when)")
        XCTAssertFalse(tab(other).isSelected, "\(other) is not selected \(when)")
        guard hittable else { return }
        XCTAssertTrue(tab(selected).isHittable, "\(selected) is hittable \(when)")
        XCTAssertTrue(tab(other).isHittable, "\(other) is hittable \(when)")
    }

    /// Exactly two tabs, and VoiceOver reads each by its name alone: the tab's label is its name, so the 7 on the
    /// jersey is never read. (XCUITest also lists the parts inside an element VoiceOver reads as one, as it does for
    /// the roster's rows, so only the tab's own label is checked.)
    @MainActor private func checkTabsRead(_ when: String) {
        let tabs = app.showsOwnTabs
            ? app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tabs."))
            : app.tabBars.firstMatch.buttons
        XCTAssertEqual(tabs.count, 2, "exactly two tabs \(when)")
        for title in ["Spelers", "Match"] {
            let button = tab(title)
            XCTAssertEqual(button.label, title, "\(title) reads as its name \(when)")
        }
    }

    /// The app's own rail: Spelers above Match, one column, both on the right of the window (or of the canvas, `area`,
    /// drawn at `scale`).
    @MainActor private func checkRail(_ when: String, in area: CGRect? = nil, scale: CGFloat = 1) {
        XCTAssertTrue(app.showsOwnTabs, "the tabs are the app's own rail \(when)")
        let spelers = tab("Spelers").frame, match = tab("Match").frame
        XCTAssertLessThanOrEqual(spelers.maxY, match.minY + 1, "Spelers is above Match \(when)")
        XCTAssertEqual(spelers.midX, match.midX, accuracy: 1, "the tabs are in one column \(when)")
        let window = area ?? window().frame
        XCTAssertGreaterThan(spelers.midX, window.midX + window.width / 3, "the rail is on the right \(when)")
        XCTAssertGreaterThanOrEqual(spelers.minY, window.minY, "Spelers is on screen \(when)")
        XCTAssertLessThanOrEqual(match.maxY, window.maxY, "Match is on screen \(when)")
        checkTargets(scale: scale, when)
    }

    /// The phone's bar (fix round 1 of #308): the app's own pair at the bottom, centred, where the system tab bar sat,
    /// read as a tab bar (so the other suites keep rows clear of it), Spelers left of Match, and the screen's own
    /// navigation bar and content above it.
    @MainActor private func checkBottomBar(_ when: String) {
        XCTAssertTrue(app.showsOwnTabs, "the tabs are the app's own bar \(when)")
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.exists, "the bar reads as a tab bar \(when)")
        XCTAssertTrue(bar.buttons["tabs.spelers"].exists, "Spelers is in that tab bar \(when)")
        let spelers = tab("Spelers").frame, match = tab("Match").frame
        XCTAssertEqual(spelers.midY, match.midY, accuracy: 1, "the tabs sit side by side \(when)")
        XCTAssertLessThanOrEqual(spelers.maxX, match.minX + 1, "Spelers is left of Match \(when)")
        let window = window().frame
        XCTAssertEqual(spelers.union(match).midX, window.midX, accuracy: 2, "the bar is centred \(when)")
        XCTAssertGreaterThan(spelers.minY, window.maxY - 120, "the bar is at the bottom \(when)")
        XCTAssertLessThanOrEqual(bar.frame.maxY, window.maxY - 20, "the bar is clear of the home indicator \(when)")
        checkTargets(scale: 1, when)
    }

    /// Each tab is a target of at least 44 × 44 pt, at the canvas's `scale` (1 outside the canvas), and the two do not
    /// overlap.
    @MainActor private func checkTargets(scale: CGFloat, _ when: String) {
        let spelers = tab("Spelers").frame, match = tab("Match").frame
        for (title, frame) in [("Spelers", spelers), ("Match", match)] {
            XCTAssertGreaterThanOrEqual(frame.width / scale, 44, "\(title) is at least 44 pt wide \(when)")
            XCTAssertGreaterThanOrEqual(frame.height / scale, 44, "\(title) is at least 44 pt high \(when)")
        }
        if app.showsOwnTabs {
            XCTAssertFalse(spelers.insetBy(dx: 1, dy: 1).intersects(match.insetBy(dx: 1, dy: 1)),
                           "the tabs do not overlap \(when)")
        }
    }

    /// The Duo's outer screen (C3): the rail is clear of every roster row and of Toevoegen in the bar.
    @MainActor private func checkClearOfTheRoster() {
        let rail = tab("Spelers").frame.union(tab("Match").frame)
        let add = app.buttons["spelers.add"]
        XCTAssertTrue(add.appears(timeout: 5), "Toevoegen is in the bar")
        XCTAssertFalse(add.frame.intersects(rail), "Toevoegen is clear of the rail: \(add.frame) and \(rail)")
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "spelers.player."))
        XCTAssertGreaterThan(rows.count, 0, "the roster shows")
        for index in 0..<rows.count {
            let row = rows.element(boundBy: index)
            guard row.exists, row.isHittable else { continue }
            XCTAssertLessThanOrEqual(row.frame.maxX, rail.minX + 1, "\(row.identifier) ends left of the rail")
        }
        for control in ["spelers.edit.4", "spelers.remove.4"] {
            let button = app.buttons[control]
            if button.exists { XCTAssertFalse(button.frame.intersects(rail), "\(control) is clear of the rail") }
        }
    }

    /// Taps a tab in the canvas where it is drawn, and waits until it is selected with its screen. ⚠ In the scaled
    /// canvas XCUITest reads the app's own tabs as not hittable (the tabs in the screens' bars are, and on the Duo's
    /// outer screen, which is not scaled, the same tabs are), so the canvas proves a tap reaches them by tapping.
    @MainActor private func tapInCanvas(_ title: String) {
        tab(title).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(waitUntil { self.tab(title).isSelected }, "\(title) is selected after a tap in the canvas")
        XCTAssertTrue(app.navigationBars[title].appears(timeout: 5), "\(title)'s screen opens in the canvas")
    }

    /// Launches the whole app in the debug canvas (`VERVANGING_CANVAS_ROOT`, debug builds) at the inner screen's size
    /// and safe area, and returns the canvas's window.
    @MainActor private func launchInCanvas(_ spec: String) -> XCUIElement {
        app.launchEnvironment["VERVANGING_CANVAS"] = spec
        app.launchEnvironment["VERVANGING_CANVAS_ROOT"] = "1"
        app.launch()
        let canvas = app.windows["debug.canvas.root"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the canvas opens")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        XCTAssertTrue(tab("Spelers").appears(timeout: 5), "the Spelers tab is in the canvas")
        canvas.waitUntilStill()
        tab("Spelers").waitUntilStill()
        return canvas
    }

    /// Saves the canvas's part of the screen.
    @MainActor private func saveCanvas(_ canvas: XCUIElement, _ name: String) {
        let shot = canvas.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder = ProcessInfo.processInfo.environment["VERVANGING_SHOTS"], !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: url.appendingPathComponent("\(name).png"))
    }

    private func plantRoster() throws {
        let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë"]
        let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5"]
        let players = (0..<12).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": 13, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    /// Scrolls until the element is on screen (down first, then up) and taps it, as the other UI tests do: setup's
    /// rows are made only when they scroll into view.
    @MainActor private func tapReveal(_ element: XCUIElement) {
        _ = element.appears(timeout: 2)
        func shown() -> Bool {
            guard element.exists, element.isHittable else { return false }
            // The Start bar on setup floats over rows (#150): a tap there would land on Start. Only its own buttons
            // lie inside it.
            let startBar = app.descendants(matching: .any)["setup.actions"]
            return !startBar.exists || ["setup.start", "setup.anotherPlan"].contains(element.identifier)
                || !element.frame.intersects(startBar.frame)
        }
        for _ in 0..<12 where !shown() { app.swipeUp(velocity: .slow) }
        for _ in 0..<16 where !shown() { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(shown(), "could not scroll to \(element)")
        element.tap()
    }

    private let turns: [UIDeviceOrientation] = [
        .landscapeLeft, .portrait, .landscapeRight, .portrait, .landscapeLeft,
        .landscapeRight, .portrait, .landscapeRight, .landscapeLeft, .portrait,
    ]

    /// Turns the phone ten times and checks the tabs after each turn. The first time the phone stands in an
    /// orientation, the tab frames are remembered; every later visit to that orientation must give the same frames.
    @MainActor private func turnTenTimes(selected: String, other: String, label: String) throws {
        var frames: [String: (CGRect, CGRect)] = [:]
        frames[key(.portrait)] = (tab(selected).frame, tab(other).frame)
        save("\(label)-00-portrait")
        for (index, orientation) in turns.enumerated() {
            try turn(to: orientation)
            let name = String(format: "%@-%02d-%@", label, index + 1, key(orientation))
            save(name)
            checkTabs(selected: selected, other: other, "after turn \(index + 1)")
            let now = (tab(selected).frame, tab(other).frame)
            if let before = frames[key(orientation)] {
                assertSame(now.0, before.0, "\(selected) sits where it sat before in \(key(orientation)), turn \(index + 1)")
                assertSame(now.1, before.1, "\(other) sits where it sat before in \(key(orientation)), turn \(index + 1)")
            } else {
                frames[key(orientation)] = now
            }
        }
    }

    /// The tab bar button with that title. iOS 27's tab bar shows each tab as a button with the tab's title.
    @MainActor private func tab(_ title: String) -> XCUIElement { app.tabButton(title) }

    private func key(_ orientation: UIDeviceOrientation) -> String {
        switch orientation {
        case .landscapeLeft: "left"
        case .landscapeRight: "right"
        default: "portrait"
        }
    }

    /// Whether the Spelers tab can be tapped: false while the live screen hides the tab bar. Only Spelers: the live
    /// screen's back button is called "Match" too.
    @MainActor private func tabBarShows() -> Bool {
        tab("Spelers").exists && tab("Spelers").isHittable
    }

    @MainActor private func window() -> XCUIElement { app.windows.firstMatch }

    /// Whether the window stands in that orientation: wider than high when turned, higher than wide upright.
    @MainActor private func windowIs(_ orientation: UIDeviceOrientation) -> Bool {
        let frame = window().frame
        return orientation.isLandscape ? frame.width > frame.height : frame.height > frame.width
    }

    /// Turns the phone, fails unless the window has the new orientation's shape within 5 s, then waits for the turn to
    /// settle. From one landscape side to the other the shape does not change, so that check passes at once there.
    @MainActor private func turn(to orientation: UIDeviceOrientation) throws {
        XCUIDevice.shared.orientation = orientation
        XCTAssertTrue(waitUntil { self.windowIs(orientation) }, "the window turned to \(key(orientation))")
        settle()
    }

    /// Skips the rest of the test, with the reason, when the screen does not turn (the Duo's outer screen in the
    /// simulator): turns it to the left, and back upright when it did turn.
    @MainActor private func skipUnlessTheScreenTurns() throws {
        XCTAssertTrue(window().appears(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        let turned = waitUntil { self.windowIs(.landscapeLeft) }
        XCUIDevice.shared.orientation = .portrait
        try XCTSkipUnless(turned, "this screen does not turn to landscape in the simulator (the Duo's outer screen); "
                          + "the upright checks ran, the turns are left to a phone that turns")
        XCTAssertTrue(waitUntil { self.windowIs(.portrait) }, "the window turned back upright")
        settle()
    }

    /// Waits until the turn's animation has ended, and fails when it does not within 5 s: the window's frame and, when
    /// the tab bar shows, the Spelers tab's frame read the same twice in a row.
    @MainActor private func settle() {
        var last: [CGRect] = []
        let settled = waitUntil(timeout: 5) {
            var now = [self.window().frame]
            let spelers = self.tab("Spelers")
            if spelers.exists { now.append(spelers.frame) }
            defer { last = now }
            return now == last
        }
        XCTAssertTrue(settled, "the screen settled after turning")
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func assertSame(_ a: CGRect, _ b: CGRect, _ message: String) {
        XCTAssertEqual(a.midX, b.midX, accuracy: 1, message)
        XCTAssertEqual(a.midY, b.midY, accuracy: 1, message)
        XCTAssertEqual(a.width, b.width, accuracy: 1, message)
        XCTAssertEqual(a.height, b.height, accuracy: 1, message)
    }

    @MainActor private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        }
        return condition()
    }

    @MainActor private func save(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        guard let folder = ProcessInfo.processInfo.environment["VERVANGING_SHOTS"], !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: url.appendingPathComponent("\(name).png"))
    }
}
