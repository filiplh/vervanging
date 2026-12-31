import XCTest

/// The end of the match and the team history (#104): after a full match the end screen shows each player's minutes
/// (blocks × block length), the match is saved into the history once, the Spelers screen shows the same minutes as
/// season totals over "1 match", Wis geschiedenis (in Dit seizoen, #304) asks first and then resets the totals to 0, and the next
/// setup with the history switch on plans with that history (catch-up, decision #28).
///
/// Every test gives the app its own storage folder through `VERVANGING_STORAGE_DIR` and a fixed first seed through
/// `VERVANGING_SEED` (both read by debug builds only). The checks wait for elements instead of reading them at once.
final class EndUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!
    /// When the last Wissel tap was sent: taps are kept more than 600 ms apart, so none is taken as a double tap.
    private var lastWissel = Date.distantPast

    private let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë"]
    private let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5"]
    private let basisvijf = ["4", "7", "8", "10", "11"]

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("end-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - The end and the season totals

    @MainActor
    func testAFullMatchShowsTheMinutesAndAddsThemToTheSeasonTotals() throws {
        try plantRoster(12)
        try startMatch()
        for next in 2...12 { tapWissel(expecting: "Blok \(next) van 12") }
        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))

        // 12 players, 12 blocks of 3:20 with five on court: every player 5 blocks, 16:40.
        for number in numbers {
            let row = element("live.minutes.\(number)")
            reveal(row)
            XCTAssertEqual(row.value as? String, "16:40", "#\(number) on the end screen")
        }
        let history = try storedHistory()
        XCTAssertEqual(history["version"] as? Int, 1)
        let matches = try XCTUnwrap(history["matches"] as? [[String: Any]])
        XCTAssertEqual(matches.count, 1, "the match is saved once")
        XCTAssertEqual((matches[0]["seconds"] as? [String: Int])?.values.sorted(), Array(repeating: 1000, count: 12))

        // Nieuwe match: setup counts the saved match.
        let newMatch = app.buttons["live.newMatch"]
        XCTAssertTrue(newMatch.appears(timeout: 5))
        newMatch.tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        let note = app.staticTexts["setup.historyNote"]
        reveal(note)
        XCTAssertTrue(waitFor(note, labelContaining: "1 match bewaard."))

        // The Spelers screen shows the same minutes as season totals.
        openSpelers()
        expectSeason("1 match")
        app.expectMatchShortcut("Naar Match")
        for number in numbers {
            let total = element("spelers.total.\(number)")
            reveal(total)
            XCTAssertEqual(total.label, "speeltijd 16:40 min", "#\(number) season total")
        }

        // A relaunch on the end screen counts nothing twice.
        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        expectSeason("1 match")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)
        app.tapMatchShortcut("Naar Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5), "a fresh launch leads to the next setup")
    }

    @MainActor
    func testUndoOfTheEndTakesTheMatchOutOfTheHistory() throws {
        try plantRoster(12)
        try startMatch()
        for next in 2...12 { tapWissel(expecting: "Blok \(next) van 12") }
        tapWissel(expecting: "Einde match")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)

        let undo = app.buttons["live.undo"]
        XCTAssertTrue(waitFor(undo, enabled: true))
        undo.tap()
        XCTAssertTrue(app.staticTexts["Blok 12 van 12"].appears(timeout: 5))
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 0)
        tapWissel(expecting: "Einde match")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "ending again counts it once")
    }

    /// Spelers' own way to the result (#304): after Einde match the totals and the count of matches are new and the
    /// action reads Bekijk resultaat. It opens the result after a change of a player's name, and after Back to setup too.
    /// After Ongedaan maken the totals are back to 0 and the action leads to block 12; Nieuwe match ends the way back.
    @MainActor
    func testBekijkResultaatLeadsBackToTheResultAndTheTotalsFollowAnUndo() throws {
        try plantRoster(12)
        try startMatch()
        for next in 2...12 { tapWissel(expecting: "Blok \(next) van 12") }
        openSpelers()
        expectSeason("Nog geen matchen")
        app.tapMatchShortcut("Terug naar de match · Blok 12")
        tapWissel(expecting: "Einde match")
        let minutes = try tableMinutes()

        // The totals are new, and a changed name does not stand in the way.
        openSpelers()
        expectSeason("1 match")
        XCTAssertEqual(element("spelers.total.4").label, "speeltijd 16:40 min")
        XCTAssertFalse(element("spelers.runningNote").exists, "no match is running")
        save("spelers-result")
        rename("4", to: "Lotje")
        app.tapMatchShortcut("Bekijk resultaat")
        expectTheResult()
        XCTAssertEqual(try tableMinutes(), minutes, "the same minutes")

        // Back to setup, then straight to the result again.
        goBack()
        openSpelers()
        app.tapMatchShortcut("Bekijk resultaat")
        expectTheResult()
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "in the history once")

        // The tab keeps what Match showed, whatever the action does.
        goBack()
        openSpelers()
        app.openTab("Match")
        XCTAssertFalse(app.navigationBars["Einde match"].exists, "the Match tab still shows setup")
        openSpelers()
        app.tapMatchShortcut("Bekijk resultaat")
        expectTheResult()

        // Undo: the match is no longer in the totals, and the action leads to the last block.
        let undo = app.buttons["live.undo"]
        XCTAssertTrue(waitFor(undo, enabled: true), "Ongedaan maken is still there")
        undo.tap()
        XCTAssertTrue(app.staticTexts["Blok 12 van 12"].appears(timeout: 5))
        openSpelers()
        expectSeason("Nog geen matchen")
        XCTAssertEqual(element("spelers.total.4").label, "speeltijd 0:00 min")
        app.tapMatchShortcut("Terug naar de match · Blok 12")
        tapWissel(expecting: "Einde match")

        // Nieuwe match: the result is no longer offered.
        Thread.sleep(forTimeInterval: 0.7)
        app.buttons["live.newMatch"].tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        openSpelers()
        expectSeason("1 match")
        app.tapMatchShortcut("Naar Match")
        XCTAssertTrue(app.buttons["setup.start"].appears(timeout: 5), "setup for the next match")
        XCTAssertFalse(app.navigationBars["Einde match"].exists)
    }

    /// A double tap on Einde match keeps the end screen (#282): the end redraws the button as Nieuwe match within a
    /// frame, and the second tap lands on it within 600 ms of Einde match, so it is ignored. A tap after that opens setup.
    @MainActor
    func testADoubleTapOnEindeMatchKeepsTheEndScreen() throws {
        try plantRoster(12)
        try startMatch()
        for next in 2...12 { tapWissel(expecting: "Blok \(next) van 12") }
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5))
        XCTAssertEqual(app.buttons["live.wissel"].label, "Einde match")
        Thread.sleep(forTimeInterval: max(0, 0.7 - Date().timeIntervalSince(lastWissel)))
        app.buttons["live.wissel"].doubleTap()
        let endedAt = Date()

        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        let newMatch = app.buttons["live.newMatch"]
        XCTAssertTrue(newMatch.appears(timeout: 5))
        XCTAssertTrue(waitFor(app.buttons["live.undo"], enabled: true), "Ongedaan maken is still in reach")
        XCTAssertTrue(app.navigationBars["Einde match"].exists, "still on the end screen")
        XCTAssertFalse(app.navigationBars["Match"].exists, "setup did not open")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "the match ended once")

        // Spelers and back through Match (#303): the same result, Nieuwe match still leads to setup.
        openSpelers()
        returnToTheResult()
        XCTAssertTrue(waitFor(app.buttons["live.undo"], enabled: true), "Ongedaan maken is still in reach")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "still once after Spelers")

        // After the interval Nieuwe match opens setup as before.
        Thread.sleep(forTimeInterval: max(0, 0.7 - Date().timeIntervalSince(endedAt)))
        XCTAssertTrue(newMatch.appears(timeout: 5))
        newMatch.tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        XCTAssertFalse(app.buttons["setup.backToMatch"].exists, "no match to go back to")
    }

    /// The result through Spelers (#303): after Einde match, Spelers and back through Match reopen the same result, with
    /// the same minutes, Ongedaan maken still there and the match in the history once; tapping Match again keeps it.
    /// Only Ongedaan maken reopens the last block (and takes the match out of the history). After Einde match again,
    /// Back leads to setup, with no match to go back to, and the history still holds the match once.
    @MainActor
    func testTheResultStaysThroughSpelersAndBackLeadsToSetup() throws {
        try plantRoster(12)
        try startMatch()
        for next in 2...12 { tapWissel(expecting: "Blok \(next) van 12") }
        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        let minutes = try tableMinutes()
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)

        openSpelers()
        expectSeason("1 match")
        returnToTheResult()
        let undo = app.buttons["live.undo"]
        XCTAssertTrue(waitFor(undo, enabled: true), "Ongedaan maken is still there")
        XCTAssertFalse(app.staticTexts["Blok 12 van 12"].exists, "the last block stays closed")
        XCTAssertEqual(try tableMinutes(), minutes, "the same minutes")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "no second history entry")

        // Tapping Match again keeps the result.
        app.tabButton("Match").tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.navigationBars["Einde match"].exists, "tapping Match again keeps the result")
        XCTAssertFalse(app.staticTexts["Blok 12 van 12"].exists)

        // Only Ongedaan maken reopens the last block.
        undo.tap()
        XCTAssertTrue(app.staticTexts["Blok 12 van 12"].appears(timeout: 5), "Ongedaan maken reopens the last block")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 0)
        tapWissel(expecting: "Einde match")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)
        openSpelers()
        returnToTheResult()
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1, "still once")

        // Back leads to setup, which does not offer the ended match again (Spelers does, #304).
        goBack()
        XCTAssertFalse(app.buttons["setup.backToMatch"].exists, "no match to go back to")
        XCTAssertTrue(app.tabButton("Match").isSelected)
        openSpelers()
        app.openTab("Match")
        XCTAssertFalse(app.navigationBars["Einde match"].exists, "Match keeps setup after Back")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)
    }

    // MARK: - Wis geschiedenis

    @MainActor
    func testWisGeschiedenisAsksFirstThenResetsTheTotals() throws {
        try plantRoster(12)
        try plantHistory(["1": 1000, "2": 4000, "3": 600])
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        expectSeason("1 match")
        XCTAssertEqual(element("spelers.total.4").label, "speeltijd 16:40 min")
        XCTAssertEqual(element("spelers.total.7").label, "speeltijd 1:06:40 min", "h:mm:ss from an hour on")
        XCTAssertEqual(element("spelers.total.5").label, "speeltijd 0:00 min", "a player in no saved match")

        // Annuleren keeps everything.
        openSeason()
        let clear = app.buttons["spelers.clearHistory"]
        XCTAssertTrue(waitFor(clear, enabled: true))
        clear.tap()
        let alert = app.alerts["De geschiedenis van alle vorige matchen wissen?"]
        XCTAssertTrue(alert.appears(timeout: 5), "asks first")
        alert.buttons["Annuleren"].tap()
        XCTAssertTrue(waitForGone(alert))
        closeSeason()
        XCTAssertEqual(element("spelers.total.4").label, "speeltijd 16:40 min")
        XCTAssertEqual((try storedHistory()["matches"] as? [Any])?.count, 1)

        // Wis geschiedenis empties it.
        openSeason()
        clear.tap()
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["Wis geschiedenis"].tap()
        XCTAssertTrue(waitForGone(alert))
        XCTAssertTrue(waitFor(element("spelers.historyMessage"), label: "Geschiedenis gewist."))
        XCTAssertTrue(waitFor(clear, enabled: false), "nothing left to clear")
        XCTAssertTrue(waitFor(element("spelers.seasonNote"), label: "Speeltijd dit seizoen: nog geen matchen bewaard."))
        closeSeason()
        expectSeason("Nog geen matchen")
        for number in numbers {
            let total = element("spelers.total.\(number)")
            reveal(total)
            XCTAssertEqual(total.label, "speeltijd 0:00 min", "#\(number) back to 0")
        }
        let history = try storedHistory()
        XCTAssertEqual((history["matches"] as? [Any])?.count, 0)
        XCTAssertNotNil(history["clearedAt"] as? String)

        // The Match screen agrees.
        openSetupTab()
        let note = app.staticTexts["setup.historyNote"]
        reveal(note)
        XCTAssertTrue(waitFor(note, label: "Nog geen matchen bewaard."))
    }

    // MARK: - The next setup

    @MainActor
    func testTheNextSetupWithTheSwitchOnUsesTheHistory() throws {
        // 11 players: 60 places leave five uneven places (6 blocks instead of 5). The five who played least before
        // (#12, #13, #14, #15, #21, ids 6 to 10) get them.
        try plantRoster(11)
        var seconds: [String: Int] = [:]
        for id in 1...11 { seconds[String(id)] = (6...10).contains(id) ? 0 : 1200 }
        try plantHistory(seconds)
        let setup: [String: Any] = ["version": 1, "useHistory": true, "startingFive": [1, 2, 3, 4, 5]]
        try JSONSerialization.data(withJSONObject: setup).write(to: storageDir.appendingPathComponent("setup.json"))

        app.launch()
        openSetupTab()
        let note = app.staticTexts["setup.historyNote"]
        reveal(note)
        XCTAssertTrue(waitFor(note, labelContaining: "1 match bewaard."))
        XCTAssertEqual(app.switches["setup.useHistory"].value as? String, "1")
        for number in ["12", "13", "14", "15", "21"] {
            let row = element("setup.row.\(number)")
            reveal(row)
            XCTAssertTrue((row.value as? String)?.hasPrefix("6 blokken") == true, "#\(number) catches up: \(row.value ?? "")")
        }
        for number in ["4", "7", "8", "10", "11", "23"] {
            let row = element("setup.row.\(number)")
            reveal(row)
            XCTAssertTrue((row.value as? String)?.hasPrefix("5 blokken") == true, "#\(number): \(row.value ?? "")")
        }
    }

    // MARK: - Helpers

    /// Waits until the season summary on Spelers counts these matches: "Nog geen matchen", "1 match".
    @MainActor private func expectSeason(_ matches: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = app.buttons["spelers.season"]
        XCTAssertTrue(card.waitUntil(NSPredicate(format: "value == %@", "\(matches) dit seizoen")),
                      "the season summary: \(card.exists ? "\(card.value ?? "")" : "none")", file: file, line: line)
    }

    /// Opens Dit seizoen from the season summary (#304), and closes it again.
    @MainActor private func openSeason() {
        let card = app.buttons["spelers.season"]
        XCTAssertTrue(card.appears(timeout: 5))
        card.waitUntilStill()
        card.tap()
        XCTAssertTrue(app.navigationBars["Dit seizoen"].appears(timeout: 5), "the summary opens Dit seizoen")
        app.navigationBars["Dit seizoen"].waitUntilStill()
    }

    @MainActor private func closeSeason() {
        app.buttons["spelers.seasonSheet.done"].tap()
        XCTAssertTrue(app.navigationBars["Dit seizoen"].waitUntilGone(), "Klaar closes Dit seizoen")
    }

    /// Gives a player another name in the edit sheet on Spelers.
    @MainActor private func rename(_ number: String, to name: String) {
        let edit = app.buttons["spelers.edit.\(number)"]
        reveal(edit)
        edit.tap()
        let field = app.textFields["spelers.sheet.name"]
        XCTAssertTrue(field.appearsAndStill(timeout: 5), "the edit form")
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 20) + name)
        app.buttons["spelers.sheet.save"].tap()
        XCTAssertTrue(field.waitUntilGone(), "Bewaren closes the sheet")
        XCTAssertTrue(waitFor(element("spelers.player.\(number)"), label: "#\(number) \(name)"))
    }

    /// The result, with Match selected.
    @MainActor private func expectTheResult(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(app.navigationBars["Einde match"].appears(timeout: 5), "the result opens", file: file, line: line)
        XCTAssertTrue(app.buttons["live.newMatch"].appears(timeout: 5), file: file, line: line)
        XCTAssertTrue(app.tabButton("Match").isSelected, file: file, line: line)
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

    @MainActor private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    @MainActor private func plantRoster(_ count: Int) throws {
        let players = (0..<count).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    @MainActor private func plantHistory(_ seconds: [String: Int]) throws {
        let object: [String: Any] = ["version": 1, "useHistory": false, "clearedAt": NSNull(),
                                     "matches": [["id": "2026-11-01T10:00:00.000Z", "seconds": seconds]]]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("history.json"))
    }

    @MainActor private func storedHistory() throws -> [String: Any] {
        let data = try Data(contentsOf: storageDir.appendingPathComponent("history.json"))
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// Opens setup, picks the basisvijf and taps Start: the live screen opens at block 1.
    @MainActor private func startMatch() throws {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        openSetupTab()
        for number in basisvijf { tapReveal(app.buttons["setup.basis.\(number)"]) }
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5))
    }

    @MainActor private func openSetupTab() {
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    /// Back to the result through the Match tab, from Spelers (#303).
    @MainActor private func returnToTheResult() {
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"), "the Match tab can be tapped")
        app.tabButton("Match").tap()
        XCTAssertTrue(app.navigationBars["Einde match"].appears(timeout: 5), "Match leads back to the result")
        XCTAssertTrue(app.buttons["live.newMatch"].appears(timeout: 5))
        XCTAssertTrue(app.tabButton("Match").isSelected)
    }

    /// The back button: in the navigation bar on the iPhone 17 Pro; on the iPhone Duo's outer screen in a side column,
    /// as the button `BackButton` without a label (#263).
    @MainActor private func goBack() {
        let inBar = app.navigationBars.buttons["Match"].firstMatch
        let inColumn = app.buttons["BackButton"].firstMatch
        let end = Date().addingTimeInterval(5)
        while !inBar.exists, !inColumn.exists, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
        XCTAssertTrue(inBar.exists || inColumn.exists, "the back button to setup")
        (inBar.exists ? inBar : inColumn).tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5), "Back leads to setup")
    }

    /// Every player's minutes in the result's table, whose rows always exist.
    @MainActor private func tableMinutes() throws -> [String] {
        try numbers.map { number in
            let row = element("live.minutes.\(number)")
            XCTAssertTrue(row.appears(timeout: 5), "missing minutes row for #\(number)")
            let value = try XCTUnwrap(row.value as? String, "missing minutes for #\(number)")
            XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "empty minutes for #\(number)")
            return value
        }
    }

    @MainActor private func openSpelers() {
        XCTAssertTrue(app.tabButton("Spelers").appears(timeout: 10))
        app.openTab("Spelers")
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5))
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

    /// Whether the element can be tapped where it is: on screen, clear of the Start bar on setup (#150: a tap there
    /// would land on Start; only its own buttons lie inside it), and on the live screen above the Wissel bar. A control
    /// also lies below the navigation bar and above the tab bar: `isHittable` counts one under a bar, and a tap there
    /// lands on the bar (#237).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let startBar = app.descendants(matching: .any)["setup.actions"]
        if startBar.exists, !["setup.start", "setup.anotherPlan"].contains(element.identifier),
           element.frame.intersects(startBar.frame) { return false }
        let bar = app.descendants(matching: .any)["live.actions"]
        if bar.exists, element.frame.maxY > bar.frame.minY { return false }
        guard [.button, .switch, .textField].contains(element.elementType) else { return true }
        let navigationBar = app.navigationBars.firstMatch
        if navigationBar.exists, element.frame.minY < navigationBar.frame.maxY { return false }
        return element.frame.maxY <= clearSpace(for: element).bottom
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

    /// Where the element is, against the clear space, for a failure message.
    @MainActor private func placeDescription(_ element: XCUIElement) -> String {
        guard element.exists else { return "it does not exist" }
        let space = clearSpace(for: element)
        return "frame \(element.frame), clear space y \(space.top)...\(space.bottom), hittable \(element.isHittable)"
    }

    /// Drags the page in slow, held steps until an element that exists lies in the clear, 24 pt inside the clear space
    /// (there the scroll edges no longer blur it, and a tap lands on it), and to the middle of it when it still cannot be
    /// tapped there; one taller than the clear space gets its top there. At most 16 drags; it stops early when two drags
    /// in a row no longer move the element (the page is at its end) or none can start. As SetupUITests'
    /// `nudgeIntoTheClear` (#229): a swipe flings the page a distance that varies with how the events arrive, and can
    /// carry a control past the clear space (#223).
    @MainActor private func nudgeIntoTheClear(_ element: XCUIElement, in container: XCUIElement? = nil) {
        var misses = 0
        for _ in 0..<16 {
            guard element.exists else { return }
            let frame = element.frame
            let space = clearSpace(for: element)
            let top = space.top + 24, bottom = space.bottom - 24
            let room = max(0, (bottom - top - frame.height) / 2)
            var shift: CGFloat = 0
            if frame.height > bottom - top {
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
    /// the element's column at the bottom of the screen (the Wissel bar, unless the element is one of its own controls;
    /// the Start bar, unless it is Start or Ander plan; the tab bar), or the screen's bottom.
    @MainActor private func clearSpace(for element: XCUIElement) -> (top: CGFloat, bottom: CGFloat) {
        let screen = app.frame
        let exists = element.exists
        let frame = exists ? element.frame : screen, identifier = exists ? element.identifier : ""
        let navigationBar = app.navigationBars.firstMatch
        let top = navigationBar.exists ? navigationBar.frame.maxY : screen.minY
        var bottom = screen.maxY
        let bars: [(bar: XCUIElement, own: Set<String>)] = [
            (app.descendants(matching: .any)["live.actions"], ["live.undo", "live.wissel", "live.newMatch"]),
            (app.descendants(matching: .any)["setup.actions"], ["setup.start", "setup.anotherPlan"]),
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

    @MainActor private func wait(_ element: XCUIElement, _ predicate: NSPredicate) -> Bool {
        element.waitUntil(predicate)
    }

    @MainActor private func waitFor(_ element: XCUIElement, label: String) -> Bool {
        wait(element, NSPredicate(format: "label == %@", label))
    }

    @MainActor private func waitFor(_ element: XCUIElement, labelContaining text: String) -> Bool {
        wait(element, NSPredicate(format: "label CONTAINS %@", text))
    }

    @MainActor private func waitFor(_ element: XCUIElement, enabled: Bool) -> Bool {
        wait(element, NSPredicate(format: "enabled == %@", NSNumber(value: enabled)))
    }

    @MainActor private func waitForGone(_ element: XCUIElement) -> Bool {
        element.waitUntilGone()
    }
}
