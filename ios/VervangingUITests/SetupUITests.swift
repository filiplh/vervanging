import Vision
import XCTest

/// The match setup screen (#101), Opstelling (#305): Aanwezig in its sheet, the basisvijf on its board, the schema, the
/// history switch, the plan grid with swaps, the refusals before Start, the draft across a trip to Spelers, and the last
/// match's attendance and basisvijf pre-ticked on the next setup.
///
/// Every test gives the app its own storage folder through `VERVANGING_STORAGE_DIR` and a fixed first seed through
/// `VERVANGING_SEED` (both read by debug builds only), so the roster is known and the plan is the same every run. The
/// checks do not depend on the seed's plan beyond what the planner guarantees.
final class SetupUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!

    private var setupFile: URL { storageDir.appendingPathComponent("setup.json") }

    /// Numbers in roster order; the screen lists them by number.
    private let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë",
                         "Roos", "Kato", "Nina"]
    private let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5", "6", "9", "17"]

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("setup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        XCUIDevice.shared.appearance = ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] == "dark"
            ? .dark : .light
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        XCUIDevice.shared.appearance = .light
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - 12 players, gelijke minuten: a 12 × 12 grid, 5 blocks each

    @MainActor
    func testTwelvePlayersEqualMinutesGiveATwelveByTwelveGridWithFiveBlocksEach() throws {
        try plantRoster(12)
        openSetup()
        XCTAssertEqual(countsText(), "Aanwezig: 12 · Basisvijf: 0 van 5", "everyone is ticked before the first match")
        XCTAssertEqual(note(), "Kies nog 5 spelers voor de basisvijf om het plan te zien.")

        pickBasisvijf(["4", "7", "8", "10", "11"])
        let equal = app.buttons["Gelijke minuten"]
        reveal(equal)
        XCTAssertTrue(equal.isSelected, "gelijke minuten is the default schema")
        XCTAssertEqual(countsText(), "Aanwezig: 12 · Basisvijf: 5 van 5")

        reveal(app.descendants(matching: .any)["setup.grid"])
        for b in 1...12 {
            XCTAssertTrue(app.staticTexts["setup.block.\(b)"].appears(timeout: 5), "block column \(b)")
        }
        XCTAssertFalse(app.staticTexts["setup.block.13"].exists)
        XCTAssertEqual(app.staticTexts["setup.blocks"].label, "12 blokken van 3:20")
        let rows = gridRows()
        XCTAssertEqual(rows.count, 12)
        for row in rows {
            XCTAssertTrue(blocks(row).count == 5, "\(row.label): \(row.value as? String ?? "")")
            XCTAssertEqual(minutes(row), "16:40", row.label)
        }
        // The basisvijf rows come first.
        XCTAssertEqual(rows.prefix(5).map(\.label), ["#4 Lotte", "#7 Fien", "#8 Mila", "#10 Noor", "#11 Lien"])
        for row in rows.prefix(5) { XCTAssertEqual(blocks(row).first, 1, "\(row.label) starts") }
        reveal(app.buttons["setup.start"])
        XCTAssertTrue(app.buttons["setup.start"].isEnabled)

        // The other schema for the same twelve: 8 blocks of 5:00.
        tapReveal(app.buttons["Blokken van 5 minuten"])
        XCTAssertTrue(app.staticTexts["setup.blocks"].waitUntil(NSPredicate(format: "label == '8 blokken van 5:00'")))
        reveal(app.descendants(matching: .any)["setup.grid"])
        XCTAssertEqual(gridRows().map { blocks($0).count }.reduce(0, +), 40, "five on court in each of the 8 blocks")
    }

    @MainActor
    func testFiveMinuteBlocksGiveEightColumns() throws {
        try plantRoster(10)
        openSetup()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        tapReveal(app.buttons["Blokken van 5 minuten"])
        reveal(app.descendants(matching: .any)["setup.grid"])
        XCTAssertTrue(app.staticTexts["setup.block.8"].appears(timeout: 5))
        XCTAssertFalse(app.staticTexts["setup.block.9"].exists)
        XCTAssertEqual(app.staticTexts["setup.blocks"].label, "8 blokken van 5:00")
        for row in gridRows() {
            XCTAssertEqual(blocks(row).count, 4, row.label)
            XCTAssertEqual(minutes(row), "20:00", row.label)
        }
    }

    // MARK: - Swaps

    @MainActor
    func testSwappingTwoPlayersUpdatesTheGridAndTheMinutes() throws {
        // 9 players in blocks of 5 minutes: 40 places, so 4 players get 5 blocks (25:00) and 5 get 4 (20:00).
        try plantRoster(9)
        openSetup()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        tapReveal(app.buttons["Blokken van 5 minuten"])
        reveal(app.descendants(matching: .any)["setup.grid"])
        XCTAssertTrue(app.staticTexts["setup.block.8"].appears(timeout: 5))

        let bench = gridRows().dropFirst(5)
        var pair: (XCUIElement, XCUIElement)?
        for a in bench { for b in bench where minutes(a) != minutes(b) && pair == nil { pair = (a, b) } }
        let (a, b) = try XCTUnwrap(pair, "two bench players with different minutes")
        let aLabel = a.label, bLabel = b.label
        let aBefore = a.value as? String, bBefore = b.value as? String

        // Each row is scrolled into the clear before its tap: `reveal` on the grid stops as soon as part of it can be
        // tapped, and a bench row left under the Start bar's strip takes no tap (#237).
        tapReveal(a)
        let picked = "\(aLabel) gekozen. Tik de speler aan om mee te ruilen."
        XCTAssertEqual(message(becoming: picked), picked)
        XCTAssertTrue(waitFor(a, selected: true))
        tapReveal(b)
        let swapped = "\(name(aLabel)) en \(name(bLabel)) geruild."
        XCTAssertEqual(message(becoming: swapped), swapped)
        let aAfter = row(aLabel), bAfter = row(bLabel)
        XCTAssertEqual(aAfter.value as? String, bBefore, "the rows are swapped, blocks and minutes")
        XCTAssertEqual(bAfter.value as? String, aBefore)
        XCTAssertNotEqual(minutes(aAfter), aBefore.flatMap(minutes(of:)), "the minutes changed")

        // A starter and a bench player cannot swap, with the web app's message.
        let starter = gridRows()[0]
        let starterLabel = starter.label
        let starterBefore = starter.value as? String
        tapReveal(starter)
        XCTAssertTrue(waitFor(starter, selected: true))
        tapReveal(row(aLabel))
        let refused = "Wissel \(starterLabel) en \(aLabel) kan niet: de ene staat in de basisvijf en de andere niet."
        XCTAssertEqual(message(becoming: refused), refused)
        XCTAssertEqual(row(starterLabel).value as? String, starterBefore)
    }

    // MARK: - Start refused

    @MainActor
    func testStartIsRefusedWithTooFewPresentOrAnIncompleteBasisvijf() throws {
        try plantRoster(6)
        openSetup()

        // Basisvijf incomplete.
        pickBasisvijf(["4", "7", "8", "10"])
        XCTAssertEqual(note(), "Kies nog 1 speler voor de basisvijf om het plan te zien.")
        reveal(app.buttons["setup.start"])
        XCTAssertFalse(app.buttons["setup.start"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["setup.grid"].exists)

        // Fewer than 5 present.
        togglePresent("11", "12")
        XCTAssertEqual(note(), "Vink minstens 5 aanwezige spelers aan.")
        XCTAssertEqual(countsText(), "Aanwezig: 4 · Basisvijf: 4 van 5")
        reveal(app.buttons["setup.start"])
        XCTAssertFalse(app.buttons["setup.start"].isEnabled)
        app.openAttendance()
        app.revealInAttendance(basis("11"))
        XCTAssertFalse(basis("11").isEnabled, "an absent player cannot be in the basisvijf")
        app.closeAttendance()
        XCTAssertFalse(FileManager.default.fileExists(atPath: setupFile.path), "nothing is saved without a start")
    }

    @MainActor
    func testFewerThanFivePlayersOnTheRosterLeadsToSpelers() throws {
        // `TEST_RUNNER_VERVANGING_TEXT_SIZE`, as in WideLayoutUITests, for the PR's screenshots.
        try checkFewerThanFivePlayers(size: ProcessInfo.processInfo.environment["VERVANGING_TEXT_SIZE"])
    }

    /// At the largest text size the board alone fills the screen; the way to Spelers comes before it.
    @MainActor
    func testFewerThanFivePlayersLeadsToSpelersAtTheLargestTextSize() throws {
        try checkFewerThanFivePlayers(size: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    @MainActor private func checkFewerThanFivePlayers(size: String?) throws {
        try plantRoster(4)
        if let size { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        openSetup()
        let tooFew = app.staticTexts["setup.tooFew"]
        XCTAssertTrue(tooFew.appears(timeout: 5))
        XCTAssertEqual(tooFew.label, "Voeg eerst minstens 5 spelers toe bij Spelers.")
        XCTAssertTrue(app.buttons["setup.start"].exists, "Start is there")
        XCTAssertFalse(app.buttons["setup.start"].isEnabled, "and off")
        XCTAssertFalse(app.buttons["setup.attendance"].isEnabled, "Aanwezig waits for five players")
        XCTAssertEqual(vacancies(), 5, "five open spots")
        XCTAssertFalse(app.descendants(matching: .any)["setup.grid"].exists)
        save("setup-too-few")
        XCTAssertTrue(isReachable(app.buttons["setup.toSpelers"]), "the way to Spelers is in view without scrolling")
        app.buttons["setup.toSpelers"].tap()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 5))
    }

    // MARK: - Aanwezig, the board and a new starter (#305)

    /// Aanwezig shows who is present in the bar and opens the sheet: Niemand empties it and the basisvijf, Iedereen ticks
    /// everyone again, a sixth starter is refused, and ticking a starter off frees the spot. The board shows the open
    /// spots and how many are picked, the line under it how many are missing; an open spot leads to Aanwezig too. With
    /// five the plan is there and Start is on.
    @MainActor
    func testAanwezigFillsTheBoardAndFreesASpot() throws {
        try plantRoster(8)
        openSetup()
        let attendance = app.buttons["setup.attendance"], start = app.buttons["setup.start"]
        XCTAssertEqual(attendance.label, "Aanwezig")
        XCTAssertEqual(attendance.value as? String, "8 van 8 spelers")
        XCTAssertEqual(vacancies(), 5)
        XCTAssertEqual(status(), "0 van 5")
        save("setup-empty-five")

        app.openAttendance()
        save("setup-attendance")
        let everyone = app.buttons["setup.everyone"], counts = app.staticTexts["setup.counts"]
        for number in ["4", "7"] { app.toggleInAttendance(basis(number)) }
        XCTAssertEqual(everyone.label, "Niemand")
        everyone.tap()
        XCTAssertTrue(counts.waitUntil(NSPredicate(format: "label == 'Aanwezig: 0 · Basisvijf: 0 van 5'")), counts.label)
        XCTAssertEqual(everyone.label, "Iedereen")
        XCTAssertFalse(basis("4").isEnabled, "nobody present, nobody in the basisvijf")
        everyone.tap()
        XCTAssertTrue(counts.waitUntil(NSPredicate(format: "label == 'Aanwezig: 8 · Basisvijf: 0 van 5'")), counts.label)
        for number in ["4", "7", "8", "10", "11"] { app.toggleInAttendance(basis(number)) }
        XCTAssertFalse(basis("12").isEnabled, "no sixth starter")
        XCTAssertFalse(basis("12").isSelected)
        app.toggleInAttendance(present("8"))
        XCTAssertTrue(counts.waitUntil(NSPredicate(format: "label == 'Aanwezig: 7 · Basisvijf: 4 van 5'")), counts.label)
        XCTAssertFalse(basis("8").isSelected, "the absent player's spot is free")
        XCTAssertFalse(basis("8").isEnabled, "and the absent player cannot start")
        XCTAssertTrue(basis("12").isEnabled, "someone else can")
        save("setup-attendance-absent-starter")
        app.closeAttendance()

        XCTAssertEqual(attendance.value as? String, "7 van 8 spelers")
        XCTAssertEqual(starters(), ["#4 Lotte", "#7 Fien", "#10 Noor", "#11 Lien"])
        XCTAssertEqual(vacancies(), 1)
        XCTAssertEqual(status(), "4 van 5")
        XCTAssertEqual(note(), "Kies nog 1 speler voor de basisvijf om het plan te zien.")
        XCTAssertFalse(start.isEnabled)
        save("setup-one-open-spot")

        tapReveal(app.buttons["setup.vacancy.5"])
        XCTAssertTrue(app.buttons["setup.attendance.done"].appearsAndStill(timeout: 5), "an open spot leads to Aanwezig")
        app.toggleInAttendance(basis("12"))
        app.closeAttendance()
        XCTAssertEqual(vacancies(), 0)
        XCTAssertTrue(start.isEnabled, "five start, so Start is on")
        reveal(app.descendants(matching: .any)["setup.grid"])
        XCTAssertEqual(gridRows().prefix(5).map(\.label), starters(), "the plan goes with the basisvijf")
        XCTAssertEqual(gridRows().count, 7)
    }

    /// A tap on a jersey asks who comes in and offers the whole bench, and only the bench. Annuleren keeps the basisvijf; a
    /// pick puts that player on the spot, with the plan made again and the attendance as it was.
    @MainActor
    func testAJerseyIsReplacedByASubstitute() throws {
        try plantRoster(15)
        openSetup()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        XCTAssertEqual(status(), "Tik om te wijzigen")
        tapReveal(app.buttons["setup.starter.8"])
        let cancel = app.buttons["setup.replace.cancel"], question = app.staticTexts["setup.replace.question"]
        XCTAssertTrue(cancel.appearsAndStill(timeout: 5))
        XCTAssertEqual(question.label, "Wie komt er in de basisvijf voor Mila?")
        save("setup-replace")
        cancel.tap()
        XCTAssertTrue(cancel.waitUntilGone())
        XCTAssertEqual(starters(), ["#4 Lotte", "#7 Fien", "#8 Mila", "#10 Noor", "#11 Lien"], "Annuleren changes nothing")

        tapReveal(app.buttons["setup.starter.8"])
        XCTAssertTrue(cancel.appearsAndStill(timeout: 5))
        let offered = app.buttons.matching(NSPredicate(format: "identifier MATCHES 'setup.replace.[0-9]+'"))
        var seen: [String] = []
        for _ in 0..<6 where seen.count < 10 {
            for label in offered.allElementsBoundByIndex.map(\.label) where !seen.contains(label) { seen.append(label) }
            app.collectionViews["setup.replace.list"].swipeUp(velocity: .slow)
        }
        XCTAssertEqual(seen, ["#5 Zoë", "#6 Roos", "#9 Kato", "#12 Anna", "#13 Elise", "#14 Hanne", "#15 Jade", "#17 Nina",
                              "#21 Lore", "#23 Marie"], "the bench, by number")
        let marie = app.buttons["setup.replace.23"]
        XCTAssertTrue(marie.appearsAndStill(timeout: 5))
        marie.tap()
        XCTAssertTrue(marie.waitUntilGone(), "the pick closes the sheet")
        XCTAssertEqual(starters(), ["#4 Lotte", "#7 Fien", "#10 Noor", "#11 Lien", "#23 Marie"])
        let replaced = "Marie vervangt Mila in de basisvijf."
        XCTAssertEqual(message(becoming: replaced), replaced)
        save("setup-replaced")
        XCTAssertEqual(gridRows().count, 15, "Mila is still present")
        XCTAssertEqual(gridRows().prefix(5).map(\.label), starters(), "the plan follows")
        XCTAssertEqual(countsText(), "Aanwezig: 15 · Basisvijf: 5 van 5")
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5))
        XCTAssertEqual(try storedSetup()["startingFive"] as? [Int], [1, 2, 4, 5, 11])
    }

    /// Exactly five present: they all play all twelve blocks, there is nobody to swap in, and Start is on.
    @MainActor
    func testFivePlayersPlayTheWholeMatch() throws {
        try plantRoster(6)
        openSetup()
        togglePresent("12")
        pickBasisvijf(["4", "7", "8", "10", "11"])
        XCTAssertEqual(status(), "Iedereen speelt")
        for number in ["4", "7", "8", "10", "11"] { XCTAssertFalse(app.buttons["setup.starter.\(number)"].isEnabled) }
        reveal(app.descendants(matching: .any)["setup.grid"])
        for row in gridRows() {
            XCTAssertEqual(blocks(row), Array(1...12), row.label)
            XCTAssertEqual(minutes(row), "40:00", row.label)
        }
        XCTAssertEqual(note(), "Alle vijf spelers spelen de hele match.")
        XCTAssertFalse(app.buttons["setup.anotherPlan"].isEnabled, "there is no other plan")
        XCTAssertTrue(app.buttons["setup.start"].isEnabled)
        save("setup-five-players")
    }

    /// The draft waits while the coach is on Spelers, also when a name changes there and a player is added: the attendance,
    /// the basisvijf, the schema, the opponent and swapped rows. It is not saved: a launch opens with the last started
    /// match's attendance and basisvijf.
    @MainActor
    func testTheDraftWaitsDuringATripToSpelersAndALaunchRestoresTheSavedAttendance() throws {
        try plantRoster(9)
        let saved: [String: Any] = ["version": 1, "useHistory": false, "attendance": [1, 2, 3, 4, 5, 6, 7, 8],
                                    "startingFive": [1, 2, 3, 4, 5]]
        try JSONSerialization.data(withJSONObject: saved).write(to: setupFile)
        openSetup()
        XCTAssertEqual(countsText(), "Aanwezig: 8 · Basisvijf: 5 van 5", "as at the last start")
        togglePresent("7", "15")   // Fien leaves, which frees a spot, and Jade comes.
        pickBasisvijf(["12"])
        tapReveal(app.buttons["Blokken van 5 minuten"])
        let opponent = app.textFields["setup.opponent"]
        tapReveal(opponent)
        opponent.typeText("Gent")
        app.buttons["setup.keyboardDone"].tap()
        let bench = Array(gridRows().dropFirst(5))
        let a = bench[0].label, b = bench[1].label
        tapReveal(row(a))
        tapReveal(row(b))
        let swapped = "\(name(a)) en \(name(b)) geruild."
        XCTAssertEqual(message(becoming: swapped), swapped)
        let plan = gridRows().map { "\($0.label) \($0.value as? String ?? "")" }

        func checkDraft(_ when: String, renamed: Bool = false, players: Int = 9) {
            let lotte = renamed ? "#4 Lotje" : "#4 Lotte"
            reveal(app.buttons["setup.starter.4"])
            XCTAssertEqual(starters(), [lotte, "#8 Mila", "#10 Noor", "#11 Lien", "#12 Anna"], when)
            XCTAssertTrue(app.buttons["Blokken van 5 minuten"].isSelected, when)
            XCTAssertEqual(app.buttons["setup.attendance"].value as? String, "\(players - 1) van \(players) spelers", when)
            reveal(opponent)
            XCTAssertEqual(opponent.value as? String, "Gent", when)
        }
        app.openTab("Spelers")
        openSetupTab()
        checkDraft("after a look at Spelers")
        XCTAssertEqual(gridRows().map { "\($0.label) \($0.value as? String ?? "")" }, plan, "with the swapped rows")

        app.openTab("Spelers")
        app.buttons["spelers.edit.4"].tap()
        let field = app.textFields["spelers.sheet.name"]
        XCTAssertTrue(field.appearsAndStill(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 5) + "Lotje")
        app.buttons["spelers.sheet.save"].tap()
        XCTAssertTrue(field.waitUntilGone())
        openSetupTab()
        checkDraft("after a changed name", renamed: true)
        XCTAssertEqual(gridRows().map { "\($0.label) \($0.value as? String ?? "")" },
                       plan.map { $0.replacingOccurrences(of: "Lotte", with: "Lotje") }, "with the swapped rows")

        app.openTab("Spelers")
        app.buttons["spelers.add"].tap()
        let newName = app.textFields["spelers.name"], newNumber = app.textFields["spelers.number"]
        XCTAssertTrue(newName.appearsAndStill(timeout: 5))
        newName.typeText("Saar")
        newNumber.tap()
        newNumber.typeText("30")
        app.buttons["spelers.submit"].tap()
        XCTAssertTrue(newName.waitUntil(NSPredicate(format: "value == 'Voornaam'")), "added")
        app.buttons["spelers.addSheet.done"].tap()
        XCTAssertTrue(newName.waitUntilGone())
        openSetupTab()
        checkDraft("after a new player", renamed: true, players: 10)
        XCTAssertEqual(gridRows().count, 9, "the new player is present")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        openSetupTab()
        XCTAssertEqual(countsText(), "Aanwezig: 8 · Basisvijf: 5 van 5", "the saved attendance, not the draft")
        XCTAssertEqual(starters(), ["#4 Lotje", "#7 Fien", "#8 Mila", "#10 Noor", "#11 Lien"])
        XCTAssertTrue(app.buttons["setup.start"].isEnabled)
    }

    // MARK: - The last match's attendance and basisvijf (#56)

    @MainActor
    func testLastAttendanceAndBasisvijfArePreTickedOnTheNextSetup() throws {
        try plantRoster(8)
        openSetup()
        togglePresent("13")   // Elise is absent
        pickBasisvijf(["4", "7", "11", "12", "14"])
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5), "Start opens the live screen (#102)")

        let stored = try storedSetup()
        XCTAssertEqual(stored["version"] as? Int, 1)
        XCTAssertEqual(stored["attendance"] as? [Int], [1, 2, 3, 4, 5, 6, 8])
        XCTAssertEqual(stored["startingFive"] as? [Int], [1, 2, 5, 6, 8])

        // Force-quit and open setup again: the app opens on the running match.
        app.terminate()
        app.launch()
        openSetupFromTheRunningMatch()
        XCTAssertEqual(countsText(), "Aanwezig: 7 · Basisvijf: 5 van 5")
        app.openAttendance()
        XCTAssertFalse(present("13").isSelected, "Elise stays unticked")
        for number in ["4", "7", "8", "10", "11", "12", "14"] {
            XCTAssertTrue(present(number).isSelected, "#\(number) present")
        }
        for number in ["4", "7", "11", "12", "14"] { XCTAssertTrue(basis(number).isSelected, "#\(number) in the basisvijf") }
        app.closeAttendance()
        XCTAssertEqual(starters(), ["#4 Lotte", "#7 Fien", "#11 Lien", "#12 Anna", "#14 Hanne"], "on the board")
        reveal(app.descendants(matching: .any)["setup.grid"])
        XCTAssertEqual(gridRows().count, 7, "the plan is shown at once")
    }

    @MainActor
    func testTheHistorySwitchIsRemembered() throws {
        try plantRoster(6)
        openSetup()
        let toggle = app.switches["setup.useHistory"]
        reveal(toggle)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertEqual(app.staticTexts["setup.historyNote"].label, "Nog geen matchen bewaard.")
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertTrue(waitFor(toggle, value: "1"))
        XCTAssertEqual(try storedSetup()["useHistory"] as? Bool, true)

        app.terminate()
        app.launch()
        openSetupTab()
        reveal(app.switches["setup.useHistory"])
        XCTAssertEqual(app.switches["setup.useHistory"].value as? String, "1")
    }

    // MARK: - The plan's LED strips (#240)

    /// Every lit segment of the plan's LED strips has the same width and height in every block, the first block of
    /// each quarter (4, 7 and 10) included: before #240 the lit dot there came out smaller than the others. The strips
    /// are decorative, so the test measures them in each row's screenshot: every run of LED amber, left to right, is one
    /// played block, in the order of the blocks the row's value reads out.
    @MainActor
    func testEveryLitSegmentOfThePlanHasTheSameSize() throws {
        try plantRoster(12)
        openSetup()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        reveal(app.descendants(matching: .any)["setup.grid"])
        var sizes: [Int: [CGSize]] = [:]
        for label in gridRows().map(\.label) {
            let gridRow = row(label)
            reveal(gridRow)
            let played = blocks(gridRow)
            let shot = gridRow.screenshot()
            let segments = try amberRuns(shot)
            if segments.count != played.count {
                let attachment = XCTAttachment(screenshot: shot)
                attachment.name = "\(label): \(segments.count) lit segments for blocks \(played)"
                attachment.lifetime = .keepAlways
                add(attachment)
            }
            XCTAssertEqual(segments.count, played.count, "\(label): one lit segment per block played, \(segments)")
            for (block, size) in zip(played, segments) { sizes[block, default: []].append(size) }
        }
        XCTAssertEqual(Set(sizes.keys), Set(1...12), "a lit segment measured in every block")
        let all = sizes.values.flatMap { $0 }
        let summary = sizes.sorted { $0.key < $1.key }
            .map { "\($0.key): \(Set($0.value.map { "\(Int($0.width))×\(Int($0.height))" }).sorted())" }
            .joined(separator: ", ")
        let widths = all.map(\.width), heights = all.map(\.height)
        // One pixel of slack for the edge a capsule's antialiasing may tip over the amber threshold.
        XCTAssertLessThanOrEqual(widths.max()! - widths.min()!, 1, "every lit segment is as wide, in pixels: \(summary)")
        XCTAssertLessThanOrEqual(heights.max()! - heights.min()!, 1, "every lit segment is as tall, in pixels: \(summary)")
    }

    /// The runs of LED amber in a screenshot, left to right, each as its width and height in pixels. A run is a stretch
    /// of pixel columns that each hold an amber pixel; the board, its white text and the dim bench segments are not
    /// amber.
    @MainActor private func amberRuns(_ shot: XCUIScreenshot) throws -> [CGSize] {
        let image = try XCTUnwrap(shot.image.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // LED amber is #FFC21A (#FFD24D with Increase Contrast): red high, green about three quarters of it, little blue.
        func amber(_ x: Int, _ y: Int) -> Bool {
            let i = (y * width + x) * 4
            let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
            return r >= 160 && g * 100 >= r * 55 && g * 100 <= r * 90 && b * 100 <= r * 50
        }
        var runs: [CGSize] = []
        var x = 0
        while x < width {
            let start = x
            var top = height, bottom = -1
            while x < width {
                let ys = (0..<height).filter { amber(x, $0) }
                guard let first = ys.first, let last = ys.last else { break }
                top = min(top, first)
                bottom = max(bottom, last)
                x += 1
            }
            if x > start { runs.append(CGSize(width: x - start, height: bottom - top + 1)) } else { x += 1 }
        }
        return runs
    }

    // MARK: - The table and the plan board (#176)

    /// The table carries the column labels Nr, Naam, Aanwezig and Basis over its rows.
    @MainActor
    func testTheTableHasItsColumnLabels() throws {
        try plantRoster(6)
        openSetup()
        app.openAttendance()
        let header = app.descendants(matching: .any)["setup.tableHeader"]
        XCTAssertTrue(header.appears(timeout: 5))
        XCTAssertEqual(header.label, "Nr, Naam, Aanwezig, Basis")
        XCTAssertLessThan(header.frame.maxY, present("4").frame.minY + 1, "the labels sit over the first row")
    }

    /// Every row is a tap target of at least 44 pt: a tap just above or below a present row's own frame still ticks
    /// it, the "B" key is 44 × 44 pt, and a tap just outside a plan row's frame still picks that row. The rows' own
    /// frames stay one line high (WideLayoutUITests reads that as "the name is on one line").
    @MainActor
    func testEveryRowIsATapTargetOfAtLeastFortyFourPoints() throws {
        try plantRoster(9)
        openSetup()

        // Present: 3 pt above the row, then 3 pt below it.
        app.openAttendance()
        let row = present("12")
        app.revealInAttendance(row)
        XCTAssertTrue(row.isSelected)
        XCTAssertLessThan(row.frame.height, 44, "the row's own frame is one line")
        tap(row, dy: row.frame.minY - 3)
        XCTAssertTrue(waitFor(row, selected: false), "a tap 3 pt above the row ticks it off")
        tap(row, dy: row.frame.maxY + 3)
        XCTAssertTrue(waitFor(row, selected: true), "a tap 3 pt below the row ticks it on again")

        // Basis: the whole key is at least 44 × 44 pt.
        for number in numbers.prefix(9) {
            let key = basis(number)
            app.revealInAttendance(key)
            // 43.5: the frames come back with rounding errors (43.99999…), as in WideLayoutUITests.
            XCTAssertGreaterThanOrEqual(key.frame.width, 43.5, "#\(number) Basis is \(key.frame.width) pt wide")
            XCTAssertGreaterThanOrEqual(key.frame.height, 43.5, "#\(number) Basis is \(key.frame.height) pt tall")
        }

        XCTAssertGreaterThanOrEqual(app.buttons["setup.everyone"].frame.height, 43.5)
        app.closeAttendance()

        // The board's spots, open and taken.
        for index in 1...5 { assertFullSizeTarget(app.buttons["setup.vacancy.\(index)"]) }

        // Plan rows: a tap 3 pt above one bench row picks it, a tap 3 pt below another swaps them.
        pickBasisvijf(["4", "7", "8", "10", "11"])
        for number in ["4", "7", "8", "10", "11"] { assertFullSizeTarget(app.buttons["setup.starter.\(number)"]) }
        tapReveal(app.buttons["Blokken van 5 minuten"])
        reveal(app.descendants(matching: .any)["setup.grid"])
        let bench = Array(gridRows().dropFirst(5))
        let a = bench[1], b = bench[2]
        let aLabel = a.label, bLabel = b.label
        reveal(b)
        XCTAssertLessThan(a.frame.height, 44, "the plan row's own frame is one line")
        tap(a, dy: a.frame.minY - 3)
        let picked = "\(aLabel) gekozen. Tik de speler aan om mee te ruilen."
        XCTAssertEqual(message(becoming: picked), picked)
        b.waitUntilStill()   // The message moves the rows a little.
        reveal(b)
        tap(b, dy: b.frame.maxY + 3)
        let swapped = "\(name(aLabel)) en \(name(bLabel)) geruild."
        XCTAssertEqual(message(becoming: swapped), swapped)
    }

    @MainActor private func assertFullSizeTarget(_ element: XCUIElement) {
        XCTAssertTrue(element.appears(timeout: 5), "\(element) is there")
        XCTAssertGreaterThanOrEqual(element.frame.width, 43.5, "\(element.identifier) is \(element.frame.width) pt wide")
        XCTAssertGreaterThanOrEqual(element.frame.height, 43.5, "\(element.identifier) is \(element.frame.height) pt tall")
    }

    /// Taps the screen at the element's horizontal middle and the given height.
    @MainActor private func tap(_ element: XCUIElement, dy: CGFloat) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: element.frame.midX, dy: dy)).tap()
    }

    @MainActor private func waitFor(_ element: XCUIElement, selected: Bool) -> Bool {
        let predicate = NSPredicate(format: "isSelected == %@", NSNumber(value: selected))
        return element.waitUntil(predicate)
    }

    // MARK: - Large text (#200)

    /// At Accessibility L (the size phase 6 aims at, #180) every attendance row shows its whole short name, every plan
    /// row its name and its minutes on one line, and the Start bar stays a bar. The rows are one accessibility element
    /// each, so the test reads what they show from their screenshots with the system's text recognition.
    @MainActor
    func testAtAccessibilityLargeEveryRowShowsItsNameAndTheMinutesOnOneLine() throws {
        try plantRoster(15)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        openSetup()
        try checkAttendanceRows(nameLength: nil)
        checkStartBarHeight()

        pickBasisvijf(["4", "7", "8", "10", "11"])
        scrollToPlan()
        let labels = gridRows().map(\.label)
        XCTAssertEqual(labels.count, 15)
        for label in labels {
            let gridRow = row(label)
            reveal(gridRow)
            let shown = try recognizedLines(gridRow)
            let expected = try XCTUnwrap(minutes(gridRow), label)
            XCTAssertTrue(shown.contains { $0.filter { !$0.isWhitespace }.contains(expected) },
                          "\(label): the minutes \(expected) on one line, recognized \(shown)")
            XCTAssertTrue(shown.contains { folded($0).contains(folded(name(label))) },
                          "\(label): the name is shown, recognized \(shown)")
        }
    }

    /// At the largest text size each attendance row still shows the start of its name, and the Basis buttons can be
    /// tapped clear of the Start bar, so the plan appears.
    @MainActor
    func testAtTheLargestTextSizeTheRowsShowTheirNamesAndBasisCanBeTapped() throws {
        try plantRoster(15)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        openSetup()
        try checkAttendanceRows(nameLength: 2)
        checkStartBarHeight()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        scrollToPlan()
        XCTAssertEqual(gridRows().count, 15, "the plan is shown")
    }

    // MARK: - Names, contrast and the keyboard (round 1 of #322)

    private static let sizes = ["L", "XXXL", "AccessibilityM", "AccessibilityXXXL"]

    /// Every name within the app's limit of 20 letters can be read whole, under its jersey on the board and in Aanwezig, at
    /// the default text size, XXXL, AX1 and AX5: Marie-Louise and Marie-Claire once both showed "Marie…". Read from each
    /// element's picture, as its label is always whole.
    @MainActor
    func testEveryNameWithinTheLimitIsReadable() throws {
        let long = [("4", "Charlotte"), ("7", "Elisabeth"), ("8", "Marie-Louise"), ("10", "Marie-Claire"),
                    ("11", "Anne-Sophie Vermeule"), ("12", "Josephine"), ("13", "Maximiliaan-Theodoor"), ("14", "Alexandra")]
        let players = long.enumerated().map { ["id": $0 + 1, "name": $1.1, "number": $1.0] as [String: Any] }
        let roster: [String: Any] = ["version": 1, "nextId": long.count + 1, "players": players]
        let arguments = app.launchArguments
        for size in Self.sizes {
            try JSONSerialization.data(withJSONObject: roster).write(to: storageDir.appendingPathComponent("roster.json"))
            app.launchArguments = arguments + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
            openSetup()
            app.openAttendance()
            save("names-\(size)-attendance")
            for (number, name) in long {
                app.revealInAttendance(present(number))
                let (shown, read) = try present(number).showsWhole(name)
                XCTAssertTrue(shown, "\(size): Aanwezig shows \(name) whole, read \(read)")
            }
            for (number, _) in long.prefix(5) { app.toggleInAttendance(basis(number)) }
            app.closeAttendance()
            reveal(app.buttons["setup.starter.4"])
            save("names-\(size)-board")
            for (number, name) in long.prefix(5) {
                let jersey = app.buttons["setup.starter.\(number)"]
                reveal(jersey)
                let (shown, read) = try jersey.showsWhole(name)
                XCTAssertTrue(shown, "\(size): the board shows \(name) whole, read \(read)")
            }
            // Two that were not on the board yet.
            app.tapBasis(["4", "7", "12", "13"])
            reveal(app.buttons["setup.starter.13"])
            for (number, name) in [long[5], long[6]] {
                let (shown, read) = try app.buttons["setup.starter.\(number)"].showsWhole(name)
                XCTAssertTrue(shown, "\(size): the board shows \(name) whole, read \(read)")
            }
            app.terminate()
        }
    }

    /// At the largest text size Aanwezig opens with the first player in view.
    @MainActor
    func testAanwezigOpensOnAPlayerAtTheLargestTextSize() throws {
        try plantRoster(12)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        openSetup()
        app.openAttendance()
        let first = present("4")
        XCTAssertTrue(first.appears(timeout: 5))
        XCTAssertLessThanOrEqual(first.frame.maxY, app.attendanceArea.maxY + 1, "the first player is in view")
    }

    /// With a long opponent typed, Klaar over the keyboard lies clear of the field. On the Duo's outer screen it floats over
    /// the page and once hid the end of the text. That showed only with the keys on screen: a simulator that types from the
    /// Mac's keyboard keeps them below the screen, and Klaar lower, so the Duo needs its software keyboard for this.
    @MainActor
    func testKlaarLiesClearOfTheOpponentWhileTyping() throws {
        try plantRoster(9)
        let arguments = app.launchArguments
        for size in Self.sizes {
            app.launchArguments = arguments + ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory\(size)"]
            openSetup()
            // With the plan above it, so the field is at the end of a long list.
            pickBasisvijf(["4", "7", "8", "10", "11"])
            let field = app.textFields["setup.opponent"], done = app.buttons["setup.keyboardDone"]
            tapReveal(field)
            field.typeText("Koninklijke Basketbalclub Oostende Dames")
            XCTAssertTrue(done.appearsAndStill(timeout: 5))
            field.waitUntilStill()
            save("opponent-\(size)")
            XCTAssertFalse(field.frame.intersects(done.frame), "\(size): the field \(field.frame) is clear of Klaar \(done.frame)")
            XCTAssertTrue(field.isHittable, "\(size): the field is in view")
            done.tap()
            XCTAssertTrue(app.buttons["setup.start"].appears(timeout: 5), "the Start bar is back")
            app.terminate()
        }
    }

    /// The words on Terug naar de match reach WCAG's 4.5:1 on their button, in light and dark mode. White on the system's
    /// blue was 3.5:1 and 3.2:1.
    @MainActor
    func testTerugNaarDeMatchHasEnoughContrast() throws {
        try plantRoster(6)
        openSetup()
        pickBasisvijf(["4", "7", "8", "10", "11"])
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5))
        let button = app.buttons["setup.backToMatch"]
        for (mode, name) in [(XCUIDevice.Appearance.light, "light"), (.dark, "dark")] {
            // Launched again in each mode: on the Duo simulator a running app kept the mode it had.
            app.terminate()
            XCUIDevice.shared.appearance = mode
            app.launch()
            openSetupFromTheRunningMatch()
            reveal(button)
            save("running-\(name)")
            let (ratio, fill) = try textContrast(button.screenshot())
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name): the contrast is \(ratio)")
            XCTAssertEqual(fill < 0.5, mode == .dark, "the button is the \(name) one: its luminance is \(fill)")
        }
    }

    /// The WCAG contrast of the text in a picture of a button: between the colour most of the middle band has (the
    /// button, its luminance is `fill`) and the colour furthest from it there (the middle of a letter's stroke).
    @MainActor private func textContrast(_ shot: XCUIScreenshot) throws -> (ratio: Double, fill: Double) {
        let image = try XCTUnwrap(shot.image.cgImage)
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        func luminance(_ i: Int) -> Double {
            let linear = (0..<3).map { c -> Double in
                let v = Double(pixels[i + c]) / 255
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        var counts: [Int: Int] = [:], values: [Double] = []
        // Inside the button's rounded ends and edges.
        for y in stride(from: height / 4, to: height * 3 / 4, by: 1) {
            for x in stride(from: width / 8, to: width * 7 / 8, by: 1) {
                let value = luminance((y * width + x) * 4)
                values.append(value)
                counts[Int(value * 1000), default: 0] += 1
            }
        }
        let fill = Double(try XCTUnwrap(counts.max { $0.value < $1.value }).key) / 1000
        return (values.map { (max($0, fill) + 0.05) / (min($0, fill) + 0.05) }.max() ?? 1, fill)
    }

    /// Scrolls down until the plan's rows are there: at these sizes the grid is taller than the screen, which `reveal`
    /// cannot judge.
    @MainActor private func scrollToPlan() {
        let planRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.row.'")).firstMatch
        for _ in 0..<40 where !planRow.exists { app.swipeUp() }
    }

    /// Every attendance row, scrolled into view in the sheet, shows its name: the whole name, or its first
    /// `nameLength` letters.
    @MainActor private func checkAttendanceRows(nameLength: Int?) throws {
        app.openAttendance()
        for (index, number) in numbers.enumerated().sorted(by: { Int($0.element)! < Int($1.element)! }) {
            let row = present(number)
            app.revealInAttendance(row)
            let name = names[index]
            let start = nameLength.map { String(name.prefix($0)) } ?? name
            let shown = try recognizedLines(row, inTheClear: true)
            XCTAssertTrue(shown.contains { folded($0).contains(folded(start)) }, "#\(number) shows \(start), recognized \(shown)")
        }
        app.closeAttendance()
        XCTAssertEqual(countsText(), "Aanwezig: 15 · Basisvijf: 0 van 5", "reading the rows tapped none of them")
    }

    /// The Start bar keeps to a bar's height, so it never covers a large part of the rows (#200).
    /// ⚠ The limit, an eighth of the screen, is the agent's choice.
    @MainActor private func checkStartBarHeight() {
        let bar = app.descendants(matching: .any)["setup.actions"]
        XCTAssertTrue(bar.appears(timeout: 5))
        let screen = app.windows.firstMatch.frame.height
        XCTAssertLessThan(bar.frame.height, screen / 8, "the Start bar is \(bar.frame.height) pt of \(screen) pt")
    }

    /// The lines of text the system recognizes in a screenshot of the element. Vision's synchronous request, so the
    /// test stays synchronous: an async test that fails with `continueAfterFailure` off hangs in its tear-down.
    /// An element of the setup itself is first brought clear of its bars.
    @MainActor private func recognizedLines(_ element: XCUIElement, inTheClear: Bool = false) throws -> [String] {
        if !inTheClear { _ = nudgeIntoTheClear(element) }
        let shot = element.screenshot()
        let image = try XCTUnwrap(shot.image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        if lines.isEmpty {
            let attachment = XCTAttachment(screenshot: shot)
            attachment.name = "\(element.identifier) at \(element.frame), no text recognized"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        return lines
    }

    /// Drags the list by just the distance that puts an element that exists into the clear, between the navigation
    /// bar and the Start bar, 24 pt from each (there the scroll edges no longer blur it, and a tap lands on it), then
    /// says whether it can be tapped there. The drag is slow and holds before it lets go, so the list does not glide on
    /// (#223): a swipe flings the list a distance that varies with how the events arrive, and on a loaded machine one
    /// swipe carried a row at the largest text size from under the Start bar to under the navigation bar.
    @MainActor private func nudgeIntoTheClear(_ element: XCUIElement) -> Bool {
        let window = app.windows.firstMatch
        let bar = app.descendants(matching: .any)["setup.actions"]
        for _ in 0..<4 {
            guard element.exists else { return false }
            let top = app.navigationBars["Match"].frame.maxY + 24
            let bottom = (bar.exists ? bar.frame.minY : window.frame.maxY) - 24
            let frame = element.frame
            let shift: CGFloat
            if frame.minY < top {
                shift = top - frame.minY + 16
            } else if frame.maxY > bottom, frame.height < bottom - top {
                shift = bottom - frame.maxY - 16
            } else {
                return isReachable(element)
            }
            // At most a third of the window per drag, so the drag stays inside the list; the loop takes the rest.
            let limit = window.frame.height / 3
            let step = min(max(shift, -limit), limit)
            // In the list's margin, beside the rows: a drag that starts on a row can count as a tap on it.
            let x = max(8, frame.minX - 8)
            let start = window.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: x, dy: window.frame.midY - step / 2))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: step)), withVelocity: .slow,
                        thenHoldForDuration: 0.3)
        }
        return isReachable(element)
    }

    private func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // MARK: - Helpers

    @MainActor private func plantRoster(_ count: Int) throws {
        let players = (0..<count).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    @MainActor private func openSetup() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        openSetupTab()
    }

    /// The Match tab: in the tab bar on the iPhone 17 Pro, in the system's side rail on the iPhone Duo's outer screen.
    @MainActor private func openSetupTab() {
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    /// Back to setup from the live screen the app opens on while a match is running (`VervangingApp`). The live screen
    /// keeps the tabs (#303), with Match selected; tapping Match again leaves the live screen in place, since a tab only
    /// shows its screen as it was, so setup is reached with the back button: in the navigation bar on the iPhone 17 Pro,
    /// and on the iPhone Duo's outer screen in a side column outside the navigation bar, as the button `BackButton`
    /// without a label (#265, seen in the simulator; as `goBackToSetup` in LiveUITests, #263). Setup keeps Match
    /// selected.
    @MainActor private func openSetupFromTheRunningMatch() {
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 10), "the app opens on the running match")
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"), "the tabs are on the live screen")
        let match = app.tabButton("Match")
        XCTAssertTrue(match.isSelected, "Match is selected on the live screen")
        match.tap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(app.buttons["live.wissel"].exists, "tapping Match again leaves the live screen in place")
        XCTAssertFalse(app.navigationBars["Match"].exists, "tapping Match again does not go back to setup")
        let inBar = app.navigationBars.buttons["Match"].firstMatch
        let inColumn = app.buttons["BackButton"].firstMatch
        let deadline = Date().addingTimeInterval(10)
        while !inBar.exists, !inColumn.exists, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.25)) }
        XCTAssertTrue(inBar.exists || inColumn.exists, "the back button to setup")
        (inBar.exists ? inBar : inColumn).tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        XCTAssertTrue(app.tabButton("Match").isSelected, "Match stays selected on setup")
        XCTAssertTrue(app.tabButton("Spelers").isHittable, "Spelers is there on setup")
    }

    /// The counts line over the players in Aanwezig, which is opened for it and closed again.
    @MainActor private func countsText() -> String? {
        app.openAttendance()
        let text = app.staticTexts["setup.counts"]
        let label = text.appears(timeout: 5) ? text.label : nil
        app.closeAttendance()
        return label
    }

    /// Ticks these players on or off in Aanwezig.
    @MainActor private func togglePresent(_ numbers: String...) {
        app.openAttendance()
        for number in numbers { app.toggleInAttendance(present(number)) }
        app.closeAttendance()
    }

    /// The jerseys on the board, left to right (one under the other at the accessibility sizes).
    @MainActor private func starters() -> [String] {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.starter.'")).allElementsBoundByIndex.map(\.label)
    }

    /// How many open spots the board shows.
    @MainActor private func vacancies() -> Int {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.vacancy.'")).count
    }

    @MainActor private func status() -> String { app.staticTexts["setup.five.status"].label }

    @MainActor private func present(_ number: String) -> XCUIElement { app.buttons["setup.present.\(number)"] }
    @MainActor private func basis(_ number: String) -> XCUIElement { app.buttons["setup.basis.\(number)"] }
    @MainActor private func row(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.row.' AND label == %@", label)).firstMatch
    }

    @MainActor private func gridRows() -> [XCUIElement] {
        let query = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'setup.row.'"))
        XCTAssertTrue(query.firstMatch.appears(timeout: 5))
        return query.allElementsBoundByIndex
    }

    @MainActor private func note() -> String? {
        let text = app.staticTexts["setup.note"]
        reveal(text)
        return text.exists ? text.label : nil
    }

    /// The message under the plan once it reads `expected`, or what it reads after 5 s (nil when there is none). A tap
    /// changes the text a moment later, so reading it once can still give the previous message, or none yet (#237).
    @MainActor private func message(becoming expected: String) -> String? {
        let text = app.staticTexts["setup.message"]
        _ = text.waitUntil(NSPredicate(format: "label == %@", expected))
        return text.exists ? text.label : nil
    }

    @MainActor private func pickBasisvijf(_ numbers: [String]) {
        app.tapBasis(numbers)
    }

    /// A row's value is "5 blokken: 1, 2, 5, 6, 9 · 16:40".
    @MainActor private func blocks(_ row: XCUIElement) -> [Int] {
        guard let value = row.value as? String, let colon = value.firstIndex(of: ":"),
              let dot = value.range(of: " · ") else { return [] }
        return value[value.index(after: colon)..<dot.lowerBound].split(separator: ",")
            .compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    @MainActor private func minutes(_ row: XCUIElement) -> String? { (row.value as? String).flatMap(minutes(of:)) }
    @MainActor private func minutes(of value: String) -> String? {
        value.range(of: " · ").map { String(value[$0.upperBound...]) }
    }

    /// "#7 Fien" → "Fien".
    @MainActor private func name(_ label: String) -> String {
        label.split(separator: " ", maxSplits: 1).last.map(String.init) ?? label
    }

    /// Whether the element can be tapped where it is: hittable and, unless it is one of the Start bar's own buttons,
    /// above that bar (#150) and below the navigation bar. `isHittable` alone counts a row under either bar as
    /// reachable: a tap under the Start bar lands on Start, one in the strip below it reaches no row (#237), and one
    /// under the status bar scrolls the list to the top (the table's taller rows, #176, scroll a row there).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        // Only controls get tapped; a tall element such as the plan grid only needs to be on screen.
        guard [.button, .switch, .textField].contains(element.elementType) else { return true }
        if ["setup.start", "setup.anotherPlan"].contains(element.identifier) { return true }
        let navigationBar = app.navigationBars["Match"]
        if navigationBar.exists, element.frame.minY < navigationBar.frame.maxY { return false }
        let bar = app.descendants(matching: .any)["setup.actions"]
        return !bar.exists || element.frame.maxY <= bar.frame.minY
    }

    /// Scrolls the list until the element is on screen: down first, then back up. Swipes only until the element exists;
    /// from there a measured drag puts it in the clear, as a swipe can carry it past the space between the bars (#223).
    @MainActor private func reveal(_ element: XCUIElement) {
        for i in 0..<12 {
            if i == 0 ? element.appears(timeout: 2) : element.exists,
               isReachable(element) || nudgeIntoTheClear(element) { return }
            app.swipeUp(velocity: .slow)
        }
        for _ in 0..<16 {
            if isReachable(element) || nudgeIntoTheClear(element) { return }
            app.swipeDown(velocity: .slow)
        }
        XCTAssertTrue(isReachable(element), "could not scroll to \(element)")
    }

    @MainActor private func tapReveal(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    @MainActor private func waitFor(_ element: XCUIElement, value: String) -> Bool {
        element.waitUntil(NSPredicate(format: "value == %@", value))
    }

    /// Keeps a screenshot with the test result, and writes it to `TEST_RUNNER_VERVANGING_SHOTS` when that is set, as
    /// WideLayoutUITests does.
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

    @MainActor private func storedSetup() throws -> [String: Any] {
        let data = try Data(contentsOf: setupFile)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
