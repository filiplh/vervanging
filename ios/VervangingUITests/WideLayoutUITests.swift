import Vision
import XCTest

/// The wide layout for the iPhone Duo's inner screen (#105, #143, #179, plan decision #41): the setup shows the whole
/// plan in its own column beside the basisvijf and the rest of the setup (#305), and the live screen puts the boards beside the stat sheet, so
/// neither needs scrolling. A screen takes it from its window's size (at least 600 × 500 pt), never from the device
/// model, so the iPhone 17 Pro and the Duo's outer screen keep the phone layout.
///
/// ⚠ The Duo simulator boots folded, and its inner screen stays black (plan assumption A6): no simctl, Xcode or XCTest
/// call unfolds it, and its outer screen does not turn to landscape either. So the test that switches layouts lowers the
/// threshold through `VERVANGING_WIDE_LAYOUT_MIN` (debug builds only) and turns a phone that does turn (the iPhone 17
/// Pro) to landscape: the app then changes size mid-match the way an unfold does, and takes the wide layout from the
/// size it measures. Tests that need a turn or the real inner screen skip themselves where they cannot run.
///
/// Each test has its own storage folder (`VERVANGING_STORAGE_DIR`) and a fixed first seed (`VERVANGING_SEED`). With
/// `TEST_RUNNER_VERVANGING_SHOTS` set to a folder on the Mac, the tests save screenshots there, and with
/// `TEST_RUNNER_VERVANGING_APPEARANCE=dark` they run in dark mode. The checks wait for elements instead of reading them
/// at once.
final class WideLayoutUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!
    private var lastWissel = Date.distantPast

    private let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë"]
    private let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5"]
    /// Three more, for a full 15-player match.
    private let extraNames = ["Fleur", "Roos", "Saar"]
    private let extraNumbers = ["16", "17", "18"]

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] == "dark"
            ? .dark : .light
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("wide-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - The phone layout

    /// On a phone-sized screen (the iPhone 17 Pro, the Duo's outer screen) the plan grid sits under the setup at full
    /// width and the minutes sit above the court, as before #105. Also saves the screenshots for the PR.
    @MainActor
    func testAPhoneSizedScreenKeepsThePhoneLayout() throws {
        try plantRoster(12)
        launchOnSetup()
        try XCTSkipIf(isWideScreen(), "the Duo's inner screen takes the wide layout")
        app.tapBasis(Array(numbers.prefix(5)))
        save("setup-phone-top")
        let five = app.descendants(matching: .any)["setup.five"]
        reveal(five)
        let fiveFrame = five.frame
        let grid = app.descendants(matching: .any)["setup.grid"]
        XCTAssertGreaterThanOrEqual(grid.frame.minY, fiveFrame.maxY, "the plan sits under the basisvijf")
        XCTAssertFalse(app.descendants(matching: .any)["setup.bench"].exists, "no bench beside the board on a phone")
        reveal(grid)
        save("setup-phone-grid")
        XCTAssertLessThan(abs(grid.frame.minX - fiveFrame.minX), 40, "the grid sits in the same column as the setup")
        XCTAssertGreaterThan(grid.frame.width, 0.7 * window().frame.width, "the grid takes the whole width")

        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        tapWissel(expecting: "Blok 2 van 12")
        save("live-phone")
        XCTAssertTrue(isPhoneLive(), "the minutes table sits below the court")
    }

    // MARK: - Switching mid-match

    /// Turning the phone to landscape with the threshold lowered gives the app a wide window mid-match, as unfolding
    /// the Duo does: the live screen puts the minutes beside the court, the setup puts the plan grid beside the rest,
    /// and turning back gives the phone layout again. The block, the players and the minutes stay as they were.
    @MainActor
    func testASizeChangeMidMatchSwitchesTheLayoutAndKeepsTheMatch() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        app.tapBasis(Array(numbers.prefix(5)))
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        for block in 2...4 { tapWissel(expecting: "Blok \(block) van 12") }
        XCTAssertTrue(isPhoneLive())
        let before = matchState()
        XCTAssertEqual(before.court.count, 5)

        // A match detail stays open through the turn (#306), and Sluiten leads to the wide layout.
        app.buttons["live.plan"].tap()
        let plan = app.descendants(matching: .any)["live.plan.grid"]
        XCTAssertTrue(plan.appears(timeout: 5), "the plan opens over the match")

        // Wide: the minutes beside the court.
        try turnToLandscape()
        let close = app.buttons["live.detail.close"]
        XCTAssertTrue(close.appearsAndStill(timeout: 5) && plan.exists, "the plan stays open")
        close.tap()
        XCTAssertTrue(close.waitUntilGone(), "the plan closes")
        let isWide = waitUntil { self.isWideLive() }
        save("live-wide-landscape")
        XCTAssertTrue(isWide, "the minutes sit beside the court in a wide window")
        XCTAssertEqual(matchState(), before, "the same block, players and minutes after the switch")

        // The match goes on in the wide layout.
        tapWissel(expecting: "Blok 5 van 12")
        let afterWissel = matchState()
        XCTAssertNotEqual(afterWissel, before)

        // The setup in the wide layout: the plan grid beside the basisvijf.
        let back = app.navigationBars.buttons["Match"].firstMatch
        XCTAssertTrue(back.appears(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["setup.backToMatch"].appears(timeout: 5))
        let grid = app.descendants(matching: .any)["setup.grid"]
        let five = app.descendants(matching: .any)["setup.five"]
        XCTAssertTrue(grid.appears(timeout: 5), "the plan grid is in view without scrolling")
        XCTAssertTrue(five.appears(timeout: 5))
        XCTAssertGreaterThanOrEqual(grid.frame.minX, five.frame.maxX - 1, "the grid sits beside the basisvijf")
        save("setup-wide-landscape")
        app.buttons["setup.backToMatch"].tap()
        XCTAssertTrue(app.staticTexts["Blok 5 van 12"].appears(timeout: 5))

        // Back to a phone-sized window: the phone layout, the same match.
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitUntil { self.isPhoneLive() }, "the minutes table sits below the court again")
        XCTAssertEqual(matchState(), afterWissel, "the same block, players and minutes after switching back")
    }

    /// Without the lowered threshold, a phone turned to landscape keeps the phone layout: the window is wide but not
    /// tall enough for the wide layout.
    @MainActor
    func testALandscapePhoneKeepsThePhoneLayout() throws {
        try plantRoster(12)
        launchOnSetup()
        try XCTSkipIf(isWideScreen(), "the Duo's inner screen takes the wide layout")
        app.tapBasis(Array(numbers.prefix(5)))
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        try turnToLandscape()
        XCTAssertTrue(waitUntil { self.isPhoneLive() }, "a landscape phone keeps the minutes above the court")
    }

    /// The tabs on a phone-sized screen (#302): the iPhone 17 Pro has the app's bar at the bottom, where the system tab
    /// bar sat, upright and turned, also with the wide layout's threshold lowered so the turned phone takes the wide
    /// setup (the tabs follow their own threshold, the inner screen's 600 × 600 pt), with Start above it. The Duo's
    /// outer screen has the app's own rail on the right, clear of the setup's rows and of Start, with its safe area as
    /// it was. The live screen keeps the same tabs (#303): on the phone the Wissel bar sits above the bar, upright in
    /// the phone layout and turned in the wide one; on the Duo's outer screen the rail stays clear of the Wissel bar,
    /// the players on court and the minutes table.
    @MainActor
    func testThePhoneSizedScreensKeepTheirTabs() throws {
        try checkPhoneSizedTabs()
    }

    /// Exercise the tall return button even on a simulator set to the default text size.
    @MainActor
    func testThePhoneSizedScreensKeepTheirTabsAtTheLargestTextSize() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        try checkPhoneSizedTabs()
    }

    @MainActor private func checkPhoneSizedTabs() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        try XCTSkipIf(isWideScreen(), "the Duo's inner screen has the header or the rail")
        if app.isDuoOuterScreen {
            XCTAssertTrue(app.showsOwnTabs, "the Duo's outer screen shows the app's own tabs")
            let spelers = app.tabButton("Spelers").frame, match = app.tabButton("Match").frame
            XCTAssertLessThanOrEqual(spelers.maxY, match.minY + 1, "Spelers is above Match")
            let rail = spelers.union(match)
            let five = app.descendants(matching: .any)["setup.five"]
            reveal(five)
            XCTAssertLessThanOrEqual(five.frame.maxX, rail.minX + 1, "the setup's rows end left of the rail")
            let start = app.buttons["setup.start"]
            XCTAssertTrue(start.appears(timeout: 5))
            XCTAssertFalse(start.frame.intersects(rail), "Start is clear of the rail")
            save("tabs-setup-duo-outer")
            startTheMatch()
            XCTAssertTrue(app.tabButton("Match").isSelected, "Match stays selected on the live screen")
            let railOnLive = app.tabButton("Spelers").frame.union(app.tabButton("Match").frame)
            XCTAssertEqual(railOnLive.midX, rail.midX, accuracy: 1, "the rail stays where it sat on setup")
            XCTAssertEqual(railOnLive.midY, rail.midY, accuracy: 1, "the rail stays where it sat on setup")
            let actions = app.descendants(matching: .any)["live.actions"]
            XCTAssertTrue(actions.appears(timeout: 5))
            XCTAssertLessThanOrEqual(actions.frame.maxX, rail.minX + 1, "the Wissel bar ends left of the rail")
            for element in elements("live.court.") + minutesElements() {
                XCTAssertLessThanOrEqual(element.frame.maxX, rail.minX + 1, "\(element.identifier) ends left of the rail")
            }
            save("tabs-live-duo-outer")
            return
        }
        checkPhoneBar("upright")
        startTheMatch()
        checkPhoneBar("upright on the live screen", live: true)
        XCTAssertTrue(isPhoneLive(), "the phone layout upright")
        save("tabs-live-phone")
        let back = app.navigationBars.buttons["Match"].firstMatch
        XCTAssertTrue(back.appears(timeout: 5))
        back.tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        try turnToLandscape()
        XCTAssertTrue(waitUntil { abs(self.app.tabButton("Spelers").frame.midY - self.app.tabButton("Match").frame.midY) < 1 },
                      "turned, the tabs stay side by side")
        checkPhoneBar("turned")
        save("tabs-setup-phone-turned")
        // Terug naar de match is the first row of the left list, which makes its rows only as they come into view: a
        // swipe in the middle of the screen would scroll the plan instead (fix round 1 of #309).
        let setup = app.collectionViews.firstMatch
        let resume = app.buttons["setup.backToMatch"]
        for _ in 0..<8 where !resume.exists { setup.swipeDown(velocity: .fast) }
        tapInTheClear(resume, in: setup)
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5), "Terug naar de match opens the match")
        XCTAssertTrue(waitUntil { self.isWideLive() }, "the wide layout turned")
        checkPhoneBar("turned on the live screen", live: true)
        save("tabs-live-phone-turned")
    }

    /// Picks the basisvijf on setup and taps Start: the live screen at block 1.
    @MainActor private func startTheMatch() {
        app.tapBasis(Array(numbers.prefix(5)))
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
    }

    /// The phone's bar: read as a tab bar, the two tabs side by side at the bottom, and setup's Start bar above it, or
    /// with `live` the live screen's Wissel bar (#303), with Match selected.
    @MainActor private func checkPhoneBar(_ when: String, live: Bool = false) {
        let bar = app.tabBars.firstMatch
        XCTAssertTrue(bar.exists, "the phone's tabs read as a tab bar \(when)")
        XCTAssertTrue(bar.buttons["tabs.match"].exists, "Match is in it \(when)")
        let spelers = app.tabButton("Spelers").frame, match = app.tabButton("Match").frame
        XCTAssertEqual(spelers.midY, match.midY, accuracy: 1, "the tabs sit side by side \(when)")
        XCTAssertGreaterThan(bar.frame.minY, window().frame.maxY - 120, "the bar is at the bottom \(when)")
        let actions = app.descendants(matching: .any)[live ? "live.actions" : "setup.actions"]
        XCTAssertTrue(actions.appears(timeout: 5), "the screen's own bar is there \(when)")
        XCTAssertLessThanOrEqual(actions.frame.maxY, bar.frame.minY + 1, "the screen's own bar sits above the tabs \(when)")
        if live { XCTAssertTrue(app.tabButton("Match").isSelected, "Match is selected \(when)") }
    }

    // MARK: - The wide arrangement (#143)

    /// The turned wide live screen puts the boards and the court on the left, the stat sheet on the right, both from the
    /// top: the stat sheet in two halves side by side under one heading, so 15 players take eight rows, and the last
    /// action under it (#179). No minutes at a glance: the whole stat sheet is in view.
    @MainActor
    func testTheTurnedWideLiveScreenPutsTheWisselLeftAndTheMinutesRight() throws {
        try plantRoster(15)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        app.tapBasis(Array(numbers.prefix(5)))
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        tapWissel(expecting: "Blok 2 van 12")
        try turnToLandscape()
        XCTAssertTrue(waitUntil { self.isWideLive() }, "the minutes table sits beside the court")
        save("live-wide-turned-15")

        let left = span(wisselAndCourt()), right = span(minutesElements())
        XCTAssertLessThanOrEqual(left.maxX, right.minX, "the boards and the court sit left of the stat sheet")
        let heading = app.staticTexts["live.table.heading"]
        XCTAssertTrue(heading.exists, "the stat sheet has its heading")
        XCTAssertLessThan(abs(span([app.descendants(matching: .any)["live.timeBoard"]]).minY - heading.frame.minY), 30,
                          "both columns start at the top")
        let sorted = (numbers + extraNumbers).sorted { Int($0)! < Int($1)! }
        let first = tableRow(sorted[0]).frame, secondHalf = tableRow(sorted[8]).frame
        XCTAssertGreaterThan(secondHalf.minX, first.maxX, "the table's second half sits beside the first")
        XCTAssertLessThan(abs(secondHalf.minY - first.minY), 4, "both halves start level")
        XCTAssertLessThanOrEqual(heading.frame.maxY, first.minY, "the heading sits over the stat sheet")
        XCTAssertTrue(elements("live.overview.").isEmpty, "no minutes at a glance beside the whole stat sheet")
        let message = app.staticTexts["live.message"]
        XCTAssertTrue(message.exists)
        XCTAssertGreaterThanOrEqual(message.frame.minX, heading.frame.minX - 1,
                                    "the last action sits in the stat sheet's column")
        XCTAssertGreaterThanOrEqual(message.frame.minY, span(elements("live.minutes.")).maxY, "under the stat sheet")
    }

    // MARK: - The inner screen's sizes, in the debug canvas (#143)

    /// ⚠ The inner screen turned, 951 × 669 pt, with the safe area measured on the owner's screenshot of #140: the
    /// status bar sits in a column of about 83 pt on the right (with the time and the back button), so the navigation
    /// bar starts at the top (its title about 38 pt down, the page about 89 pt), and the Wissel bar ends about 31 pt
    /// above the bottom edge.
    private static let turnedCanvas = "951x669@0,0,31,83"
    /// ⚠ The inner screen upright, 669 × 951 pt; its safe area (a status bar and a home indicator) is a guess.
    private static let uprightCanvas = "669x951@50,0,20,0"

    /// Turned, 12 players: everything the coach needs during a match is in view at once, without scrolling, and nothing
    /// sits under the Wissel bar, also with In the zone chosen (Op de bank, Extra minuten and the note) and with a
    /// player uit (Terug and who came on). Every Uit and Terug is a target of its own of at least 44 × 44 pt.
    @MainActor
    func testTheTurnedInnerScreenShowsEveryStateWithoutScrollingFor12Players() throws {
        try checkInnerScreen(Self.turnedCanvas, players: 12, name: "turned-12")
    }

    @MainActor
    func testTheTurnedInnerScreenShowsEveryStateWithoutScrollingFor15Players() throws {
        try checkInnerScreen(Self.turnedCanvas, players: 15, name: "turned-15")
    }

    @MainActor
    func testTheUprightInnerScreenShowsEveryStateWithoutScrollingFor12Players() throws {
        try checkInnerScreen(Self.uprightCanvas, players: 12, name: "upright-12")
    }

    @MainActor
    func testTheUprightInnerScreenShowsEveryStateWithoutScrollingFor15Players() throws {
        try checkInnerScreen(Self.uprightCanvas, players: 15, name: "upright-15")
    }

    /// ⚠ The same with 15 players with names of about 20 letters (#152): every name stays on one line, cut with …, and
    /// still nothing needs scrolling or sits under the Wissel bar.
    @MainActor
    func testTheTurnedInnerScreenShowsEveryStateWithoutScrollingFor15LongNames() throws {
        try checkInnerScreen(Self.turnedCanvas, players: 15, name: "turned-15-long", long: true)
    }

    @MainActor
    func testTheUprightInnerScreenShowsEveryStateWithoutScrollingFor15LongNames() throws {
        try checkInnerScreen(Self.uprightCanvas, players: 15, name: "upright-15-long", long: true)
    }

    /// Lays the live screen out at the inner screen's size in the debug canvas (`VERVANGING_CANVAS`, debug builds), and
    /// checks the states one after the other.
    @MainActor private func checkInnerScreen(_ canvasSpec: String, players: Int, name: String, long: Bool = false) throws {
        if long { try plantLongNameRoster() } else { try plantRoster(players) }
        app.launchEnvironment["VERVANGING_CANVAS"] = canvasSpec
        if let shots = ProcessInfo.processInfo.environment["VERVANGING_CANVAS_SHOTS"] {
            app.launchEnvironment["VERVANGING_CANVAS_SHOTS"] = "\(shots)/\(name)"
        }
        launchOnSetup()
        app.tapBasis(Array(numbers.prefix(5)))
        // The turned canvas on a turned phone, so the phone's status bar does not take room at its top (the Duo has its
        // status bar on the side); the upright canvas on an upright phone. See `DebugCanvas`.
        tapReveal(app.buttons["setup.start"])
        let canvas = app.windows["debug.canvas"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the debug canvas shows the live screen")
        let width = Double(canvasSpec.prefix { $0 != "x" })!
        if canvasSpec.hasPrefix(Self.turnedCanvas.prefix(7)) { try turnForTheCanvas(canvas) }
        let scale = canvas.frame.width / width
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertTrue(waitUntil { self.isWideLive() }, "the inner screen takes the wide layout")

        // During a match: the time, the change with In the zone, the confirmation, the court, the minutes.
        assertWholeMatchInView(canvas, scale: scale, also: [], "\(name), during a match")
        save("inner-\(name)-match")

        // In the zone chosen, with Extra minuten: Op de bank, the switch and the note come in.
        let keep = try XCTUnwrap(elements("live.off.").first?.label)
        pick(keep, in: "live.zone.keep")
        let note = app.descendants(matching: .any)["live.zone.note"]
        XCTAssertTrue(note.appears(timeout: 5), "In the zone chosen")
        let extra = app.switches["live.zone.extra"]
        XCTAssertTrue(extra.appears(timeout: 5))
        extra.switches.firstMatch.tap()
        XCTAssertTrue(waitUntil { note.label.contains("extra blok") }, "Extra minuten on: \(note.label)")
        assertWholeMatchInView(canvas, scale: scale, also: ["live.zone.bench", "live.zone.extra", "live.zone.note"],
                               "\(name), In the zone with Extra minuten")
        save("inner-\(name)-zone")
        pick("Niemand", in: "live.zone.keep")
        XCTAssertTrue(waitUntil { !note.exists }, "In the zone cancelled")

        // A player on court uit: Terug in the table and who came on for the player under the court.
        let starter = try XCTUnwrap(elements("live.court.").first?.label)
        let number = String(starter.dropFirst().prefix { $0 != " " })
        // Uit and Terug sit in each row's menu since #175: the ⋯ button, then the item.
        let menu = app.buttons["live.menu.\(number)"]
        XCTAssertTrue(menu.appears(timeout: 5))
        menu.tap()
        let uit = app.buttons["live.uit.\(number)"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5))
        uit.tap()
        XCTAssertTrue(waitUntil { menu.label.hasPrefix("Terug:") }, "Terug for \(starter)")
        XCTAssertTrue(app.staticTexts["live.replaced.\(number)"].appears(timeout: 5), "who came on for \(starter)")
        assertWholeMatchInView(canvas, scale: scale, also: ["live.menu.\(number)", "live.replaced.\(number)"],
                               "\(name), a player uit")
        assertFullSizeTargets(scale: scale, name)
        save("inner-\(name)-uit")

        // The targets take their own taps: Terug answers.
        menu.tap()
        let terug = app.buttons["live.terug.\(number)"]
        XCTAssertTrue(terug.appearsAndStill(timeout: 5), "Terug in the menu of \(starter)")
        terug.tap()
        XCTAssertTrue(waitUntil { self.app.staticTexts["live.message"].label.contains("terug vanaf het volgende blok") },
                      "Terug was tapped")
    }

    /// Every element the coach needs is on the screen, inside the canvas and wholly above the Wissel bar, so nothing
    /// needs scrolling and nothing is covered.
    @MainActor private func assertWholeMatchInView(_ canvas: XCUIElement, scale: CGFloat, also ids: [String],
                                                   _ context: String) {
        let bar = app.descendants(matching: .any)["live.actions"]
        XCTAssertTrue(bar.appears(timeout: 5))
        let bounds = canvas.frame.insetBy(dx: -0.5, dy: -0.5)
        var all = matchElements()
        for id in ids {
            let element = app.descendants(matching: .any)[id]
            XCTAssertTrue(element.exists, "\(context): \(id) is there")
            all.append(element)
        }
        XCTAssertTrue(app.staticTexts["Blok 2 van 12"].isHittable, "\(context): the block is in view")
        // The boards in the Wisselbord look (#179): the substitution board keeps its heading, and both boards sit left
        // of the stat sheet.
        let boardHeading = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", "Bij de volgende wissel")).firstMatch
        XCTAssertTrue(boardHeading.exists, "\(context): the substitution board has its heading")
        all.append(boardHeading)
        XCTAssertTrue(elements("live.overview.").isEmpty, "\(context): no minutes at a glance beside the stat sheet")
        for element in all {
            let frame = element.frame
            XCTAssertTrue(bounds.contains(frame), "\(context): \(element.identifier) is inside the screen: \(frame)")
            XCTAssertLessThanOrEqual(frame.maxY, bar.frame.minY + 0.5,
                                     "\(context): \(element.identifier) sits above the Wissel bar (\(frame.maxY) > \(bar.frame.minY))")
        }
        for button in elements("live.menu.") {
            XCTAssertTrue(button.isHittable, "\(context): \(button.identifier) can be tapped")
        }
        // Every name on one line (#152), and nothing in the left column runs into the minutes beside it.
        let heading = app.staticTexts["Op het veld"].firstMatch
        XCTAssertTrue(heading.exists, "\(context): Op het veld is there")
        assertOneLine(elements("live.off.") + elements("live.on.") + elements("live.minutes."),
                      line: heading.frame.height, rowPadding: 4 * scale, context)
        // In the lineups each name sits under its jersey (#306), at most 46 pt.
        assertOneLine(elements("live.court.") + elements("live.next."), line: heading.frame.height,
                      rowPadding: (4 + 46) * scale, context)
        let rightColumn = elements("live.minutes.").map(\.frame.minX).min() ?? .infinity
        let boards = [app.descendants(matching: .any)["live.timeBoard"], app.descendants(matching: .any)["live.changeBoard"]]
        for element in boards + wisselAndCourt() + ids.map({ app.descendants(matching: .any)[$0] }) where element.exists {
            guard !element.identifier.hasPrefix("live.menu.") else { continue }
            XCTAssertLessThanOrEqual(element.frame.maxX, rightColumn + 0.5,
                                     "\(context): \(element.identifier) stays in its column (\(element.frame))")
        }
    }

    /// No name row is taller than one line (plus its own padding): two lines would be about twice the line height. Each
    /// row still carries the whole name, "#4 Anne-Sophie Vermeulen", for VoiceOver.
    @MainActor private func assertOneLine(_ rows: [XCUIElement], line: CGFloat, rowPadding: CGFloat, _ context: String) {
        XCTAssertFalse(rows.isEmpty, context)
        let whole = Set(longNames.indices.map { "#\(longNumbers[$0]) \(longNames[$0])" }
                        + (names + extraNames).indices.map { "#\((numbers + extraNumbers)[$0]) \((names + extraNames)[$0])" })
        for row in rows {
            let height = row.frame.height
            XCTAssertLessThanOrEqual(height, 1.5 * line + rowPadding,
                                     "\(context): \(row.identifier) is on one line (\(height) pt; a line is \(line) pt)")
            XCTAssertTrue(whole.contains(row.label), "\(context): \(row.label) is the whole name")
        }
    }

    /// Every setup row in the clear `area` shows its name on one line (#152, #226): the system's text recognition reads
    /// the row's screenshot, and every piece of text it finds (the rugnummer and the name, the minutes, the check mark)
    /// shares one band across the row. A name that wraps puts its second line under the first, where no band crosses
    /// both. It reads the text rather than the row's height, so a row may be as tall as its target needs (44 pt).
    /// Rows partly outside `area` (under a bar, off the screen) are left out; each row still carries the whole name,
    /// "#4 Anne-Sophie Vermeulen", for VoiceOver.
    @MainActor private func assertOneLineOfText(_ rows: [XCUIElement], within area: CGRect, _ context: String) throws {
        XCTAssertFalse(rows.isEmpty, context)
        let whole = Set(longNames.indices.map { "#\(longNumbers[$0]) \(longNames[$0])" }
                        + (names + extraNames).indices.map { "#\((numbers + extraNumbers)[$0]) \((names + extraNames)[$0])" })
        var read = 0
        for row in rows {
            let label = row.label
            XCTAssertTrue(whole.contains(label), "\(context): \(label) is the whole name")
            guard area.insetBy(dx: -0.5, dy: -0.5).contains(row.frame) else { continue }
            let shot = row.screenshot()
            let pieces = try recognizedText(shot)
            let shown = pieces.map(\.text)
            let name = String(label.drop { $0 != " " }.dropFirst())
            let start = folded(String(name.prefix(3)))
            let onOneLine = Self.shareOneBand(pieces.map(\.box))
            if !onOneLine || !shown.contains(where: { folded($0).contains(start) }) {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = "\(context): \(row.identifier) at \(row.frame)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertTrue(shown.contains { folded($0).contains(start) },
                          "\(context): \(row.identifier) shows \(name), recognized \(shown)")
            XCTAssertTrue(onOneLine, "\(context): \(row.identifier) is on one line, recognized \(pieces)")
            read += 1
        }
        XCTAssertGreaterThan(read, 0, "\(context): at least one row is in the clear to be read")
    }

    /// Every Aanwezig row wholly inside `area` shows its whole name, over two lines where it needs them (round 1 of #322;
    /// these rows were held to one line before, #152).
    @MainActor private func assertWholeNames(_ rows: [XCUIElement], within area: CGRect, _ context: String) throws {
        var read = 0
        for row in rows where area.insetBy(dx: -0.5, dy: -0.5).contains(row.frame) {
            let name = String(row.label.drop { $0 != " " }.dropFirst())
            XCTAssertTrue(longNames.contains(name), "\(context): \(row.label) is the whole name")
            let (shown, text) = try row.showsWhole(name)
            XCTAssertTrue(shown, "\(context): \(row.identifier) shows \(name) whole, read \(text)")
            read += 1
        }
        XCTAssertGreaterThan(read, 0, "\(context): at least one row is in the clear to be read")
    }

    /// Whether one horizontal band crosses every box: the lowest top lies above the highest bottom.
    private static func shareOneBand(_ boxes: [CGRect]) -> Bool {
        guard let top = boxes.map(\.maxY).min(), let bottom = boxes.map(\.minY).max() else { return false }
        return bottom < top
    }

    /// The pieces of text the system recognizes in a screenshot, each with its box (Vision's unit square). Vision's
    /// synchronous request, as in SetupUITests: an async test that fails with `continueAfterFailure` off hangs in its
    /// tear-down. The image is drawn upright first, so a turned phone's screenshot reads the right way round.
    @MainActor private func recognizedText(_ shot: XCUIScreenshot) throws -> [(text: String, box: CGRect)] {
        try recognizedText(shot.image)
    }

    private func recognizedText(_ picture: UIImage) throws -> [(text: String, box: CGRect)] {
        let format = UIGraphicsImageRendererFormat()
        format.scale = picture.scale
        let upright = UIGraphicsImageRenderer(size: picture.size, format: format).image { _ in picture.draw(at: .zero) }
        let image = try XCTUnwrap(upright.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { piece in
            piece.topCandidates(1).first.map { (text: $0.string, box: piece.boundingBox) }
        }
    }

    /// The part of the screen where a setup row shows clear of the bars: under the navigation bar, above the Start bar
    /// and the tab bar.
    @MainActor private func clearSetupArea() -> CGRect {
        var top = window().frame.minY, bottom = window().frame.maxY
        let nav = app.navigationBars["Match"]
        if nav.exists { top = max(top, nav.frame.maxY) }
        for bar in [app.descendants(matching: .any)["setup.actions"], app.tabBars.firstMatch] where bar.exists {
            bottom = min(bottom, bar.frame.minY)
        }
        return CGRect(x: window().frame.minX, y: top, width: window().frame.width, height: max(0, bottom - top))
    }

    private func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Every row's menu with Uit or Terug (#175) is at least 44 × 44 pt on the inner screen, and no two overlap.
    @MainActor private func assertFullSizeTargets(scale: CGFloat, _ context: String) {
        let frames = elements("live.menu.").map { ($0.identifier, $0.frame) }
        XCTAssertFalse(frames.isEmpty)
        for (id, frame) in frames {
            XCTAssertGreaterThanOrEqual(frame.width / scale, 43.5, "\(context): \(id) is \(frame.width / scale) pt wide")
            XCTAssertGreaterThanOrEqual(frame.height / scale, 43.5, "\(context): \(id) is \(frame.height / scale) pt tall")
        }
        for (i, a) in frames.enumerated() {
            for b in frames[(i + 1)...] {
                let overlap = a.1.intersection(b.1)
                XCTAssertTrue(overlap.isNull || overlap.width * overlap.height < 0.5, "\(context): \(a.0) and \(b.0) overlap")
            }
        }
    }

    /// Picks an option in one of the zone's menus.
    @MainActor private func pick(_ option: String, in id: String) {
        let menu = app.buttons[id]
        XCTAssertTrue(menu.appears(timeout: 5))
        menu.tap()
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'live.')", option)).firstMatch
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(option) in the menu")
        item.tap()
    }

    // MARK: - Start always in view (#150)

    /// ⚠ On the phone layout with 15 players with long names, Start sits in a bar pinned above the tab bar: in view
    /// without scrolling at the top of the setup, and the list scrolls its last plan row fully above the bar. Start
    /// keeps its rules: off without a basisvijf, on with one, and it opens the live screen.
    @MainActor
    func testStartStaysInViewOnThePhoneWithFifteenLongNames() throws {
        try plantLongNameRoster()
        launchOnSetup()
        try XCTSkipIf(isWideScreen(), "the Duo's inner screen takes the wide layout")
        let start = app.buttons["setup.start"]
        let bar = app.descendants(matching: .any)["setup.actions"]
        XCTAssertTrue(start.appears(timeout: 5))
        XCTAssertTrue(bar.appears(timeout: 5))
        XCTAssertTrue(start.isHittable, "Start is in view without scrolling")
        XCTAssertFalse(start.isEnabled, "no basisvijf yet")
        let tabBar = app.tabBars.firstMatch
        if tabBar.exists { XCTAssertLessThanOrEqual(bar.frame.maxY, tabBar.frame.minY + 1, "the bar sits above the tabs") }
        app.openAttendance()
        try assertWholeNames(attendanceRows(), within: app.attendanceArea, "Aanwezig on the phone")
        save("setup-phone-attendance-long-names")
        app.closeAttendance()
        app.tapBasis(["4", "5", "6", "7", "8"])

        // Down to the end of the list: the whole plan sits above the bar.
        for _ in 0..<12 { app.swipeUp(velocity: .fast) }
        let grid = app.descendants(matching: .any)["setup.grid"]
        XCTAssertTrue(grid.appears(timeout: 5))
        XCTAssertTrue(waitUntil { grid.frame.maxY <= bar.frame.minY }, "the last plan row scrolls fully above the bar")
        XCTAssertEqual(planRows().count, 15)
        let lastRow = try XCTUnwrap(planRows().max { $0.frame.maxY < $1.frame.maxY })
        XCTAssertLessThanOrEqual(lastRow.frame.maxY, bar.frame.minY, "\(lastRow.label) sits above the bar")
        try assertOneLineOfText(planRows(), within: clearSetupArea(), "the plan on the phone")
        save("setup-phone-start-bar-end")

        // Back to the top: Start is still in view, now on.
        for _ in 0..<12 { app.swipeDown(velocity: .fast) }
        let firstJersey = app.buttons["setup.starter.\(longNumbers.sorted { Int($0)! < Int($1)! }[0])"]
        XCTAssertTrue(waitUntil { firstJersey.isHittable }, "back at the top of the setup")
        XCTAssertTrue(start.isHittable, "Start is in view at the top")
        XCTAssertTrue(start.isEnabled, "Start is on with a basisvijf")
        save("setup-phone-start-bar-top")
        start.tap()
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "Start opens the live screen")
    }

    /// ⚠ The same on the wide layout (a turned iPhone 17 Pro with the threshold lowered, as the Duo's inner screen):
    /// Start sits in a bar under the plan column, in view without scrolling, and the plan scrolls fully above it.
    @MainActor
    func testStartStaysInViewInTheWideLayoutWithFifteenLongNames() throws {
        try plantLongNameRoster()
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        try turnToLandscape()
        let planList = planColumn()
        XCTAssertTrue(waitUntil { planList.exists }, "the wide setup has its plan column")
        let setupList = app.collectionViews.firstMatch
        let start = app.buttons["setup.start"]
        let bar = app.descendants(matching: .any)["setup.actions"]
        XCTAssertTrue(start.appears(timeout: 5))
        XCTAssertTrue(bar.appears(timeout: 5))
        XCTAssertTrue(start.isHittable, "Start is in view without scrolling")
        XCTAssertFalse(start.isEnabled, "no basisvijf yet")
        XCTAssertGreaterThanOrEqual(bar.frame.minX, setupList.frame.maxX - 1, "the bar sits under the plan column")
        app.openAttendance()
        try assertWholeNames(attendanceRows(), within: app.attendanceArea, "Aanwezig on the wide layout")
        app.closeAttendance()
        app.tapBasis(["4", "5", "6", "7", "8"])
        XCTAssertTrue(waitUntil { start.isEnabled }, "Start is on with a basisvijf")
        XCTAssertTrue(start.isHittable, "Start is still in view")
        try assertOneLineOfText(planRows(), within: clearSetupArea(), "the plan on the wide layout")
        save("setup-wide-start-bar-top")

        let grid = app.descendants(matching: .any)["setup.grid"]
        XCTAssertTrue(grid.appears(timeout: 5))
        // Dragged beside the plan, above the Start bar: a swipe in the middle of the column starts on the bar, which has the
        // page behind it and keeps its touches.
        for _ in 0..<12 where grid.frame.maxY > bar.frame.minY { drag(by: -200, toReveal: grid, in: planList) }
        XCTAssertTrue(waitUntil { grid.frame.maxY <= bar.frame.minY }, "the last plan row scrolls fully above the bar")
        let lastRow = try XCTUnwrap(planRows().max { $0.frame.maxY < $1.frame.maxY })
        XCTAssertLessThanOrEqual(lastRow.frame.maxY, bar.frame.minY, "\(lastRow.label) sits above the bar")
        XCTAssertTrue(start.isHittable, "Start is in view at the end of the plan")
        save("setup-wide-start-bar-end")
        start.tap()
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "Start opens the live screen")
    }

    /// Turning to the wide layout and back leaves no animation unfinished (#253): after each turn the next action goes
    /// ahead as soon as the app is idle, instead of waiting out XCTest's 60 s limit for animations that never end. The
    /// setup list was rebuilt at each switch, and in about one turn in six the old list went while the turn still
    /// animated its bottom edge effect, so that animation never ended. A turn does not always land that way, so the
    /// test turns ten times each way. ⚠ Before the fix it caught the fault in most runs, not all (it is about timing).
    @MainActor
    func testTurningToTheWideLayoutAndBackLeavesTheAppIdle() throws {
        try plantLongNameRoster()
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        let title = app.navigationBars["Match"]
        for turn in 1...10 {
            try turnToLandscape()
            XCTAssertTrue(waitUntil { self.planColumn().exists }, "turn \(turn): the wide setup has its plan column")
            assertNextActionIsNotHeldUp(on: title, "turn \(turn) to the wide layout")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(waitUntil { self.window().frame.height > self.window().frame.width }, "turn \(turn): upright")
            XCTAssertTrue(waitUntil { !self.planColumn().exists }, "turn \(turn): back to the phone layout")
            assertNextActionIsNotHeldUp(on: title, "turn \(turn) back to the phone layout")
        }
    }

    /// Times one harmless action (a press on the navigation bar, which XCTest only sends once the app is idle): with an
    /// animation that never ends it takes XCTest's whole 60 s idle limit, otherwise a second or two.
    @MainActor private func assertNextActionIsNotHeldUp(on bar: XCUIElement, _ context: String) {
        XCTAssertTrue(bar.appears(timeout: 5), "\(context): the navigation bar")
        let started = Date()
        bar.press(forDuration: 0.05)
        let took = Date().timeIntervalSince(started)
        XCTAssertLessThan(took, 30, "\(context): the next action waited \(Int(took)) s for the app to go idle")
    }

    /// The top of the tab bar where it floats over the element's column, or the window's bottom.
    @MainActor private func clearBottom(for element: XCUIElement) -> CGFloat {
        let tabBar = app.tabBars.firstMatch
        guard tabBar.exists, tabBar.frame.minX < element.frame.maxX, tabBar.frame.maxX > element.frame.minX else {
            return window().frame.maxY
        }
        return tabBar.frame.minY
    }

    /// The wide setup's plan column (#179): the scroll view that holds the plan.
    @MainActor private func planColumn() -> XCUIElement {
        app.scrollViews["setup.planColumn"]
    }

    @MainActor private func planRows() -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.row.'")).allElementsBoundByIndex
    }

    /// The Aanwezig rows the list has laid out (it lays out only those near the screen).
    @MainActor private func attendanceRows() -> [XCUIElement] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.present.'")).allElementsBoundByIndex
    }

    // MARK: - The keyboard for Tegenstander (#143)

    /// On the phone layout, Klaar above the keyboard hides it and keeps what was typed, and dragging the setup down
    /// hides it too.
    @MainActor
    func testKlaarAndScrollingHideTheOpponentKeyboardOnThePhone() throws {
        try checkOpponentKeyboard(wide: false)
    }

    /// The same on the wide layout, where Tegenstander sits in the left list.
    @MainActor
    func testKlaarAndScrollingHideTheOpponentKeyboardInTheWideLayout() throws {
        try checkOpponentKeyboard(wide: true)
    }

    @MainActor private func checkOpponentKeyboard(wide: Bool) throws {
        try plantRoster(12)
        if wide { app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0" }
        launchOnSetup()
        if wide {
            try turnToLandscape()
            XCTAssertTrue(waitUntil { self.planColumn().exists }, "the wide setup has its plan column")
        }
        // The list Tegenstander sits in: the only list, on the phone and on the wide layout (where the plan sits beside
        // it in a column of its own).
        let list = app.collectionViews.firstMatch
        let field = app.textFields["setup.opponent"]
        let keyboard = app.keyboards.firstMatch
        let done = app.buttons["setup.keyboardDone"]

        reveal(field, in: list)
        let restingMatch = app.isDuoOuterScreen ? app.tabButton("Match").frame : nil
        field.tap()
        XCTAssertTrue(keyboard.appears(timeout: 5), "the keyboard is up")
        field.typeText("Ajax")
        XCTAssertTrue(done.appears(timeout: 5), "Klaar sits above the keyboard")
        // The Start bar steps aside while typing, so it never sits on Klaar's toolbar (#150).
        let start = app.buttons["setup.start"]
        XCTAssertTrue(waitUntil { !start.exists }, "the Start bar leaves while typing")
        save(wide ? "setup-wide-keyboard-typing" : "setup-phone-keyboard-typing")
        if restingMatch != nil {
            // The prediction strip above the keys covers part of the screen outside the keyboard's reported frame.
            for title in ["Spelers", "Match"] {
                XCTAssertTrue(app.waitUntilTabCanBeTapped(title), "\(title) is reachable while typing")
                XCTAssertLessThanOrEqual(app.tabButton(title).frame.maxY, done.frame.maxY,
                                         "\(title) stays above the keyboard and its prediction strip")
            }
        }
        XCTAssertTrue(done.isHittable, "Klaar is free to tap")
        done.tap()
        XCTAssertTrue(waitUntil { !keyboard.exists }, "Klaar hides the keyboard")
        XCTAssertTrue(waitUntil { start.exists && start.isHittable }, "the Start bar is back")
        if let restingMatch {
            XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"))
            XCTAssertEqual(app.tabButton("Match").frame.midY, restingMatch.midY, accuracy: 1)
            XCTAssertTrue(app.tabButton("Match").isSelected)
        }
        XCTAssertEqual(field.value as? String, "Ajax", "what was typed stays")
        save(wide ? "setup-wide-keyboard-klaar" : "setup-phone-keyboard-klaar")

        reveal(field, in: list)
        field.tap()
        XCTAssertTrue(keyboard.appears(timeout: 5), "the keyboard is up again")
        // ⚠ On the iPhone Duo simulator's outer screen no keys come up, only the bar with Klaar: the keyboard is laid out
        // below the screen (245 pt tall at y 722 on a 678 pt screen, #265, seen on 9 Dec 2026; whether the outer screen
        // does this or the simulator types from the Mac's keyboard is not known), so a drag has no keyboard to pull
        // down. Decided before the drag, from the screen and where the keyboard is; on every other screen the drag must
        // hide the keyboard.
        let noKeysOnScreen = !keyboard.exists || keyboard.frame.minY >= phoneWindow().frame.maxY
        try XCTSkipIf(app.isDuoOuterScreen && noKeysOnScreen, "the iPhone Duo's outer screen shows no keyboard on screen "
                      + "in the simulator (\(keyboard.exists ? "\(keyboard.frame)" : "none")), only Klaar, so there is "
                      + "no keyboard to drag down")
        let from = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
        let to = list.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1.0))
        from.press(forDuration: 0.05, thenDragTo: to)
        XCTAssertTrue(waitUntil { !keyboard.exists }, "dragging the setup down hides the keyboard")

        if restingMatch != nil {
            // A rail centred in just the space above the keyboard can put Spelers under the system status icons.
            // XCUITest still reports it as hittable there, so check the tap itself.
            reveal(field, in: list)
            field.tap()
            XCTAssertTrue(done.appearsAndStill(timeout: 5))
            app.tabButton("Spelers").tap()
            XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5))
            XCTAssertTrue(keyboard.waitUntilGone())
        }
    }

    /// The layout is taken from the window, so it does not change while the page scrolls (on the inner screen the
    /// navigation bar shrank mid-scroll and the live screen swapped layouts, #143). The threshold sits between the
    /// room between the bars (about 270 pt on a turned phone) and the window (402 pt): measured on the window, the wide
    /// layout holds at the top and all through the scroll.
    @MainActor
    func testScrollingKeepsTheLayout() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x380"
        launchOnSetup()
        app.tapBasis(Array(numbers.prefix(5)))
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        try turnToLandscape()
        XCTAssertTrue(waitUntil { self.isWideLive() }, "a window taller than the threshold takes the wide layout")
        for _ in 0..<3 {
            app.swipeUp(velocity: .slow)
            XCTAssertTrue(isWideLive(), "the wide layout holds while scrolling down")
        }
        for _ in 0..<3 {
            app.swipeDown(velocity: .slow)
            XCTAssertTrue(isWideLive(), "the wide layout holds while scrolling back up")
        }
    }

    /// The wide setup sets its two columns apart and starts both at the top: a clear gap between the basisvijf's board
    /// and the plan's, and the plan's heading level with the schema, right under a small title.
    @MainActor
    func testTheWideSetupSetsItsColumnsApartAndStartsThePlanAtTheTop() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        launchOnSetup()
        app.tapBasis(Array(numbers.prefix(5)))
        try turnToLandscape()
        let grid = app.descendants(matching: .any)["setup.grid"]
        let jersey = app.buttons["setup.starter.11"]
        XCTAssertTrue(waitUntil { grid.exists && jersey.exists && grid.frame.minX >= jersey.frame.maxX },
                      "the plan grid sits beside the basisvijf")
        save("setup-wide-turned")
        // The plan board's edge sits 10 pt left of the grid, the basisvijf's 12 pt right of the last jersey; the cards
        // touched before #143.
        XCTAssertGreaterThanOrEqual(grid.frame.minX - jersey.frame.maxX, 44, "a clear gap between the two cards")
        let plan = app.staticTexts["Plan"].firstMatch
        let schema = app.buttons["Gelijke minuten"].firstMatch
        XCTAssertTrue(plan.appears(timeout: 5))
        XCTAssertTrue(schema.appears(timeout: 5))
        XCTAssertLessThan(abs(plan.frame.minY - schema.frame.minY), 12, "the plan starts level with the left column")
        let bar = app.navigationBars["Match"]
        XCTAssertTrue(bar.appears(timeout: 5))
        XCTAssertLessThan(plan.frame.minY - bar.frame.maxY, 60, "no empty band between the title and the plan")
    }

    // MARK: - The setup on the inner screen, in the debug canvas (#179)

    /// ⚠ Turned, 12 players: the whole plan sits between the navigation bar and the Start bar, beside the table, with
    /// no scrolling, and its rows still take their taps. There is room for rows taller than the least (about 30 pt),
    /// so they are not squeezed further than the room needs.
    @MainActor
    func testTheTurnedInnerScreenShowsTheWholePlanFor12Players() throws {
        try checkInnerSetup(Self.turnedCanvas, players: 12, name: "turned-12", leastRow: 28)
    }

    @MainActor
    func testTheTurnedInnerScreenShowsTheWholePlanFor15Players() throws {
        try checkInnerSetup(Self.turnedCanvas, players: 15, name: "turned-15")
    }

    /// ⚠ Upright there is room for the phone's 44 pt rows, even with 15 players.
    @MainActor
    func testTheUprightInnerScreenShowsTheWholePlanFor12Players() throws {
        try checkInnerSetup(Self.uprightCanvas, players: 12, name: "upright-12", fullRows: true)
    }

    @MainActor
    func testTheUprightInnerScreenShowsTheWholePlanFor15Players() throws {
        try checkInnerSetup(Self.uprightCanvas, players: 15, name: "upright-15", fullRows: true)
    }

    /// ⚠ The same with 15 long names: every name on one line, cut with …, and the whole plan still in view.
    @MainActor
    func testTheTurnedInnerScreenShowsTheWholePlanFor15LongNames() throws {
        try checkInnerSetup(Self.turnedCanvas, players: 15, name: "turned-15-long", long: true)
    }

    /// Lays the setup out at the inner screen's size in the debug canvas (`VERVANGING_CANVAS` with
    /// `VERVANGING_CANVAS_SETUP=1`), picks a basisvijf, checks that every plan row is in view at once, swaps two rows,
    /// and starts the match with Start.
    @MainActor private func checkInnerSetup(_ canvasSpec: String, players: Int, name: String, long: Bool = false,
                                            fullRows: Bool = false, leastRow: CGFloat = 23.5) throws {
        if long { try plantLongNameRoster() } else { try plantRoster(players) }
        app.launchEnvironment["VERVANGING_CANVAS"] = canvasSpec
        app.launchEnvironment["VERVANGING_CANVAS_SETUP"] = "1"
        if let shots = ProcessInfo.processInfo.environment["VERVANGING_CANVAS_SHOTS"] {
            app.launchEnvironment["VERVANGING_CANVAS_SHOTS"] = "\(shots)/setup-\(name)"
        }
        launchOnSetup()
        if canvasSpec == Self.uprightCanvas { try skipWhereTheScreenCutsTheUprightCanvas() }
        let canvas = app.windows["debug.canvas.setup"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the debug canvas shows the setup")
        let width = Double(canvasSpec.prefix { $0 != "x" })!
        if canvasSpec == Self.turnedCanvas { try turnForTheCanvas(canvas) }
        let scale = canvas.frame.width / width
        let roster = long ? longNumbers : Array((numbers + extraNumbers).prefix(players))
        app.tapBasis(Array(roster.sorted { Int($0)! < Int($1)! }.prefix(5)))
        let grid = app.descendants(matching: .any)["setup.grid"]
        XCTAssertTrue(grid.appears(timeout: 5), "the plan is there with a basisvijf")
        XCTAssertTrue(waitUntil { self.planRows().count == players }, "a row for each of the \(players) players")
        let bar = app.descendants(matching: .any)["setup.actions"]
        let start = app.buttons["setup.start"]
        XCTAssertTrue(bar.appears(timeout: 5))
        // Start in view: `isHittable` says no for the bar's buttons in the scaled canvas window, so its frame is read
        // here, and at the end a tap on that spot must start the match (PR #235 review).
        XCTAssertTrue(waitUntil { start.isEnabled }, "Start is on with a basisvijf")
        XCTAssertTrue(canvas.frame.insetBy(dx: -0.5, dy: -0.5).contains(start.frame), "Start is in view: \(start.frame)")
        // The plan sits beside the basisvijf and the bench and starts near the top.
        for id in ["setup.five", "setup.bench"] {
            let part = app.descendants(matching: .any)[id]
            XCTAssertTrue(part.appears(timeout: 5), "\(name): \(id) is there")
            XCTAssertGreaterThanOrEqual(grid.frame.minX, part.frame.maxX, "the plan sits beside \(id)")
        }
        let navBar = app.navigationBars["Match"]
        XCTAssertTrue(navBar.exists)
        // Settled: the rows take the pitch that fits after one more layout pass.
        XCTAssertTrue(waitUntil { self.planRows().allSatisfy { $0.frame.maxY <= bar.frame.minY + 0.5 } },
                      "\(name): the plan's last row sits above the Start bar")
        let bounds = canvas.frame.insetBy(dx: -0.5, dy: -0.5)
        let rows = planRows().sorted { $0.frame.minY < $1.frame.minY }
        for row in rows {
            XCTAssertTrue(bounds.contains(row.frame), "\(name): \(row.identifier) is inside the screen: \(row.frame)")
            XCTAssertGreaterThanOrEqual(row.frame.minY, navBar.frame.maxY - 0.5, "\(name): \(row.identifier) under the bar")
            XCTAssertLessThanOrEqual(row.frame.maxY, bar.frame.minY + 0.5, "\(name): \(row.identifier) above Start")
            // The least row is 24 pt with a 2 pt gap; upright there is room for the phone's 36 pt row and 8 pt gap.
            XCTAssertGreaterThanOrEqual(row.frame.height / scale, fullRows ? 35.5 : leastRow,
                                        "\(name): \(row.identifier) is \(row.frame.height / scale) pt tall")
        }
        for (a, b) in zip(rows, rows.dropFirst()) {
            XCTAssertLessThanOrEqual(a.frame.maxY, b.frame.minY + 0.5, "\(name): \(a.identifier) and \(b.identifier) overlap")
            if fullRows {
                XCTAssertEqual((b.frame.minY - a.frame.minY) / scale, 44, accuracy: 1, "\(name): 44 pt from row to row")
            }
        }
        // Every row was checked above to sit inside the canvas, under the navigation bar and above Start.
        try assertOneLineOfText(planRows(), within: canvas.frame, "\(name): the plan")
        // The block numbers stay apart, also in the narrow plan column upright, where they once ran into "101112".
        let blocks = (1...12).map { app.staticTexts["setup.block.\($0)"] }
        XCTAssertTrue(blocks.allSatisfy(\.exists), "\(name): the twelve block numbers")
        for (a, b) in zip(blocks, blocks.dropFirst()) {
            XCTAssertLessThanOrEqual(a.frame.maxX, b.frame.minX + 0.5,
                                     "\(name): \(a.identifier) runs into \(b.identifier): \(a.frame), \(b.frame)")
        }
        save("inner-setup-\(name)")

        // The rows take their own taps, also where they are less tall: two starters swap. (`isHittable` says no for
        // the rows in the turned canvas window, as for Start, so the taps themselves are the check.)
        let first = rows[0], second = rows[1]
        first.tap()
        XCTAssertTrue(waitUntil { first.isSelected }, "\(name): the first row is picked")
        second.tap()
        let message = app.staticTexts["setup.message"]
        XCTAssertTrue(waitUntil { message.exists && message.label.hasSuffix("geruild.") }, "\(name): the two rows swapped")

        // Start takes its tap where it is drawn: a tap on the middle of its frame (not on the element, which XCUITest
        // would only reach through `isHittable`) lands on whatever is on top there, so anything covering Start fails
        // here. The match starts: the setup's canvas closes and the live screen's opens on block 1.
        start.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let live = app.windows["debug.canvas"]
        XCTAssertTrue(live.appears(timeout: 10), "\(name): Start opens the live screen in its canvas")
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5), "\(name): the match starts at block 1")
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "\(name): with Wissel")
        XCTAssertTrue(waitUntil { !canvas.exists }, "\(name): the setup's canvas closes")
    }

    // MARK: - Opstelling on every layout (#305)

    /// ⚠ The inner screen upright and turned, in the whole-app debug canvas (a stand-in, not an unfolded Duo), with 15 long
    /// names: the basisvijf and the bench stand beside the whole plan, Start under it, and the sheet Aanwezig opens over
    /// both. A tap on the bench asks who makes room. From a running match setup leads back to it. Saves the screenshots
    /// for the PR; `TEST_RUNNER_VERVANGING_TEXT_SIZE` runs it at another text size, where the plan may scroll.
    @MainActor
    func testTheUprightInnerScreenShowsTheLineupBesideThePlan() throws {
        try checkInnerLineup(Self.uprightCanvas, name: "upright")
    }

    @MainActor
    func testTheTurnedInnerScreenShowsTheLineupBesideThePlan() throws {
        try skipWhereTheScreenDoesNotTurn()
        XCUIDevice.shared.orientation = .landscapeLeft
        try checkInnerLineup(Self.turnedCanvas, name: "turned")
    }

    @MainActor private func checkInnerLineup(_ spec: String, name: String) throws {
        try plantLongNameRoster()
        let size = ProcessInfo.processInfo.environment["VERVANGING_TEXT_SIZE"]
        if let size { setTextSize(size) }
        app.launchEnvironment["VERVANGING_CANVAS"] = spec
        app.launchEnvironment["VERVANGING_CANVAS_ROOT"] = "1"
        app.launch()
        let canvas = app.windows["debug.canvas.root"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the canvas opens")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        if spec == Self.uprightCanvas { try skipWhereTheScreenCutsTheUprightCanvas() }
        canvas.waitUntilStill()
        app.tabButton("Match").tapMiddle()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        let start = app.buttons["setup.start"]
        XCTAssertTrue(start.appears(timeout: 5))
        XCTAssertFalse(start.isEnabled, "\(name): no basisvijf yet")
        save("inner-lineup-\(name)-1-open")
        app.openAttendance()
        save("inner-lineup-\(name)-2-attendance")
        for number in ["4", "5", "6", "7", "8"] { app.toggleInAttendance(app.buttons["setup.basis.\(number)"]) }
        app.closeAttendance()

        let five = app.descendants(matching: .any)["setup.five"], bench = app.descendants(matching: .any)["setup.bench"]
        let grid = app.descendants(matching: .any)["setup.grid"], bar = app.descendants(matching: .any)["setup.actions"]
        XCTAssertTrue(grid.appears(timeout: 5), "\(name): the plan")
        XCTAssertTrue(waitUntil { start.isEnabled }, "\(name): Start is on")
        save("inner-lineup-\(name)-3-plan")
        XCTAssertGreaterThanOrEqual(grid.frame.minX, five.frame.maxX, "\(name): the plan sits beside the basisvijf")
        let bounds = canvas.frame.insetBy(dx: -0.5, dy: -0.5)
        XCTAssertTrue(bounds.contains(start.frame), "\(name): Start is in view")
        for title in ["Spelers", "Match"] {
            for element in [start, app.buttons["setup.attendance"]] {
                XCTAssertFalse(element.frame.intersects(app.tabButton(title).frame), "\(name): \(element) clear of \(title)")
            }
        }
        if size == nil {
            XCTAssertTrue(bounds.contains(five.frame), "\(name): the basisvijf is in view")
            XCTAssertTrue(bench.exists, "\(name): the bench is there")
            XCTAssertGreaterThanOrEqual(grid.frame.minX, bench.frame.maxX, "\(name): beside the bench")
            XCTAssertTrue(waitUntil { self.planRows().count == 15 && self.planRows().allSatisfy {
                bounds.contains($0.frame) && $0.frame.maxY <= bar.frame.minY + 0.5 } }, "\(name): the whole plan is in view")

            // From the bench into the basisvijf.
            let nine = app.buttons["setup.bench.9"]
            XCTAssertEqual(nine.label, "#9 Annabelle Wouters")
            nine.tapMiddle()
            XCTAssertTrue(app.buttons["setup.replace.cancel"].appearsAndStill(timeout: 5))
            XCTAssertEqual(app.staticTexts["setup.replace.question"].label, "Wie maakt er plaats voor Annabelle Wouters?")
            save("inner-lineup-\(name)-4-replace")
            app.buttons["setup.replace.6"].tapMiddle()
            XCTAssertTrue(app.buttons["setup.starter.9"].appears(timeout: 5), "\(name): #9 starts")
            XCTAssertTrue(app.buttons["setup.bench.6"].appears(timeout: 5), "\(name): #6 is on the bench")
            XCTAssertFalse(app.buttons["setup.starter.6"].exists)
            save("inner-lineup-\(name)-5-replaced")
        }

        // A running match and back.
        start.tapMiddle()
        let wissel = app.buttons["live.wissel"]
        XCTAssertTrue(wissel.appearsAndStill(timeout: 5), "\(name): Start opens the match")
        let back = app.navigationBars.buttons["Match"].firstMatch
        XCTAssertTrue(back.appears(timeout: 5))
        back.tapMiddle()
        let resume = app.buttons["setup.backToMatch"]
        XCTAssertTrue(resume.appearsAndStill(timeout: 5), "\(name): Terug naar de match")
        save("inner-lineup-\(name)-6-running")
        XCTAssertTrue(bounds.contains(resume.frame), "\(name): Terug naar de match is in view")
        resume.tapMiddle()
        XCTAssertTrue(wissel.appears(timeout: 5), "\(name): back in the match")
    }

    /// ⚠ Four players on the inner screen, in the same canvas: no plan column, the board with five open spots in the middle
    /// and the way to Spelers under it.
    @MainActor
    func testTheInnerScreenWithFourPlayersLeadsToSpelers() throws {
        try plantRoster(4)
        if let size = ProcessInfo.processInfo.environment["VERVANGING_TEXT_SIZE"] { setTextSize(size) }
        for (spec, name) in [(Self.uprightCanvas, "upright"), (Self.turnedCanvas, "turned")] {
            try skipWhereTheScreenDoesNotTurn()
            XCUIDevice.shared.orientation = name == "turned" ? .landscapeLeft : .portrait
            app.launchEnvironment["VERVANGING_CANVAS"] = spec
            app.launchEnvironment["VERVANGING_CANVAS_ROOT"] = "1"
            app.launch()
            let canvas = app.windows["debug.canvas.root"]
            XCTAssertTrue(canvas.appears(timeout: 10), "the canvas opens")
            XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
            canvas.waitUntilStill()
            app.tabButton("Match").tapMiddle()
            let toSpelers = app.buttons["setup.toSpelers"], start = app.buttons["setup.start"]
            XCTAssertTrue(toSpelers.appearsAndStill(timeout: 5))
            save("inner-lineup-\(name)-0-too-few")
            XCTAssertFalse(planColumn().exists, "\(name): no plan")
            XCTAssertTrue(start.exists && !start.isEnabled, "\(name): Start waits")
            XCTAssertTrue(canvas.frame.contains(toSpelers.frame), "\(name): Naar Spelers is in view")
            XCTAssertLessThanOrEqual(toSpelers.frame.maxY, app.descendants(matching: .any)["setup.actions"].frame.minY)
            toSpelers.tapMiddle()
            XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5), "\(name): it leads to Spelers")
            app.terminate()
        }
    }

    /// Folding with the draft open (#305), with the thresholds lowered so a turn changes the layout as a fold does (a
    /// stand-in): the sheet Aanwezig stays open with its ticks, the draft is the same in both layouts, a change beside the
    /// plan is there again on the phone layout, and the opponent typed halfway stays.
    @MainActor
    func testAFoldKeepsTheDraftOnOpstelling() throws {
        try plantLongNameRoster()
        lowerTheThresholds()
        launchOnSetup()
        try skipWhereTheScreenDoesNotTurn()
        app.openAttendance()
        for number in ["4", "5", "6"] { app.toggleInAttendance(app.buttons["setup.basis.\(number)"]) }
        try turnToLandscape()
        XCTAssertTrue(app.buttons["setup.attendance.done"].appearsAndStill(timeout: 5), "Aanwezig stays open through the turn")
        save("fold-lineup-attendance-wide")
        for number in ["7", "8"] { app.toggleInAttendance(app.buttons["setup.basis.\(number)"]) }
        app.closeAttendance()

        let list = app.collectionViews.firstMatch, grid = app.descendants(matching: .any)["setup.grid"]
        XCTAssertTrue(planColumn().appears(timeout: 5), "the plan stands beside the basisvijf")
        XCTAssertTrue(grid.appears(timeout: 5), "with the five picked before and after the turn")
        XCTAssertEqual(starters(), ["4", "5", "6", "7", "8"])
        let nine = app.buttons["setup.bench.9"]
        reveal(nine, in: list)
        nine.tap()
        let six = app.buttons["setup.replace.6"]
        XCTAssertTrue(six.appearsAndStill(timeout: 5))
        six.tap()
        XCTAssertTrue(app.buttons["setup.bench.6"].appears(timeout: 5), "#6 is on the bench now")
        let field = app.textFields["setup.opponent"]
        reveal(field, in: list)
        field.tap()
        field.typeText("Gent")
        turnUpright()
        XCTAssertTrue(waitUntil { !self.planColumn().exists }, "the phone layout")
        if app.buttons["setup.keyboardDone"].exists { app.buttons["setup.keyboardDone"].tap() }
        XCTAssertTrue(app.buttons["setup.start"].appears(timeout: 5))
        reveal(field)
        XCTAssertEqual(field.value as? String, "Gent")
        reveal(app.descendants(matching: .any)["setup.five"])
        XCTAssertEqual(starters(), ["4", "5", "7", "8", "9"], "the same basisvijf")
        XCTAssertFalse(app.descendants(matching: .any)["setup.bench"].exists, "the phone layout has no bench")
        XCTAssertEqual(planRows().count, 15, "with its plan under it")
        save("fold-lineup-phone")
    }

    /// The phone layout at the largest text size with 15 long names (#305), on the iPhone 17 Pro and the Duo's outer screen:
    /// every spot of the basisvijf, the sheets, the plan, the history switch and the opponent can be reached, and Start
    /// stays in view. `TEST_RUNNER_VERVANGING_TEXT_SIZE` runs it at another size, for the PR's screenshots.
    @MainActor
    func testOpstellingCanBeUsedAtTheLargestTextSize() throws {
        try plantLongNameRoster()
        setTextSize(ProcessInfo.processInfo.environment["VERVANGING_TEXT_SIZE"] ?? "UICTContentSizeCategoryAccessibilityXXXL")
        launchOnSetup()
        try XCTSkipIf(isWideScreen(), "the Duo's inner screen takes the wide layout")
        let start = app.buttons["setup.start"]
        XCTAssertTrue(start.isHittable, "Start is in view")
        XCTAssertTrue(app.buttons["setup.attendance"].isHittable, "Aanwezig is in the bar")
        save("size-1-open")
        for index in [1, 5] { reveal(app.buttons["setup.vacancy.\(index)"]) }
        save("size-2-vacancies")
        app.openAttendance()
        save("size-3-attendance")
        for number in ["4", "5", "6", "7", "8"] { app.toggleInAttendance(app.buttons["setup.basis.\(number)"]) }
        save("size-4-attendance-picked")
        app.closeAttendance()
        XCTAssertTrue(waitUntil { start.isEnabled }, "Start is on")
        for _ in 0..<12 where !app.buttons["setup.starter.4"].exists { app.swipeDown(velocity: .fast) }
        reveal(app.buttons["setup.starter.4"])
        save("size-5-five")
        tapReveal(app.buttons["setup.starter.8"])
        let pick = app.buttons["setup.replace.9"]
        XCTAssertTrue(app.buttons["setup.replace.cancel"].appearsAndStill(timeout: 5))
        save("size-6-replace")
        for _ in 0..<8 where !(pick.exists && pick.isHittable) { app.swipeUp(velocity: .slow) }
        pick.tap()
        XCTAssertTrue(app.buttons["setup.replace.cancel"].waitUntilGone())
        let message = app.staticTexts["setup.message"]
        reveal(message)
        XCTAssertEqual(message.label, "Annabelle Wouters vervangt Marie-Louise Peeters in de basisvijf.")
        save("size-7-plan")
        let last = app.buttons["setup.row.23"]
        reveal(last)
        save("size-8-plan-end")
        reveal(app.switches["setup.useHistory"])
        let field = app.textFields["setup.opponent"]
        tapReveal(field)
        field.typeText("Gent")
        save("size-9-opponent")
        app.buttons["setup.keyboardDone"].tap()
        XCTAssertTrue(start.appearsAndStill(timeout: 5))
        XCTAssertTrue(start.isHittable, "Start is in view at the end")
        start.tap()
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "Start opens the match")

        // Back on setup during the match: in the navigation bar, or in the Duo's side column (#263).
        let inBar = app.navigationBars.buttons["Match"].firstMatch, inColumn = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntil { inBar.exists || inColumn.exists }, "the back button to setup")
        (inBar.exists ? inBar : inColumn).tap()
        let resume = app.buttons["setup.backToMatch"]
        for _ in 0..<16 where !resume.appears(timeout: 1) { app.swipeDown(velocity: .fast) }
        reveal(resume)
        save("size-10-running")
        resume.tap()
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "Terug naar de match opens the match")
    }

    @MainActor private func setTextSize(_ category: String) {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", category]
    }

    /// The jersey numbers on the board, in order.
    @MainActor private func starters() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.starter.'")).allElementsBoundByIndex
            .map { String($0.identifier.dropFirst("setup.starter.".count)) }
    }

    // MARK: - Spelers in the wide layout (#304)

    /// ⚠ The inner screen upright and turned, in the whole-app debug canvas (a stand-in, not an unfolded Duo): the season
    /// summary and the players stand beside the form, with Naar Match under both and clear of the tabs. A tap on a
    /// pencil puts the player in the form, with the number and the name on the preview; + goes back to adding; Naar
    /// Match opens the setup.
    @MainActor
    func testTheUprightInnerScreenShowsTheFormBesideThePlayers() throws {
        try checkInnerSpelers(Self.uprightCanvas, name: "upright")
    }

    @MainActor
    func testTheTurnedInnerScreenShowsTheFormBesideThePlayers() throws {
        try skipWhereTheScreenDoesNotTurn()
        XCUIDevice.shared.orientation = .landscapeLeft
        try checkInnerSpelers(Self.turnedCanvas, name: "turned")
    }

    @MainActor private func checkInnerSpelers(_ spec: String, name: String) throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_CANVAS"] = spec
        app.launchEnvironment["VERVANGING_CANVAS_ROOT"] = "1"
        app.launch()
        let canvas = app.windows["debug.canvas.root"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the canvas opens")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        if spec == Self.uprightCanvas { try skipWhereTheScreenCutsTheUprightCanvas() }
        canvas.waitUntilStill()
        let edit = app.buttons["spelers.edit.4"], preview = app.descendants(matching: .any)["spelers.preview"]
        let add = app.textFields["spelers.name"], shortcut = app.matchShortcut
        XCTAssertTrue(add.appears(timeout: 5), "the add form is there without a sheet")
        XCTAssertTrue(edit.appears(timeout: 5))
        XCTAssertGreaterThanOrEqual(add.frame.minX, edit.frame.maxX, "\(name): the form stands beside the players")
        XCTAssertFalse(app.buttons["spelers.remove.4"].exists, "Verwijder is in the form")
        app.expectMatchShortcut("Naar Match")
        save("inner-spelers-\(name)-add")
        for element in [app.buttons["spelers.season"], preview, add, app.buttons["spelers.submit"], shortcut] {
            XCTAssertTrue(canvas.frame.insetBy(dx: -0.5, dy: -0.5).contains(element.frame),
                          "\(name): \(element) is in view: \(element.frame) in \(canvas.frame)")
        }
        XCTAssertLessThanOrEqual(app.buttons["spelers.submit"].frame.maxY, shortcut.frame.minY, "the form ends above it")
        for title in ["Spelers", "Match"] {
            XCTAssertFalse(shortcut.frame.intersects(app.tabButton(title).frame), "\(name): clear of \(title)")
        }

        tapWhereDrawn(edit)
        let field = app.textFields["spelers.sheet.name"]
        XCTAssertTrue(field.appears(timeout: 5), "the pencil opens the edit form")
        XCTAssertEqual(field.value as? String, "Lotte")
        XCTAssertEqual(preview.label, "#4 Lotte")
        XCTAssertGreaterThanOrEqual(field.frame.minX, edit.frame.maxX, "beside the players")
        XCTAssertTrue(app.buttons["spelers.sheet.remove"].exists)
        save("inner-spelers-\(name)-edit")
        tapWhereDrawn(app.buttons["spelers.add"])
        XCTAssertTrue(add.appears(timeout: 5), "+ goes back to adding")

        // Adding puts the keyboard up for the name, and the action steps aside; without it the action is back.
        let done = app.buttons["spelers.keyboardDone"]
        XCTAssertTrue(waitUntil { self.hasFocus(add) }, "+ focuses the new player's name")
        XCTAssertTrue(done.appearsAndStill(timeout: 5))
        XCTAssertTrue(shortcut.waitUntilGone())
        save("inner-spelers-\(name)-plus")
        tapWhereDrawn(done)
        XCTAssertTrue(shortcut.appears(timeout: 5))
        shortcut.waitUntilStill()
        tapWhereDrawn(shortcut)
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5), "\(name): Naar Match opens the setup")
        XCTAssertTrue(app.buttons["setup.start"].appears(timeout: 5))
    }

    /// In the scaled canvas XCUITest reads the app's controls as not hittable, so a tap goes to where one is drawn.
    @MainActor private func tapWhereDrawn(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// The + must focus the add field in a normal window as well as in the debug canvas.
    @MainActor
    func testPlusFocusesTheNewNameAfterEditingBesideTheRoster() throws {
        try plantRoster(4)
        try launchOnWideSpelers()
        openEditor("4")
        app.buttons["spelers.add"].tap()
        let field = app.textFields["spelers.name"]
        XCTAssertTrue(field.appears(timeout: 5))
        XCTAssertTrue(waitUntil { self.hasFocus(field) })
        XCTAssertTrue(app.matchShortcut.waitUntilGone())
        app.typeText("Roos")
        XCTAssertEqual(field.value as? String, "Roos")
        save("wide-spelers-plus")
        app.buttons["spelers.keyboardDone"].tap()
        app.expectMatchShortcut("Naar Match", enabled: false)
    }

    /// The form beside the list does what the sheets do, on a turned phone with the threshold lowered (a stand-in for
    /// the inner screen): one player after another with the focus back on the name, the refusals, Annuleren, Bewaren, a
    /// removal that asks first, and Klaar that takes the keyboard down. Naar Match steps aside while typing.
    @MainActor
    func testTheFormBesideThePlayersAddsEditsAndRemoves() throws {
        try plantRoster(4)
        try launchOnWideSpelers()
        app.expectMatchShortcut("Naar Match", enabled: false)
        let name = app.textFields["spelers.name"], number = app.textFields["spelers.number"]
        let keyboard = app.keyboards.firstMatch

        type("Fleur", in: name)
        XCTAssertTrue(app.matchShortcut.waitUntilGone(), "the action steps aside while typing")
        // The return key goes on to the number: on a turned phone, lower than the inner screen, the bar over the keyboard
        // covers the field below the one being typed in.
        app.typeText("\n")
        XCTAssertTrue(waitUntil { self.hasFocus(number) }, "the return key goes on to the number")
        app.typeText("2")
        app.buttons["spelers.keyboardSubmit"].tap()
        XCTAssertTrue(waitUntil { (name.value as? String) == "Voornaam" }, "the form is empty for the next player")
        XCTAssertTrue(waitUntil { self.hasFocus(name) }, "with the focus on the name")
        XCTAssertTrue(spelersRow("2").waitUntil(NSPredicate(format: "label == %@", "#2 Fleur")))

        // A taken number is refused, and what was typed stays.
        let refusal = app.staticTexts["spelers.entryMessage"]
        app.typeText("Saar\n")
        XCTAssertTrue(waitUntil { self.hasFocus(number) })
        app.typeText("2")
        app.buttons["spelers.keyboardSubmit"].tap()
        XCTAssertTrue(refusal.waitUntil(NSPredicate(format: "label == %@", "Rugnummer 2 is al van Fleur.")), "refused")
        XCTAssertEqual(name.value as? String, "Saar")
        XCTAssertEqual(number.value as? String, "2")
        app.buttons["spelers.keyboardDone"].tap()
        XCTAssertTrue(keyboard.waitUntilGone(), "Klaar takes the keyboard down")
        app.expectMatchShortcut("Naar Match")

        // Annuleren drops a change; Bewaren keeps it; the typed new player waits all the while.
        openEditor("2")
        let editName = app.textFields["spelers.sheet.name"]
        type("Iemand", in: editName)
        XCTAssertEqual(app.descendants(matching: .any)["spelers.preview"].label, "#2 Iemand", "the preview follows")
        app.buttons["spelers.sheet.keyboardDone"].tap()
        XCTAssertTrue(keyboard.waitUntilGone())
        tapInEditor(app.buttons["spelers.sheet.cancel"])
        XCTAssertTrue(editName.waitUntilGone())
        XCTAssertEqual(spelersRow("2").label, "#2 Fleur")
        XCTAssertEqual(name.value as? String, "Saar", "the new player's name is still there")
        openEditor("2")
        type("Fleurtje", in: editName)
        app.buttons["spelers.sheet.keyboardDone"].tap()
        XCTAssertTrue(keyboard.waitUntilGone())
        tapInEditor(app.buttons["spelers.sheet.save"])
        XCTAssertTrue(spelersRow("2").waitUntil(NSPredicate(format: "label == %@", "#2 Fleurtje")))

        // A removal asks first.
        openEditor("2")
        tapInEditor(app.buttons["spelers.sheet.remove"])
        let alert = app.alerts["#2 Fleurtje verwijderen?"]
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["Annuleren"].tap()
        XCTAssertTrue(alert.waitUntilGone())
        XCTAssertTrue(editName.exists, "Annuleren keeps the player and the form")
        tapInEditor(app.buttons["spelers.sheet.remove"])
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["Verwijder"].tap()
        XCTAssertTrue(spelersRow("2").waitUntilGone(), "removed")
        XCTAssertTrue(name.appears(timeout: 5), "the add form is back")
    }

    /// What is typed survives a fold (#304), with the thresholds lowered so a turn changes the layout as a fold does (a
    /// stand-in): a new player typed in the sheet stands in the form beside the list, is completed there, and is back in
    /// the sheet on the phone layout, where it can be added. The same for a player being edited. An untouched form opens
    /// no sheet, and the action to Match stays.
    @MainActor
    func testAFoldKeepsWhatIsTypedOnSpelers() throws {
        try plantRoster(12)
        lowerTheThresholds()
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        try skipWhereTheScreenDoesNotTurn()
        let sheetDone = app.buttons["spelers.addSheet.done"], editor = app.scrollViews["spelers.editor"]
        let name = app.textFields["spelers.name"], number = app.textFields["spelers.number"]

        // Adding.
        app.buttons["spelers.add"].tap()
        XCTAssertTrue(sheetDone.appearsAndStill(timeout: 5))
        type("Fleur", in: name)
        try turnToLandscape()
        XCTAssertTrue(editor.appears(timeout: 5), "the form stands beside the list")
        XCTAssertTrue(sheetDone.waitUntilGone(), "without the sheet")
        // The sheet's own fields are in the tree until it has slid away.
        XCTAssertTrue(waitUntil { self.app.textFields.matching(identifier: "spelers.name").count == 1 }, "one form")
        XCTAssertEqual(name.value as? String, "Fleur", "with the name typed in the sheet")
        save("fold-spelers-add-wide")
        tapInEditor(number)
        XCTAssertTrue(waitUntil { self.hasFocus(number) })
        app.typeText("16")
        turnUpright()
        XCTAssertTrue(sheetDone.appearsAndStill(timeout: 5), "back in the sheet")
        XCTAssertTrue(editor.waitUntilGone(), "and only there")
        XCTAssertEqual(name.value as? String, "Fleur")
        XCTAssertEqual(number.value as? String, "16")
        save("fold-spelers-add-phone")
        app.buttons["spelers.submit"].tap()
        XCTAssertTrue(waitUntil { (name.value as? String) == "Voornaam" }, "added")
        sheetDone.tap()
        XCTAssertTrue(sheetDone.waitUntilGone())

        // Nothing typed: no sheet after a fold and back.
        try turnToLandscape()
        XCTAssertTrue(name.appears(timeout: 5))
        turnUpright()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(sheetDone.exists, "an untouched form opens no sheet")
        XCTAssertTrue(app.matchShortcut.isHittable, "Naar Match is there")

        // Editing.
        openEditor("4")
        let editName = app.textFields["spelers.sheet.name"]
        type("Lotje", in: editName)
        try turnToLandscape()
        XCTAssertTrue(editor.appears(timeout: 5))
        XCTAssertTrue(waitUntil { self.app.textFields.matching(identifier: "spelers.sheet.name").count == 1 }, "one form")
        XCTAssertTrue(waitUntil { (editName.value as? String) == "Lotje" }, "the changed name stands in the form")
        XCTAssertEqual(spelersRow("4").label, "#4 Lotte", "not saved yet")
        save("fold-spelers-edit-wide")
        turnUpright()
        XCTAssertTrue(app.buttons["spelers.sheet.save"].appearsAndStill(timeout: 5), "back in the sheet")
        XCTAssertTrue(editor.waitUntilGone(), "and only there")
        XCTAssertEqual(editName.value as? String, "Lotje")
        app.buttons["spelers.sheet.save"].tap()
        XCTAssertTrue(spelersRow("4").waitUntil(NSPredicate(format: "label == %@", "#4 Lotje")), "saved")
    }

    /// Editing a row far down the list beside the form leaves the list where it was, and a turn to the phone layout and
    /// back keeps the coach far down the list too.
    @MainActor
    func testTheListKeepsItsPlaceBesideTheFormAndThroughAFold() throws {
        try plantRoster(12)
        try launchOnWideSpelers()
        let list = app.collectionViews.firstMatch
        let last = app.buttons["spelers.edit.23"]
        reveal(last, in: list)
        settle(last)
        let before = last.frame.minY
        last.tap()
        XCTAssertTrue(app.textFields["spelers.sheet.name"].appears(timeout: 5))
        tapInEditor(app.buttons["spelers.sheet.cancel"])
        XCTAssertTrue(app.textFields["spelers.name"].appears(timeout: 5))
        XCTAssertEqual(last.frame.minY, before, accuracy: 1, "the list is where it was")

        turnUpright()
        XCTAssertTrue(waitUntil { !self.app.scrollViews["spelers.editor"].exists }, "the phone layout")
        // The list makes a row only near the screen: from the top, the last of twelve does not exist.
        XCTAssertTrue(last.exists, "the list did not jump back to the top")
    }

    @MainActor private func lowerTheThresholds() {
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        app.launchEnvironment["VERVANGING_TABS_INNER_MIN"] = "500x0"
    }

    /// Opens Spelers on a turned phone with the inner screen's thresholds lowered: the form beside the list.
    @MainActor private func launchOnWideSpelers() throws {
        lowerTheThresholds()
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        try turnToLandscape()
        XCTAssertTrue(app.scrollViews["spelers.editor"].appears(timeout: 5), "the form stands beside the list")
        app.tabButton("Spelers").waitUntilStill()
    }

    @MainActor private func turnUpright() {
        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitUntil { self.window().frame.height > self.window().frame.width }, "the phone turns upright")
    }

    @MainActor private func spelersRow(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["spelers.player.\(number)"].firstMatch
    }

    /// Taps a player's pencil, brought into view in the list first.
    @MainActor private func openEditor(_ number: String) {
        let edit = app.buttons["spelers.edit.\(number)"]
        reveal(edit, in: app.collectionViews.firstMatch)
        edit.tap()
        XCTAssertTrue(app.textFields["spelers.sheet.name"].appearsAndStill(timeout: 5), "the edit form for #\(number)")
    }

    /// Taps a control of the form beside the list, scrolled into view where a turned phone is too low for the whole form.
    @MainActor private func tapInEditor(_ element: XCUIElement) {
        let editor = app.scrollViews["spelers.editor"]
        XCTAssertTrue(element.appears(timeout: 5))
        let clear = { () -> Bool in
            let bar = self.app.matchShortcut
            return element.isHittable && element.frame.minY >= self.app.navigationBars.firstMatch.frame.maxY - 1
                && (!bar.exists || element.frame.maxY <= bar.frame.minY + 1)
        }
        for _ in 0..<6 where !clear() { editor.swipeUp(velocity: .slow) }
        for _ in 0..<6 where !clear() { editor.swipeDown(velocity: .slow) }
        element.waitUntilStill()
        XCTAssertTrue(clear(), "\(element) can be tapped: \(element.frame)")
        element.tap()
    }

    /// Clears a text field and types the new text.
    @MainActor private func type(_ text: String, in field: XCUIElement) {
        XCTAssertTrue(field.appears(timeout: 5))
        field.waitUntilStill(timeout: 2)
        if !hasFocus(field) { field.tap() }
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    @MainActor private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    // MARK: - The Duo's inner screen

    /// ⚠ On the Duo's inner screen itself (669 × 951 pt), the whole 12 × 12 plan grid and Start are in view at once,
    /// without scrolling, and the live screen shows the minutes beside the court. Skipped on a phone-sized screen, so
    /// it only runs where the simulator shows the inner screen; it never has so far (plan assumption A6).
    @MainActor
    func testTheInnerScreenShowsTheWholePlanGridAndTheMinutesBesideTheCourt() throws {
        try plantRoster(12)
        launchOnSetup()
        try XCTSkipUnless(isWideScreen(), "needs the iPhone Duo's inner screen; the simulator shows only the outer one")
        app.tapBasis(Array(numbers.prefix(5)))
        let tabBar = app.tabBars.firstMatch
        let bottom = tabBar.exists ? tabBar.frame.minY : window().frame.maxY
        for number in numbers {
            let row = app.buttons["setup.row.\(number)"]
            XCTAssertTrue(row.appears(timeout: 5), "row #\(number)")
            XCTAssertTrue(row.isHittable, "row #\(number) is in view")
            XCTAssertLessThanOrEqual(row.frame.maxY, bottom, "row #\(number) sits above the tab bar")
        }
        XCTAssertTrue(app.buttons["setup.start"].isHittable, "Start is in view")
        save("setup-wide-inner")
        app.buttons["setup.start"].tap()
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertTrue(waitUntil { self.isWideLive() }, "the minutes table sits beside the court")
        save("live-wide-inner")
        // ⚠ #143: the whole match in view at once, without scrolling, and nothing under the Wissel bar.
        let bar = app.descendants(matching: .any)["live.actions"]
        XCTAssertTrue(bar.appears(timeout: 5))
        XCTAssertTrue(app.staticTexts["Blok 2 van 12"].isHittable, "the block is in view")
        for element in matchElements() {
            XCTAssertTrue(element.isHittable, "\(element.identifier) is in view")
            XCTAssertLessThanOrEqual(element.frame.maxY, bar.frame.minY, "\(element.identifier) sits above the Wissel bar")
        }
    }

    // MARK: - Helpers

    /// What must survive a switch: the block, the next wissel's time, who is on court and every player's minutes.
    private struct MatchState: Equatable {
        var title: String
        var subTime: String
        var court: [String]
        var minutes: [String]
    }

    @MainActor private func matchState() -> MatchState {
        let subTime = app.staticTexts["live.subTime"]
        XCTAssertTrue(subTime.appears(timeout: 5))
        let title = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Blok ' AND label CONTAINS ' van '"))
            .firstMatch
        XCTAssertTrue(title.appears(timeout: 5))
        return MatchState(title: title.label, subTime: subTime.label,
                          court: elements("live.court.").map { $0.label }.sorted(),
                          // From the table, whose rows always exist; the minutes at a glance are a lazy grid,
                          // whose cells are only there while in view.
                          minutes: numbers.map { "\($0) \((tableRow($0).value as? String) ?? "?")" })
    }

    /// The phone layout: the minutes table below the court, in the same column. (The minutes at a glance are left out
    /// of these checks: they are a lazy grid, whose cells are only there while in view.)
    @MainActor private func isPhoneLive() -> Bool {
        guard let (court, table) = courtAndTable() else { return false }
        return table.minY >= court.maxY && abs(table.minX - court.minX) < 40
    }

    /// The wide layout (either way round): the minutes table in a column beside the court.
    @MainActor private func isWideLive() -> Bool {
        guard let (court, table) = courtAndTable() else { return false }
        return table.minX >= court.maxX - 1
    }

    @MainActor private func courtAndTable() -> (CGRect, CGRect)? {
        let table = app.descendants(matching: .any)["live.minutes.\(numbers[0])"]
        guard table.appears(timeout: 5), let court = elements("live.court.").first else { return nil }
        return (court.frame, table.frame)
    }

    /// The coming wissel and the court: the time, the change, In the zone, who is on court and who came on for a player
    /// uit. (The last action sits under the stat sheet on the inner screen turned, #179.)
    @MainActor private func wisselAndCourt() -> [XCUIElement] {
        ([app.staticTexts["live.subTime"]] + elements("live.off.") + elements("live.on.")
            + [app.descendants(matching: .any)["live.zone.keep"]]
            + elements("live.court.") + elements("live.next.") + elements("live.replaced.")).filter(\.exists)
    }

    /// The minutes: at a glance, and the table with each row's menu with Uit or Terug (#175).
    @MainActor private func minutesElements() -> [XCUIElement] {
        elements("live.overview.") + elements("live.minutes.") + elements("live.menu.")
    }

    /// Everything the coach needs during a match (#143): also the last action.
    /// Always after an action, so the line under it is there: plain text, or a button while it is cut (#244).
    @MainActor private func matchElements() -> [XCUIElement] {
        let message = app.descendants(matching: .any)["live.message"]
        XCTAssertTrue(message.appears(timeout: 5), "the line under the last action is there")
        return wisselAndCourt() + [message] + minutesElements()
    }

    @MainActor private func tableRow(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["live.minutes.\(number)"]
    }

    /// The frame around these elements.
    @MainActor private func span(_ column: [XCUIElement]) -> CGRect {
        column.map(\.frame).reduce(CGRect.null) { $0.union($1) }
    }

    /// Whether the app runs on a screen big enough for the wide layout without the lowered threshold: the Duo's inner
    /// screen, 669 × 951 pt.
    @MainActor private func isWideScreen() -> Bool {
        XCTAssertTrue(window().appears(timeout: 5))
        let frame = window().frame
        return min(frame.width, frame.height) >= 600
    }

    @MainActor private func window() -> XCUIElement { app.windows.firstMatch }

    /// Skips where the screen is known not to turn: ⚠ the Duo simulator's outer screen does not turn to landscape (seen
    /// on 24 Nov 2026 and again on 8 Dec 2026, #265). Decided before the turn, never from it: on every other screen a turn
    /// that does not happen fails the test.
    @MainActor private func skipWhereTheScreenDoesNotTurn() throws {
        try XCTSkipIf(app.isDuoOuterScreen,
                      "the iPhone Duo's outer screen does not turn to landscape in the simulator; runs on the iPhone 17 Pro")
    }

    /// Turns the phone to landscape and waits for the window to follow; fails when it does not. Skips on the Duo's outer
    /// screen, which does not turn (`skipWhereTheScreenDoesNotTurn`): the test runs on a phone that turns, such as the
    /// iPhone 17 Pro.
    @MainActor private func turnToLandscape() throws {
        try skipWhereTheScreenDoesNotTurn()
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitUntil { self.window().frame.width > self.window().frame.height }, "the screen turns to landscape")
    }

    /// The app's own window, not one of the debug canvas windows over it.
    @MainActor private func phoneWindow() -> XCUIElement {
        app.windows.matching(NSPredicate(format: "NOT (identifier BEGINSWITH %@)", "debug.canvas")).firstMatch
    }

    /// For the turned canvas: turns the phone, and checks that it turns and that the canvas fills the turned phone's
    /// height (874 × 402 pt on the iPhone 17 Pro, so the canvas is scaled to 402 / 669 of its size). Skips on the Duo's
    /// outer screen, which does not turn (#265, as #263 found for LiveUITests): the turned canvas on an upright phone
    /// would sit under the phone's status bar, which the turned inner screen does not have (see `DebugCanvas`).
    @MainActor private func turnForTheCanvas(_ canvas: XCUIElement) throws {
        try skipWhereTheScreenDoesNotTurn()
        XCUIDevice.shared.orientation = .landscapeLeft
        let phone = phoneWindow()
        XCTAssertTrue(waitUntil { phone.frame.width > phone.frame.height }, "the screen turns to landscape")
        XCTAssertTrue(waitUntil { abs(canvas.frame.height - phone.frame.height) < 2 },
                      "the canvas fills the turned phone's height: \(canvas.frame) in \(phone.frame)")
    }

    /// Skips the inner screen's setup checks in the upright canvas on the Duo's outer screen, decided before the canvas
    /// opens. The canvas keeps the phone's safe area where it is larger than the one it was given (`DebugCanvas`). On the
    /// Duo's outer screen (466 × 678 pt) the upright canvas fills the whole width, so the outer screen's side column on
    /// the right takes about 84 pt of it, and its bottom inset about 8 pt more: the plan column is narrower and shorter
    /// than on the inner screen, and 15 rows came 43 pt apart instead of 44 (#265, measured in the simulator against
    /// #242's shots). Those checks are about the inner screen's room, so they cannot apply there. On the iPhone 17 Pro the
    /// canvas sits clear of the phone's bars, and the checks run.
    @MainActor private func skipWhereTheScreenCutsTheUprightCanvas() throws {
        try XCTSkipIf(app.isDuoOuterScreen, "the iPhone Duo's outer screen takes part of the upright debug canvas with its "
                      + "own side column, so the canvas does not stand in for the inner screen; runs on the iPhone 17 Pro")
    }

    /// Fifteen players with names of about 20 letters (#150, #152).
    private let longNames = ["Anne-Sophie Vermeulen", "Charlotte Vandenberghe", "Marie-Louise Peeters", "Elisabeth Van Damme",
                             "Josephine Verstraeten", "Alexandra De Clercq", "Margaretha Willems", "Christina Janssens",
                             "Gabriella Van Acker", "Wilhelmina Claessens", "Evangeline De Smedt", "Valentina Goossens",
                             "Francesca Van Hoecke", "Annabelle Wouters", "Florentina Maes"]
    private let longNumbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5", "6", "9", "17"]

    @MainActor private func plantLongNameRoster() throws {
        let players = longNames.indices.map { ["id": $0 + 1, "name": longNames[$0], "number": longNumbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": longNames.count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    @MainActor private func plantRoster(_ count: Int) throws {
        let allNames = names + extraNames, allNumbers = numbers + extraNumbers
        let players = (0..<count).map { ["id": $0 + 1, "name": allNames[$0], "number": allNumbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    @MainActor private func launchOnSetup() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    /// Taps Wissel more than 600 ms after the last tap, so it is never taken as a double tap, and waits for the block.
    @MainActor private func tapWissel(expecting title: String) {
        let wait = 0.7 - Date().timeIntervalSince(lastWissel)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let button = app.buttons["live.wissel"]
        XCTAssertTrue(button.appears(timeout: 5))
        button.tap()
        lastWissel = Date()
        XCTAssertTrue(app.staticTexts[title].appears(timeout: 5), title)
    }

    @MainActor private func overviewCell(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["live.overview.\(number)"]
    }

    @MainActor private func elements(_ prefix: String) -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .allElementsBoundByIndex
    }

    /// Polls a condition for up to five seconds: a layout switch is animated.
    @MainActor private func waitUntil(_ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        return condition()
    }

    /// Whether the element can be tapped where it is: hittable and, unless it is one of the Start bar's own buttons,
    /// clear of that bar (#150), below the navigation bar and above the tab bar. `isHittable` alone counts a row under
    /// a bar as reachable, and a tap there lands on the bar (#237).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        // Only controls get tapped; a tall element such as the plan grid only needs to be on screen.
        guard [.button, .switch, .textField].contains(element.elementType) else { return true }
        if ["setup.start", "setup.anotherPlan"].contains(element.identifier) { return true }
        let bar = app.descendants(matching: .any)["setup.actions"]
        if bar.exists, element.frame.intersects(bar.frame) { return false }
        let navigationBar = app.navigationBars.firstMatch
        if navigationBar.exists, element.frame.minY < navigationBar.frame.maxY { return false }
        return element.frame.maxY <= clearBottom(for: element)
    }

    /// Scrolls until the element can be tapped where it is. Swipes only while the element does not exist yet, to find
    /// it; once it exists, only `nudgeIntoTheClear`'s slow, held drags move it, as a swipe can fling it past the clear
    /// space between the bars (#223, #232). Fails with the element's frame and the clear space when it still cannot be
    /// reached.
    @MainActor private func reveal(_ element: XCUIElement) {
        if !element.appears(timeout: 2) {
            // Down first, then back up.
            for _ in 0..<12 where !element.exists { app.swipeUp(velocity: .slow) }
            for _ in 0..<16 where !element.exists { app.swipeDown(velocity: .slow) }
        }
        settle(element)
        var reachable = element.exists && isReachable(element)
        if !reachable, element.exists {
            nudgeIntoTheClear(element)
            reachable = isReachable(element)
        }
        XCTAssertTrue(reachable, "could not scroll to \(element): \(placeDescription(element))")
    }

    /// Scrolls one list (the wide setup has two) until the element can be tapped where it is, the same way. A row the list
    /// still held from before a turn goes once the list scrolls, so it is looked for again.
    @MainActor private func reveal(_ element: XCUIElement, in list: XCUIElement) {
        var reachable = false
        for _ in 0..<3 where !reachable {
            if !element.appears(timeout: 2) {
                for _ in 0..<12 where !element.exists { list.swipeUp(velocity: .slow) }
            }
            settle(element)
            reachable = element.exists && isReachable(element)
            if !reachable, element.exists {
                nudgeIntoTheClear(element, in: list)
                reachable = isReachable(element)
            }
        }
        XCTAssertTrue(reachable, "could not scroll to \(element): \(placeDescription(element))")
    }

    /// The first row can stop against a bar even when its height just fits (231 pt in 242 pt at Accessibility XXXL).
    /// When it cannot fit with both scroll margins, tap the centre of a visible target of at least 44 × 44 pt.
    /// The caller checks that the match actually opens.
    @MainActor private func tapInTheClear(_ element: XCUIElement, in list: XCUIElement) {
        XCTAssertTrue(element.appears(timeout: 5), "\(element) exists")
        settle(element)
        let space = clearSpace(for: element)
        if element.frame.height <= space.bottom - space.top - 2 * scrollMargin {
            reveal(element, in: list)
            element.tap()
            return
        }
        if !isReachable(element) { nudgeIntoTheClear(element, in: list) }
        let frame = element.frame, now = clearSpace(for: element)
        let clear = CGRect(x: frame.minX, y: now.top, width: frame.width, height: now.bottom - now.top)
        let visible = frame.intersection(list.frame).intersection(clear)
        let target = XCTAttachment(string: "Return button \(frame), clear area \(clear), tap target \(visible)")
        target.lifetime = .keepAlways
        add(target)
        XCTAssertTrue(element.isHittable, "\(element) can be tapped")
        XCTAssertGreaterThanOrEqual(visible.width, 44, "the visible target is wide enough")
        XCTAssertGreaterThanOrEqual(visible.height, 44, "at least 44 pt of \(element) lies in the clear: \(placeDescription(element))")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: visible.midX, dy: visible.midY)).tap()
    }

    /// Where the element is, against the clear space, for a failure message.
    @MainActor private func placeDescription(_ element: XCUIElement) -> String {
        guard element.exists else { return "it does not exist" }
        let space = clearSpace(for: element)
        return "frame \(element.frame), clear space y \(space.top)...\(space.bottom), hittable \(element.isHittable)"
    }

    private let scrollMargin: CGFloat = 24

    /// Drags the page in slow, held steps until an element that exists lies in the clear, 24 pt inside the clear space
    /// (there the scroll edges no longer blur it, and a tap lands on it), and to the middle of it when it still cannot be
    /// tapped there; one taller than the clear space less those margins, but not taller than the clear space itself, to
    /// its middle (Terug naar de match in the turned wide setup at Accessibility XXXL is 231 pt in 242 pt, fix round 1 of
    /// #309); one taller than the clear space gets its top there. At most 16 drags; it stops early when two drags
    /// in a row no longer move the element (the page is at its end) or none can start. As SetupUITests'
    /// `nudgeIntoTheClear` (#229): a swipe flings the page a distance that varies with how the events arrive, and can
    /// carry a control past the clear space (#223).
    @MainActor private func nudgeIntoTheClear(_ element: XCUIElement, in container: XCUIElement? = nil) {
        var misses = 0
        for _ in 0..<16 {
            guard element.exists else { return }
            let frame = element.frame
            let space = clearSpace(for: element)
            let top = space.top + scrollMargin, bottom = space.bottom - scrollMargin
            let room = max(0, (bottom - top - frame.height) / 2)
            var shift: CGFloat = 0
            if frame.height > bottom - top, frame.height <= space.bottom - space.top {
                // Fits only without the margins: wholly inside, centred, once it is not already.
                if frame.minY < space.top || frame.maxY > space.bottom {
                    shift = (space.top + space.bottom) / 2 - frame.midY
                }
            } else if frame.height > bottom - top {
                if frame.minY < top || frame.minY > bottom { shift = top + 8 - frame.minY }
            } else if frame.minY < top {
                shift = top - frame.minY + min(16, room)
            } else if frame.maxY > bottom {
                shift = bottom - frame.maxY - min(16, room)
            } else if !isReachable(element), abs(frame.midY - (top + bottom) / 2) > 8 {
                // In the clear but still not reachable, as when something floats over it there: to the middle.
                shift = (top + bottom) / 2 - frame.midY
            }
            // After a drag that did not move it, the next one starts from the container's other margin.
            guard abs(shift) >= 1, drag(by: shift, toReveal: element, in: container, fromTrailing: misses == 1) else {
                return
            }
            settle(element)
            guard element.exists else { return }
            // A drag that did not move it: the page is at its end, or was still moving (the keyboard leaving, a bar
            // coming back). Measured again, it gets one more try.
            if abs(element.frame.minY - frame.minY) < 1 {
                misses += 1
                if misses == 2 { return }
            } else {
                misses = 0
            }
        }
    }

    /// Waits up to 2 s until the element's frame holds still between two reads 0.2 s apart: after the keyboard leaves
    /// or a bar comes back, the page moves on for a moment, and a frame read then is already wrong (#232).
    @MainActor private func settle(_ element: XCUIElement) {
        var last = element.exists ? element.frame : .null
        for _ in 0..<10 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            let now = element.exists ? element.frame : .null
            if now == last { return }
            last = now
        }
    }

    /// Drags the scroll container (`container`, or else the one the element sits in) by `distance`, up when negative:
    /// at most a third of the screen and no more than fits between the bars, slowly, and holding before it lets go, so
    /// it does not glide on. The drag starts in the container's own margin, on a point that no button, text field or
    /// switch covers, so it cannot count as a tap (at the accessibility sizes a setup row's Aanwezig button runs the
    /// row's whole width, #232). Fails, saying why, when there is no such point.
    @discardableResult
    @MainActor private func drag(by distance: CGFloat, toReveal element: XCUIElement,
                                 in container: XCUIElement? = nil, fromTrailing: Bool = false) -> Bool {
        let snapshot: XCUIElementSnapshot
        do { snapshot = try app.snapshot() } catch {
            XCTFail("no snapshot of the screen to drag from, for \(element): \(error)")
            return false
        }
        var containers: [CGRect] = [], controls: [CGRect] = [], content: [CGRect] = []
        collectFrames(snapshot, containers: &containers, controls: &controls, content: &content)
        let screen = app.frame
        let x = element.exists ? element.frame.midX : screen.midX
        let box = container.map { $0.frame }
            ?? containers.filter { $0.minX <= x && x <= $0.maxX }.max { $0.width * $0.height < $1.width * $1.height }
        let space = clearSpace(for: element)
        guard let box else {
            XCTFail("no scroll container under \(element): \(placeDescription(element))")
            return false
        }
        let area = CGRect(x: max(box.minX, screen.minX), y: max(box.minY, space.top),
                          width: min(box.maxX, screen.maxX) - max(box.minX, screen.minX),
                          height: min(box.maxY, space.bottom) - max(box.minY, space.top))
        let limit = min(screen.height / 3, area.height - 32)
        guard area.width > 8, limit > 8 else {
            XCTFail("no room to drag \(box) in, for \(element): \(placeDescription(element))")
            return false
        }
        let step = min(max(distance, -limit), limit)
        // The drag runs from `y` to `y + step`, both 16 pt inside the area; it starts where it has the most room.
        let low = area.minY + 16 + max(0, -step), high = area.maxY - 16 - max(0, step)
        let heights = Array(stride(from: low, through: high, by: 8))
        // In the container's margin beside its content (rows, text, controls), never closer than 4 pt to its edge; the
        // leading margin first, the trailing one when `fromTrailing` (in landscape a drag from the leading margin, near
        // the screen's side, did not scroll the wide setup list, #232).
        let inside = content.filter { $0.minX >= area.minX && $0.maxX <= area.maxX && $0.maxY > area.minY
            && $0.minY < area.maxY }
        let left = inside.map(\.minX).min() ?? area.minX + 12, right = inside.map(\.maxX).max() ?? area.maxX - 12
        let edges = [max(area.minX + 4, left - 8), min(area.maxX - 4, right + 8)]
        for edge in fromTrailing ? edges.reversed() : edges {
            for y in step > 0 ? heights : heights.reversed() {
                let point = CGPoint(x: edge, y: y)
                guard !controls.contains(where: { $0.contains(point) }) else { continue }
                let start = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: point.x, dy: point.y))
                start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: step)),
                            withVelocity: .slow, thenHoldForDuration: 0.3)
                return true
            }
        }
        XCTFail("no point free of controls at the edges of \(area) to drag from, for \(element)")
        return false
    }

    /// The frames of the scroll containers, of the controls a touch could start on, and of the content (rows, text,
    /// images and controls), from one snapshot of the screen.
    @MainActor private func collectFrames(_ snapshot: XCUIElementSnapshot, containers: inout [CGRect],
                                          controls: inout [CGRect], content: inout [CGRect]) {
        let controlTypes: [XCUIElement.ElementType] = [.button, .textField, .secureTextField, .switch, .toggle, .link,
                                                       .menuButton, .popUpButton, .segmentedControl, .slider, .stepper]
        let frame = snapshot.frame
        if [.scrollView, .collectionView, .table].contains(snapshot.elementType) { containers.append(frame) }
        if controlTypes.contains(snapshot.elementType) { controls.append(frame) }
        if controlTypes.contains(snapshot.elementType) || [.cell, .staticText, .image].contains(snapshot.elementType),
           frame.width > 0, frame.height > 0 { content.append(frame) }
        for child in snapshot.children {
            collectFrames(child, containers: &containers, controls: &controls, content: &content)
        }
    }

    /// The clear space for the element: from the navigation bar's bottom to the top of the highest bar that floats over
    /// the element's column at the bottom: the Start bar (unless the element is Start or Ander plan), the Wissel bar
    /// (unless it is one of its own controls), the tab bar; or the window's bottom.
    @MainActor private func clearSpace(for element: XCUIElement) -> (top: CGFloat, bottom: CGFloat) {
        let screen = window().frame
        let exists = element.exists
        let frame = exists ? element.frame : screen, identifier = exists ? element.identifier : ""
        let navigationBar = app.navigationBars.firstMatch
        let top = navigationBar.exists ? navigationBar.frame.maxY : screen.minY
        var bottom = exists ? clearBottom(for: element) : screen.maxY
        let bars: [(bar: XCUIElement, own: Set<String>)] = [
            (app.descendants(matching: .any)["setup.actions"], ["setup.start", "setup.anotherPlan"]),
            (app.descendants(matching: .any)["live.actions"], ["live.undo", "live.wissel", "live.newMatch"]),
            (app.matchShortcut, ["spelers.match"]),
            (app.tabBars.firstMatch, []),
        ]
        for (bar, own) in bars where !own.contains(identifier) && bar.exists {
            let barFrame = bar.frame
            if barFrame.minX < frame.maxX, barFrame.maxX > frame.minX { bottom = min(bottom, barFrame.minY) }
        }
        return (top, bottom)
    }

    @MainActor private func tapReveal(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    /// Keeps a screenshot with the test result, and writes it to `TEST_RUNNER_VERVANGING_SHOTS` when that is set.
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
