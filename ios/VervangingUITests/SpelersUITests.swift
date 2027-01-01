import XCTest

/// The Spelers screen (#100): add (in a sheet the toolbar + opens, #241), edit (in a sheet, #149) and remove players, the
/// web app's refusals and the 15-player limit, and the roster file that is written after every change and read again on
/// launch.
///
/// Every test gives the app its own empty storage folder through `VERVANGING_STORAGE_DIR` (read by debug builds only),
/// so the tests start from a known roster and can read and plant the JSON file the app uses.
final class SpelersUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!

    private var rosterFile: URL { storageDir.appendingPathComponent("roster.json") }

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("spelers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
    }

    @MainActor override func tearDown() async throws {
        app?.terminate()
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - Add, and the roster kept after a force-quit

    @MainActor
    func testAddedPlayerIsShownAndStillThereAfterForceQuit() throws {
        launch()
        expectShown(app.staticTexts["spelers.empty"])
        expectCount(0)

        add("Lotte", "7")
        expectValue(field("spelers.name"), "Voornaam", "the form is cleared after adding")
        closeAddSheet()

        expectRow("7", containing: "Lotte")
        expectGone(app.staticTexts["spelers.empty"])
        expectCount(1)

        // Written at once, with a version field.
        let stored = try storedRoster()
        XCTAssertEqual(stored["version"] as? Int, 1)
        let players = try XCTUnwrap(stored["players"] as? [[String: Any]])
        XCTAssertEqual(players.count, 1)
        XCTAssertEqual(players.first?["name"] as? String, "Lotte")
        XCTAssertEqual(players.first?["number"] as? String, "7")

        // Force-quit and open again.
        app.terminate()
        launch()
        expectRow("7", containing: "Lotte")
        expectCount(1)
    }

    @MainActor
    func testThreePlayersInARowWithoutClosingTheSheetThenKlaarClosesIt() throws {
        launch()
        expectGone(addSheet, "Spelers starts with the list, no add form")
        expectGone(field("spelers.name"), "no add form on the list")
        tap(addButton)
        expectShown(addSheet, "the + opens the add sheet")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "the name field is ready")

        for (name, number) in [("Lotte", "7"), ("Fien", "12"), ("Mila", "4")] {
            replace(field("spelers.name"), with: name)
            replace(field("spelers.number"), with: number)
            tap(submitButton)
            expectValue(field("spelers.name"), "Voornaam", "the name is cleared after adding \(name)")
            expectValue(field("spelers.number"), "Rugnummer", "the number is cleared after adding \(name)")
            XCTAssertTrue(
                waitUntil { self.hasFocus(self.field("spelers.name")) }, "the focus is back on Voornaam after \(name)"
            )
            expectShown(addSheet, "the sheet stays open after adding \(name)")
        }

        tap(app.buttons["spelers.addSheet.done"])
        expectGone(addSheet, "Klaar closes the add sheet")
        expectGone(keyboard, "and the keyboard with it")
        for (name, number) in [("Lotte", "7"), ("Fien", "12"), ("Mila", "4")] { expectRow(number, containing: name) }
        expectCount(3)
        let players = try XCTUnwrap(try storedRoster()["players"] as? [[String: Any]])
        XCTAssertEqual(players.count, 3, "each Toevoegen was saved at once")
    }

    @MainActor
    func testAnEmptyRosterShowsTheEmptyStateWhoseButtonOpensTheSheet() throws {
        launch()
        let empty = app.staticTexts["spelers.empty"], open = app.buttons["spelers.emptyAdd"]
        expectShown(empty)
        XCTAssertEqual(empty.label, "Nog geen spelers. Voeg je spelers toe met voornaam en rugnummer.")
        expectShown(open)
        XCTAssertEqual(open.label, "Toevoegen")
        XCTAssertGreaterThanOrEqual(open.frame.height, 44, "a 44 pt tap target")
        // The sheet never opens by itself.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertFalse(addSheet.exists, "the add sheet does not open by itself on an empty roster")
        save("spelers-empty")

        tap(open)
        expectShown(addSheet, "the empty state's button opens the add sheet")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "the name field is ready")
        save("spelers-add-sheet")
        replace(field("spelers.name"), with: "Lotte")
        replace(field("spelers.number"), with: "7")
        tap(submitButton)
        expectValue(field("spelers.name"), "Voornaam")
        closeAddSheet()

        expectRow("7", containing: "Lotte")
        expectGone(empty, "the empty state leaves with the first player")
        expectGone(open)
        expectShown(seasonCard, "the season summary stands over the table")
        save("spelers-list")
    }

    // MARK: - The season summary and the way to Match (#304)

    /// A clean install: 0 of 15 players, no matches, the empty state, and Naar Match that cannot be tapped yet, with the
    /// Match tab and Toevoegen still there.
    @MainActor
    func testAnEmptyRosterCountsNobodyAndNaarMatchWaitsForFivePlayers() throws {
        launch()
        expectCount(0)
        XCTAssertEqual(seasonCard.value as? String, "Nog geen matchen dit seizoen")
        expectShown(app.buttons["spelers.emptyAdd"])
        app.expectMatchShortcut("Naar Match", enabled: false)
        XCTAssertFalse(app.staticTexts["spelers.runningNote"].exists, "no match is running")
        XCTAssertFalse(app.buttons["spelers.emptyAdd"].frame.intersects(app.matchShortcut.frame))

        // The tab does not depend on the action: it opens setup, which asks for more players.
        app.openTab("Match")
        expectShown(app.staticTexts["setup.tooFew"])
        app.openTab("Spelers")
        app.expectMatchShortcut("Naar Match", enabled: false)
    }

    /// Four players are not enough; the fifth turns Naar Match on. It opens the setup and starts nothing; the Match tab
    /// opens the same setup, and removing a player turns it off again.
    @MainActor
    func testNaarMatchOpensTheSetupFromTheFifthPlayerOn() throws {
        try plant(players: (1...4).map { (id: $0, name: "Speler\($0)", number: String($0 + 10)) })
        launch()
        app.expectMatchShortcut("Naar Match", enabled: false)
        XCTAssertTrue(addButton.isHittable, "the + stays available")
        XCTAssertTrue(app.tabButton("Match").isEnabled)
        XCTAssertGreaterThanOrEqual(app.matchShortcut.frame.height, 44, "a 44 pt tap target")

        addPlayer("Lotte", "7")
        expectCount(5)
        app.tapMatchShortcut("Naar Match")
        expectShown(app.navigationBars["Match"], "the setup opens")
        expectShown(app.buttons["setup.start"])
        XCTAssertFalse(app.buttons["live.wissel"].exists, "no match is started")
        XCTAssertFalse(FileManager.default.fileExists(atPath: storageDir.appendingPathComponent("match.json").path),
                       "nothing is played yet")

        app.openTab("Spelers")
        app.openTab("Match")
        expectShown(app.buttons["setup.start"], "the Match tab opens the same setup")
        app.openTab("Spelers")
        tapInRow(app.buttons["spelers.remove.7"])
        tap(app.alerts["#7 Lotte verwijderen?"].buttons["Verwijder"])
        app.expectMatchShortcut("Naar Match", enabled: false)
    }

    /// The summary counts the matches and opens Dit seizoen, which has Wis geschiedenis; closing it changes nothing.
    @MainActor
    func testTheSeasonSummaryOpensDitSeizoen() throws {
        try plant(players: [(id: 1, name: "Lotte", number: "7"), (id: 2, name: "Fien", number: "12")])
        let match = { (day: Int) in ["id": "2026-11-0\(day)T10:00:00.000Z", "seconds": ["1": 1000]] as [String: Any] }
        try JSONSerialization.data(withJSONObject: ["version": 1, "useHistory": false, "clearedAt": NSNull(),
                                                    "matches": [match(1), match(2)]] as [String: Any])
            .write(to: storageDir.appendingPathComponent("history.json"))
        launch()
        expectCount(2)
        XCTAssertEqual(seasonCard.value as? String, "2 matchen dit seizoen")
        XCTAssertFalse(app.buttons["spelers.clearHistory"].exists, "Wis geschiedenis is not on the list itself")

        tap(seasonCard)
        expectShown(app.navigationBars["Dit seizoen"])
        let note = app.staticTexts["spelers.seasonNote"]
        expectShown(note)
        XCTAssertEqual(note.label, "Speeltijd dit seizoen, over 2 bewaarde matchen.")
        expectShown(app.buttons["spelers.clearHistory"])
        save("spelers-season")
        tap(app.buttons["spelers.seasonSheet.done"])
        expectGone(app.navigationBars["Dit seizoen"])
        XCTAssertEqual(app.staticTexts["spelers.total.7"].label, "speeltijd 33:20 min", "nothing was cleared")
    }

    @MainActor
    func testPlayersAreListedByNumber() throws {
        // 7 and 07 can no longer both be added (#214), but a roster stored before that may hold both: plant one, stored
        // out of order (12, 07, 7) so the list has to sort it.
        try JSONSerialization.data(withJSONObject: [
            "version": 1, "nextId": 4, "players": [
                ["id": 1, "name": "Fien", "number": "12"],
                ["id": 2, "name": "Mila", "number": "07"],
                ["id": 3, "name": "Lotte", "number": "7"],
            ],
        ]).write(to: rosterFile)
        launch()
        for number in ["7", "07", "12"] { expectShown(row(number)) }
        // The list settles in order; wait for that before reading the positions.
        _ = waitUntil {
            let positions = ["7", "07", "12"].map { self.row($0).frame.minY }
            return positions == positions.sorted()
        }
        let order = ["7", "07", "12"].map { row($0).frame.minY }
        XCTAssertEqual(order, order.sorted(), "rows sorted by number, 7 before 07 (as the web app)")
    }

    // MARK: - Edit, in a sheet over the list (#149)

    @MainActor
    func testEditChangesNameAndNumberAndIsSaved() throws {
        launch()
        addPlayer("Lotte", "7")
        tapInRow(app.buttons["spelers.edit.7"])

        expectShown(sheet)
        expectShown(saveButton)
        expectShown(cancelButton)
        expectValue(field("spelers.sheet.name"), "Lotte")
        expectValue(field("spelers.sheet.number"), "7")
        expectGone(field("spelers.name"), "the add sheet is not used for editing")

        replace(field("spelers.sheet.name"), with: "Fien")
        replace(field("spelers.sheet.number"), with: "8")
        tap(saveButton)

        expectGone(sheet, "Bewaren closes the sheet")
        expectRow("8", containing: "Fien")
        expectGone(row("7"))
        expectShown(app.buttons["Toevoegen"])
        expectCount(1)

        app.terminate()
        launch()
        expectRow("8", containing: "Fien")
    }

    @MainActor
    func testEditKeepsOwnNumberAndCancelOrSwipeDownLeavesPlayerAsIs() throws {
        launch()
        addPlayer("Lotte", "7")

        // Saving with the player's own number is fine (the number is not "taken" by herself).
        tapInRow(app.buttons["spelers.edit.7"])
        replace(field("spelers.sheet.name"), with: "Lotje")
        tap(saveButton)
        expectGone(sheet)
        expectRow("7", containing: "Lotje")
        expectGone(app.staticTexts["spelers.message"])

        // Annuleren drops the change.
        tapInRow(app.buttons["spelers.edit.7"])
        replace(field("spelers.sheet.name"), with: "Iemand")
        tap(cancelButton)
        expectGone(sheet, "Annuleren closes the sheet")
        expectRow("7", containing: "Lotje")

        // Swiping the sheet down drops the change too.
        tapInRow(app.buttons["spelers.edit.7"])
        replace(field("spelers.sheet.name"), with: "Iemand")
        hideSheetKeyboard()
        swipeSheetDown()
        expectGone(sheet, "swiping down closes the sheet")
        expectRow("7", containing: "Lotje")

        // The next Wijzig starts from the stored values, not from the dropped ones.
        tapInRow(app.buttons["spelers.edit.7"])
        expectValue(field("spelers.sheet.name"), "Lotje")
        tap(cancelButton)

        let players = try XCTUnwrap(try storedRoster()["players"] as? [[String: Any]])
        XCTAssertEqual(players.first?["name"] as? String, "Lotje", "nothing cancelled was saved")
    }

    @MainActor
    func testTakenNumberIsRefusedInsideTheSheet() throws {
        launch()
        addPlayer("Lotte", "7")
        addPlayer("Fien", "12")

        tapInRow(app.buttons["spelers.edit.12"])
        replace(field("spelers.sheet.number"), with: "7")
        tap(saveButton)
        expectMessage("Rugnummer 7 is al van Lotte.", in: "spelers.sheet.message")
        expectShown(sheet, "a refused value keeps the sheet open")
        expectValue(field("spelers.sheet.number"), "7", "a refused value stays in the sheet")
        XCTAssertFalse(app.staticTexts["spelers.message"].exists, "the message is in the sheet, not under the add form")

        // An empty name, with the same message as when adding.
        replace(field("spelers.sheet.name"), with: "")
        replace(field("spelers.sheet.number"), with: "13")
        tap(saveButton)
        expectMessage("Vul een voornaam in.", in: "spelers.sheet.message")

        tap(cancelButton)
        expectGone(sheet)
        expectRow("12", containing: "Fien")
        expectGone(row("13"))

        // The message is gone the next time the sheet opens.
        tapInRow(app.buttons["spelers.edit.12"])
        expectShown(saveButton)
        expectGone(app.staticTexts["spelers.sheet.message"])
        tap(cancelButton)
    }

    @MainActor
    func testEditingARowFarDownKeepsTheListWhereItWas() throws {
        // A full list of 15, taller than the screen: the last row is only reached by scrolling.
        try plant(players: (1...15).map { (id: $0, name: "Speler\($0)", number: String($0 + 10)) })
        launch()
        let last = row("25")
        expectShown(row("11"))
        // The list loads rows as they come into view, so the last one only exists after scrolling.
        let list = app.collectionViews.firstMatch
        for _ in 0..<8 where !isReachable(app.buttons["spelers.edit.25"]) { list.swipeUp() }
        XCTAssertTrue(isReachable(app.buttons["spelers.edit.25"]), "scrolled down to the last row")
        XCTAssertFalse(inView(app.buttons["spelers.edit.11"]), "the top of the list is scrolled away")
        // Let the scroll settle: the row's place no longer changes between two reads.
        var settled = CGFloat.nan
        _ = waitUntil {
            let now = last.frame.minY
            defer { settled = now }
            return now == settled
        }
        let before = last.frame.minY

        // Refused, then cancelled: the list has not moved.
        tap(app.buttons["spelers.edit.25"])
        replace(field("spelers.sheet.number"), with: "11")
        tap(saveButton)
        expectMessage("Rugnummer 11 is al van Speler1.", in: "spelers.sheet.message")
        tap(cancelButton)
        expectGone(sheet)
        XCTAssertEqual(row("25").frame.minY, before, accuracy: 1, "the list is where it was after Annuleren")

        // Saved: the row keeps its place (still the highest number) and shows the new values.
        tap(app.buttons["spelers.edit.25"])
        replace(field("spelers.sheet.name"), with: "Lotte")
        replace(field("spelers.sheet.number"), with: "99")
        tap(saveButton)
        expectGone(sheet)
        expectRow("99", containing: "Lotte")
        XCTAssertEqual(row("99").frame.minY, before, accuracy: 1, "the list is where it was after Bewaren")
        XCTAssertTrue(app.buttons["spelers.edit.99"].isHittable, "the edited row is in view without scrolling")
        XCTAssertFalse(inView(app.buttons["spelers.edit.11"]), "the list did not jump back to the top")
    }

    @MainActor
    func testKlaarHidesTheKeyboardInTheSheet() throws {
        launch()
        addPlayer("Lotte", "7")
        tapInRow(app.buttons["spelers.edit.7"])
        let done = app.buttons["spelers.sheet.keyboardDone"]

        tap(field("spelers.sheet.name"))
        expectShown(keyboard)
        tap(done)
        expectGone(keyboard, "Klaar hides the keyboard from the sheet's name field")

        tap(field("spelers.sheet.number"))
        expectShown(keyboard)
        tap(done)
        expectGone(keyboard, "Klaar hides the number pad in the sheet")
        expectShown(sheet, "Klaar leaves the sheet open")
    }

    // MARK: - Remove

    @MainActor
    func testRemoveAsksFirstAndIsSaved() throws {
        launch()
        addPlayer("Lotte", "7")
        addPlayer("Fien", "12")

        // "Annuleren" keeps her.
        tapInRow(app.buttons["spelers.remove.7"])
        let alert = app.alerts["#7 Lotte verwijderen?"]
        expectShown(alert)
        tap(alert.buttons["Annuleren"])
        expectGone(alert)
        expectShown(row("7"))
        expectCount(2)

        // "Verwijder" removes her.
        tapInRow(app.buttons["spelers.remove.7"])
        expectShown(alert)
        tap(alert.buttons["Verwijder"])
        expectGone(row("7"))
        expectShown(row("12"))
        expectCount(1)

        app.terminate()
        launch()
        expectShown(row("12"))
        expectGone(row("7"))
    }

    // MARK: - Hiding the keyboard (#145)

    @MainActor
    func testKlaarAboveTheKeyboardClosesTheAddSheetFromTheNameAndTheNumberField() throws {
        launch()
        let done = app.buttons["spelers.keyboardDone"]

        tap(addButton)
        expectShown(keyboard, "the sheet opens with the keyboard up for Voornaam")
        expectShown(done)
        XCTAssertEqual(done.label, "Klaar")
        expectGone(app.buttons["spelers.keyboardSubmit"], "adding from the keyboard is offered on the number field")
        tap(done)
        expectGone(keyboard, "Klaar takes the keyboard down from the name field")
        expectGone(addSheet, "with the sheet: Klaar means done adding")

        tap(addButton)
        tap(field("spelers.number"))
        expectShown(keyboard)
        expectShown(app.buttons["spelers.keyboardSubmit"])
        tap(done)
        expectGone(keyboard, "Klaar takes the number pad down, which has no return key")
        expectGone(addSheet)
        expectShown(app.staticTexts["spelers.empty"], "nothing was added")
    }

    /// Replaces #145's "dragging the list down hides the keyboard": the list has no text field any more, so no
    /// keyboard can be up over it. The keyboard is the add sheet's, and it goes down with the sheet, however the
    /// sheet is closed.
    @MainActor
    func testTheKeyboardBelongsToTheAddSheetAndGoesDownWithIt() throws {
        try plant(players: (1...8).map { (id: $0, name: "Speler\($0)", number: String($0 + 10)) })
        launch()
        expectShown(row("11"))
        XCTAssertFalse(keyboard.exists, "the list opens with no keyboard")
        XCTAssertEqual(app.textFields.count, 0, "the list has no text field to bring a keyboard up")

        tap(addButton)
        expectShown(keyboard, "the add sheet brings the keyboard up")
        tap(app.buttons["spelers.addSheet.done"])
        expectGone(addSheet)
        expectGone(keyboard, "Klaar in the bar takes it down with the sheet")

        tap(addButton)
        expectShown(keyboard)
        swipeDown(addSheet)
        expectGone(addSheet, "swiping the sheet down closes it")
        expectGone(keyboard, "and takes the keyboard down with it")
    }

    @MainActor
    func testAddingFromTheKeyboardKeepsQuickEntry() throws {
        launch()
        openAddSheet()
        replace(field("spelers.name"), with: "Lotte")
        replace(field("spelers.number"), with: "7")
        tap(app.buttons["spelers.keyboardSubmit"])

        expectValue(field("spelers.name"), "Voornaam", "the form is cleared after adding")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "the name field is ready for the next player")
        expectShown(keyboard, "the keyboard stays up for the next player")

        // The form only adds (#149): the keyboard's button adds the next player too.
        replace(field("spelers.name"), with: "Fien")
        replace(field("spelers.number"), with: "8")
        let add = app.buttons["spelers.keyboardSubmit"]
        expectShown(add)
        XCTAssertEqual(add.label, "Toevoegen")
        tap(add)
        expectValue(field("spelers.name"), "Voornaam", "the form is cleared after the second player")
        closeAddSheet()
        expectRow("8", containing: "Fien")
        expectRow("7", containing: "Lotte")
    }

    @MainActor
    func testToevoegenStillFocusesTheNameForTheNextPlayer() throws {
        launch()
        add("Lotte", "7")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "quick entry: the name field is focused again")
        expectShown(keyboard)
        closeAddSheet()
        expectRow("7", containing: "Lotte")
    }

    // MARK: - Refusals, as the web app refuses them

    @MainActor
    func testEmptyNameTakenNumberAndBadNumberAreRefusedWithTheWebAppsMessages() throws {
        launch()
        addPlayer("Lotte", "7")

        // An empty name (spaces only count as empty).
        add("   ", "8")
        expectMessage("Vul een voornaam in.")
        expectGone(row("8"))

        // A number already taken.
        replace(field("spelers.name"), with: "Fien")
        replace(field("spelers.number"), with: "7")
        tap(submitButton)
        expectMessage("Rugnummer 7 is al van Lotte.")
        expectValue(field("spelers.name"), "Fien", "a refused entry stays in the form")

        // The same number written another way (#214): 07 is 7 on the shirt.
        replace(field("spelers.number"), with: "07")
        tap(submitButton)
        expectMessage("Rugnummer 07 is al van Lotte.")

        // No number.
        replace(field("spelers.number"), with: "")
        tap(submitButton)
        expectMessage("Vul een rugnummer van 0 tot 99 in.")

        closeAddSheet()
        expectCount(1)
        expectGone(row("8"))
        let players = try XCTUnwrap(try storedRoster()["players"] as? [[String: Any]])
        XCTAssertEqual(players.count, 1, "nothing refused was saved")
        expectGone(app.staticTexts["spelers.message"], "a refusal does not outlive the sheet")

        // A good entry clears the message.
        add("Fien", "7")
        expectMessage("Rugnummer 7 is al van Lotte.")
        replace(field("spelers.number"), with: "8")
        tap(submitButton)
        expectGone(app.staticTexts["spelers.message"])
        closeAddSheet()
        expectShown(row("8"))
    }

    @MainActor
    func testNameIsKeptAsTyped() throws {
        // Autocorrect (and with it spellcheck) is off for the name, as in the web app (#61). With autocorrect on,
        // the space after "Teh" would let the keyboard replace it.
        launch()
        addPlayer("Teh Lien", "3")
        let players = try XCTUnwrap(try storedRoster()["players"] as? [[String: Any]])
        XCTAssertEqual(players.first?["name"] as? String, "Teh Lien")
    }

    // MARK: - The 15-player limit

    @MainActor
    func testFifteenthPlayerFillsTheRosterAndASixteenthCannotBeAdded() throws {
        try plant(players: (1...14).map { (id: $0, name: "Speler\($0)", number: String($0 + 10)) })
        launch()
        expectCount(14)

        add("Lotte", "7")

        // Full: in the sheet, the form gives way to the web app's message, so a 16th cannot be entered.
        let full = app.staticTexts["spelers.full"]
        expectShown(full)
        XCTAssertEqual(
            full.label, "Maximaal 15 spelers. Verwijder eerst een speler om er een toe te voegen."
        )
        expectGone(field("spelers.name"))
        expectGone(submitButton)
        save("spelers-add-sheet-full")
        closeAddSheet()
        expectShown(row("7"))
        expectCount(15)
        expectGone(app.buttons["Toevoegen"], "the + leaves while the roster is full")

        // Still full after a restart.
        app.terminate()
        launch()
        expectCount(15)
        expectGone(addButton)
        expectGone(field("spelers.name"))

        // Editing a player is still possible on a full roster, and the form stays away behind the sheet.
        tapInRow(app.buttons["spelers.edit.7"])
        expectShown(saveButton)
        replace(field("spelers.sheet.name"), with: "Lotje")
        tap(saveButton)
        expectGone(sheet)
        expectRow("7", containing: "Lotje")
        expectCount(15)
        expectGone(addButton)
        expectGone(field("spelers.name"))

        // Removing one makes room again.
        tapInRow(app.buttons["spelers.remove.7"])
        tap(app.alerts["#7 Lotje verwijderen?"].buttons["Verwijder"])
        expectShown(addButton)
        expectCount(14)
        openAddSheet()
        expectShown(field("spelers.name"), "the sheet has its form back")
    }

    // MARK: - A missing or unreadable file

    @MainActor
    func testMissingFileStartsAnEmptyRoster() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: rosterFile.path))
        launch()
        expectShown(app.staticTexts["spelers.empty"])
        expectCount(0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: rosterFile.path), "nothing is written before a change")
    }

    @MainActor
    func testUnreadableFileStartsAnEmptyRosterAndIsReplacedOnTheNextChange() throws {
        try Data("{ dit is geen JSON".utf8).write(to: rosterFile)
        launch()
        expectShown(app.staticTexts["spelers.empty"])
        expectCount(0)

        addPlayer("Lotte", "7")
        XCTAssertEqual(try storedRoster()["version"] as? Int, 1)
    }

    @MainActor
    func testUnknownVersionAndDamagedPlayersAreNotShown() throws {
        // A file from a later version is not guessed at.
        try JSONSerialization.data(withJSONObject: [
            "version": 99, "nextId": 2, "players": [["id": 1, "name": "Lotte", "number": "7"]],
        ]).write(to: rosterFile)
        launch()
        expectShown(app.staticTexts["spelers.empty"])
        app.terminate()

        // One damaged player is dropped, the others stay (as the web app's normaliseRoster).
        try JSONSerialization.data(withJSONObject: [
            "version": 1, "nextId": 4, "players": [
                ["id": 1, "name": "Lotte", "number": "7"],
                ["id": 2, "name": "", "number": "8"],
                ["id": 3, "name": "Fien", "number": "123"],
                "geen speler",
            ],
        ]).write(to: rosterFile)
        launch()
        expectShown(row("7"))
        expectGone(row("8"))
        expectGone(row("123"))
        expectCount(1)
    }

    // MARK: - Damaged or extreme ids (review of #117)

    /// The web app's own id limit (JavaScript's largest safe integer), the largest id the store keeps.
    private let maxId = 9_007_199_254_740_991

    @MainActor
    func testOutOfRangeStoredIdsAreDroppedWithoutACrashAndAddingStillWorks() throws {
        try JSONSerialization.data(withJSONObject: [
            "version": 1, "nextId": Int.max, "players": [
                ["id": Int.max, "name": "Lotte", "number": "7"],
                ["id": Int.min, "name": "Noor", "number": "9"],
                ["id": maxId, "name": "Fien", "number": "12"],
            ],
        ]).write(to: rosterFile)
        launch()
        expectShown(row("12"), "an id at the limit is kept")
        expectGone(row("7"), "an id above the limit is damaged and dropped")
        expectGone(row("9"), "an id below the negative limit is damaged and dropped")

        addPlayer("Mila", "4")
        let stored = try storedRoster()
        let players = try XCTUnwrap(stored["players"] as? [[String: Any]])
        let mila = try XCTUnwrap(players.first { $0["name"] as? String == "Mila" })
        XCTAssertEqual(mila["id"] as? Int, 1, "no id above the limit is free, so the smallest free one is used")
        XCTAssertEqual(stored["nextId"] as? Int, 2)

        app.terminate()
        launch()
        expectShown(row("4"))
        expectShown(row("12"))
    }

    @MainActor
    func testExtremeNextIdOnAnEmptyRosterStillAdds() throws {
        // A next id far above the limit: read as damaged, the first player gets id 1.
        try JSONSerialization.data(withJSONObject: ["version": 1, "nextId": Int.max, "players": []])
            .write(to: rosterFile)
        launch()
        addPlayer("Lotte", "7")
        var stored = try storedRoster()
        XCTAssertEqual((stored["players"] as? [[String: Any]])?.first?["id"] as? Int, 1)
        XCTAssertEqual(stored["nextId"] as? Int, 2)
        app.terminate()

        // A next id exactly at the limit is used, and the one after it wraps to a free small id, never overflowing.
        try JSONSerialization.data(withJSONObject: ["version": 1, "nextId": maxId, "players": []])
            .write(to: rosterFile)
        launch()
        addPlayer("Lotte", "7")
        addPlayer("Fien", "12")
        stored = try storedRoster()
        let ids = (stored["players"] as? [[String: Any]])?.compactMap { $0["id"] as? Int }
        XCTAssertEqual(ids, [maxId, 1])
        XCTAssertEqual(stored["nextId"] as? Int, 2)
    }

    // MARK: - A failed save (review of #117)

    @MainActor
    func testAtAX2TheAddSheetUncoversAFailedSaveUntilStorageRecovers() throws {
        let blocked = storageDir.appendingPathComponent("geen-map")
        try Data("geen map".utf8).write(to: blocked)
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = blocked.path
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        launch()
        openAddSheet()
        replace(field("spelers.name"), with: "Lotte")
        replace(field("spelers.number"), with: "7")
        tap(app.buttons["spelers.keyboardSubmit"])

        // The player was accepted in memory. The warning is the only sign the write failed.
        let warning = "Opslaan lukte niet: de telefoon weigert opslag."
        let message = app.staticTexts["spelers.message"]
        expectMessage(warning)
        message.waitUntilStill()
        save("add-save-failed-ax2")
        expectGone(keyboard, "the failed save must be readable above the keyboard and its toolbar")
        XCTAssertTrue(app.frame.contains(message.frame))
        expectValue(field("spelers.name"), "Voornaam")
        closeAddSheet()
        expectRow("7", containing: "Lotte")
        expectMessage(warning)

        openAddSheet()
        expectMessage(warning)
        message.waitUntilStill()
        save("add-save-reopened-ax2")
        expectGone(keyboard, "reopening the sheet must leave the storage warning visible")
        XCTAssertTrue(app.frame.contains(message.frame))
        try FileManager.default.removeItem(at: blocked)
        replace(field("spelers.name"), with: "Fien")
        replace(field("spelers.number"), with: "12")
        tap(app.buttons["spelers.keyboardSubmit"])
        expectGone(message)
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) })
        expectShown(keyboard, "quick entry resumes after a successful write")
        save("add-save-recovered-ax2")
        closeAddSheet()
        expectRow("12", containing: "Fien")
        expectGone(message)
    }

    @MainActor
    func testFailedSaveShowsTheStorageMessage() throws {
        // The storage folder's path is a regular file, so the folder cannot be made and every write fails.
        let blocked = storageDir.appendingPathComponent("geen-map")
        try Data("geen map".utf8).write(to: blocked)
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = blocked.path
        launch()
        expectShown(app.staticTexts["spelers.empty"], "an unreadable storage folder starts empty")

        add("Lotte", "7")
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")
        closeAddSheet()
        expectShown(row("7"), "the change stays on screen, as on the web, with the message saying it was not stored")
        // Closing the sheet does not take the only sign away that she was not stored (review of #248).
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")
        XCTAssertEqual(try Data(contentsOf: blocked), Data("geen map".utf8), "nothing was written over the file")

        // Opening and closing the sheet again keeps it too: a failed save is not a refusal of the sheet.
        openAddSheet()
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")
        closeAddSheet()
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")

        // A relaunch shows that nothing was stored.
        app.terminate()
        launch()
        expectShown(app.staticTexts["spelers.empty"])

        // The warning stays until a save works: fail once more, then let the folder be made and add the next player.
        add("Lotte", "7")
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")
        closeAddSheet()
        expectMessage("Opslaan lukte niet: de telefoon weigert opslag.")
        try FileManager.default.removeItem(at: blocked)
        add("Fien", "12")
        expectGone(app.staticTexts["spelers.message"], "a save that works clears the warning")
        closeAddSheet()
        expectRow("12", containing: "Fien")
        expectGone(app.staticTexts["spelers.message"], "and it does not come back on the list")
        let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: blocked.appendingPathComponent("roster.json")))
        let players = try XCTUnwrap((stored as? [String: Any])?["players"] as? [[String: Any]])
        XCTAssertEqual(players.compactMap { $0["name"] as? String }.sorted(), ["Fien", "Lotte"], "both are stored now")
    }

    // MARK: - The Wisselbord look (#177)

    @MainActor
    func testToolbarPlusOpensTheAddSheetWithTheNameReadyAndLeavesTheListWhereItWas() throws {
        // 14 players: a list taller than the screen, and still room for one more.
        try plant(players: (1...14).map { (id: $0, name: "Speler\($0)", number: String($0 + 10)) })
        launch()
        let list = app.collectionViews.firstMatch
        for _ in 0..<8 where !isReachable(app.buttons["spelers.edit.24"]) { list.swipeUp() }
        XCTAssertTrue(isReachable(app.buttons["spelers.edit.24"]), "scrolled down to the last row")
        var settled = CGFloat.nan
        _ = waitUntil {
            let now = self.row("24").frame.minY
            defer { settled = now }
            return now == settled
        }
        let before = row("24").frame.minY

        tap(addButton)
        expectShown(addSheet, "the + opens the add sheet from far down the list")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "the name field is ready")
        tap(app.buttons["spelers.addSheet.done"])
        expectGone(addSheet)
        XCTAssertEqual(row("24").frame.minY, before, accuracy: 1, "the list is where it was under the sheet")

        // The fifteenth fills the roster: the + leaves.
        add("Lotte", "7")
        expectShown(app.staticTexts["spelers.full"])
        closeAddSheet()
        expectGone(addButton, "the + leaves while the roster is full")
        // Number 7 is the first row now, back at the top.
        for _ in 0..<8 where !inView(app.buttons["spelers.remove.7"]) { list.swipeDown() }
        tapInRow(app.buttons["spelers.remove.7"])
        tap(app.alerts["#7 Lotte verwijderen?"].buttons["Verwijder"])
        expectShown(addButton, "the + is back once there is room again")
    }

    @MainActor
    func testRowsKeepTodaysLabelsAndVisibleButtons() throws {
        try plant(players: [(id: 1, name: "Marie-Charlotte", number: "5")])
        launch()
        expectRow("5", containing: "Marie-Charlotte")
        XCTAssertEqual(row("5").label, "#5 Marie-Charlotte", "VoiceOver reads the number and the name as before")
        // Each button names its player for VoiceOver, so ten rows do not give ten buttons called "Wijzig" (#180, as the
        // web app since #205).
        XCTAssertEqual(app.buttons["spelers.edit.5"].label, "Wijzig #5 Marie-Charlotte")
        XCTAssertEqual(app.buttons["spelers.remove.5"].label, "Verwijder #5 Marie-Charlotte")
        XCTAssertEqual(app.staticTexts["spelers.total.5"].label, "speeltijd 0:00 min")
        for id in ["spelers.edit.5", "spelers.remove.5"] {
            let button = app.buttons[id]
            XCTAssertTrue(button.isHittable, "\(id) is a visible control, not only a swipe")
            XCTAssertGreaterThanOrEqual(button.frame.width, 44, "\(id) is a 44 pt tap target")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44, "\(id) is a 44 pt tap target")
        }
    }

    @MainActor
    func testAtAccessibilityLALongNameAndTheMinutesStayReadableAndTheButtonsWork() throws {
        // The longest name the form takes (20 characters).
        let name = "Marie-Charlotte Anne"
        try plant(players: [(id: 1, name: name, number: "88"), (id: 2, name: "Fien", number: "7")])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        launch()
        expectRow("88", containing: name)
        let row = row("88"), total = app.staticTexts["spelers.total.88"]
        reveal(total)
        XCTAssertTrue(total.isHittable, "the minutes are on screen")
        XCTAssertGreaterThan(total.frame.minY, row.frame.minY, "the minutes sit under the number and the name")
        XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "the name is not pushed off the screen")

        let edit = app.buttons["spelers.edit.88"]
        reveal(edit)
        tap(edit)
        expectShown(sheet)
        expectValue(field("spelers.sheet.name"), name)
        tap(cancelButton)
        expectGone(sheet)
        let remove = app.buttons["spelers.remove.88"]
        reveal(remove)
        tap(remove)
        expectShown(app.alerts["#88 \(name) verwijderen?"])
    }

    @MainActor
    func testAtTheLargestSizeToevoegenIsClearOfTheMatchBarOnLaunch() {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch()
        let add = app.buttons["spelers.emptyAdd"]
        expectShown(add)
        add.waitUntilStill()
        save("spelers-empty-ax5")
        XCTAssertTrue(isReachable(add), placeDescription(add))
    }

    @MainActor
    func testAtAX5EditingTheNumberFirstKeepsBothActions() throws {
        try editNumberFirst(size: "AccessibilityXXXL", drag: false)
    }

    @MainActor
    func testAtAX4DraggingTheEditFormKeepsBothActions() throws {
        try editNumberFirst(size: "AccessibilityXXL", drag: true)
    }

    /// The order matters on the short outer display. Open Rugnummer on a fresh sheet, before touching Voornaam.
    @MainActor private func editNumberFirst(size: String, drag: Bool) throws {
        try plant(players: [(id: 1, name: "Lotte", number: "7")])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
        launch()
        let edit = app.buttons["spelers.edit.7"]
        reveal(edit)
        tap(edit)
        let number = field("spelers.sheet.number")
        replace(number, with: "8")
        let done = app.buttons["spelers.sheet.keyboardDone"]
        XCTAssertTrue(done.appearsAndStill(timeout: 5))
        number.waitUntilStill()
        save("number-first-\(size)")
        checkNumberAboveKeyboard(number)
        if drag {
            // Drag up inside the form, between the header and the keyboard, without touching either.
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let from = origin.withOffset(CGVector(dx: number.frame.midX, dy: done.frame.minY - 30))
            from.press(forDuration: 0.05, thenDragTo: from.withOffset(CGVector(dx: 0, dy: -140)))
            XCTAssertTrue(done.isHittable)
            save("number-dragged-\(size)")
        }
        for button in [cancelButton, saveButton] {
            XCTAssertTrue(inView(button), "both actions with the number pad")
            XCTAssertGreaterThanOrEqual(button.frame.height, 44)
            XCTAssertGreaterThanOrEqual(button.frame.minY, app.frame.minY)
            XCTAssertLessThanOrEqual(button.frame.maxY, done.frame.minY)
        }
        hideSheetKeyboard()
        save("number-dismissed-\(size)")
        XCTAssertTrue(inView(cancelButton) && inView(saveButton), "both actions after Klaar")
        tap(saveButton)
        expectRow("8", containing: "Lotte")
        expectGone(row("7"))
    }

    @MainActor private func checkNumberAboveKeyboard(_ number: XCUIElement) {
        XCTAssertTrue(keyboard.appearsAndStill(timeout: 5))
        number.waitUntilStill()
        XCTAssertGreaterThanOrEqual(number.frame.minY, saveButton.frame.maxY)
        XCTAssertLessThanOrEqual(number.frame.maxY, keyboard.frame.minY, "the typed number clears the number pad")
    }

    @MainActor
    func testAtAX1ACorrectedEditCanBeSavedAfterARefusal() throws {
        try checkRefusedEdit(size: "M", owner: "Marie-Charlotte Anne", shot: "edit-refusal-ax1")
        replace(field("spelers.sheet.number"), with: "8")
        tap(saveButton)
        expectRow("8", containing: "Mila")
        expectGone(row("12"))
    }

    @MainActor
    func testAtAX2TheEditSheetRevealsTheWholeWarningAndKeepsTheDraft() throws {
        try checkRefusedEdit(size: "L", owner: "Marie-Charlotte Anne", shot: "edit-refusal-ax2")
        tap(cancelButton)
        expectRow("12", containing: "Fien")
    }

    @MainActor
    func testAtAX3ARefusedEditKeepsBothFieldsAndCancel() throws {
        try checkRefusedEdit(size: "XL", owner: "Lotte", shot: "edit-refusal-ax3")
        tap(cancelButton)
        expectRow("12", containing: "Fien")
    }

    @MainActor private func checkRefusedEdit(size: String, owner: String, shot: String) throws {
        try plant(players: [(id: 1, name: owner, number: "7"), (id: 2, name: "Fien", number: "12")])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibility\(size)"]
        launch()
        let edit = app.buttons["spelers.edit.12"]
        reveal(edit)
        tap(edit)
        let name = field("spelers.sheet.name"), number = field("spelers.sheet.number")
        replace(name, with: "Mila")
        hideSheetKeyboard()
        replace(number, with: "7")
        checkNumberAboveKeyboard(number)
        tap(saveButton)
        expectMessage("Rugnummer 7 is al van \(owner).", in: "spelers.sheet.message")
        expectGone(keyboard, "a refusal makes room for the message")
        let message = app.staticTexts["spelers.sheet.message"]
        message.waitUntilStill()
        save(shot)
        XCTAssertTrue(app.frame.contains(message.frame), "the refusal is readable without a drag")
        expectValue(name, "Mila")
        expectValue(number, "7")
        expectShown(app.staticTexts["spelers.sheet.title"])
    }

    @MainActor
    func testAtAX1TheAddSheetRevealsTheWholeWarningAndKeepsTheDraft() throws {
        try checkRefusedAdd(size: "M", owner: "Marie-Charlotte Anne", shot: "add-refusal-ax1")
        replace(field("spelers.number"), with: "8")
        tap(app.buttons["spelers.keyboardSubmit"])
        expectGone(app.staticTexts["spelers.message"])
        expectValue(field("spelers.name"), "Voornaam")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) })
        expectShown(keyboard, "correcting the number resumes quick entry")
        closeAddSheet()
        expectRow("8", containing: "Fien")
    }

    @MainActor
    func testAtAX5TheAddSheetShowsARefusalAboveTheKeyboard() throws {
        try checkRefusedAdd(size: "XXXL", owner: "Lotte", shot: "add-refusal-ax5")
    }

    @MainActor private func checkRefusedAdd(size: String, owner: String, shot: String) throws {
        try plant(players: [(id: 1, name: owner, number: "7")])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibility\(size)"]
        launch()
        tap(app.buttons["spelers.add"])
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) })
        app.typeText("Fien\n")
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.number")) })
        app.typeText("7")
        tap(app.buttons["spelers.keyboardSubmit"])
        expectMessage("Rugnummer 7 is al van \(owner).")
        let message = app.staticTexts["spelers.message"]
        expectGone(keyboard, "a refusal makes room for the message")
        message.waitUntilStill()
        save(shot)
        XCTAssertTrue(app.frame.contains(message.frame), "the refusal is readable without a drag")
        expectValue(field("spelers.name"), "Fien")
        expectValue(field("spelers.number"), "7")
    }

    @MainActor
    func testAtTheLargestSizeEditingKeepsSaveAndCancelAfterTyping() throws {
        try plant(players: [(id: 1, name: "Lotte", number: "7")])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch()
        let edit = app.buttons["spelers.edit.7"]
        reveal(edit)
        tap(edit)
        replace(field("spelers.sheet.name"), with: "Fien")
        hideSheetKeyboard()
        save("edit-after-klaar-ax5")
        XCTAssertTrue(inView(cancelButton), "Annuleren is still available after Klaar")
        tap(cancelButton)
        expectRow("7", containing: "Lotte")

        reveal(edit)
        tap(edit)
        replace(field("spelers.sheet.number"), with: "8")
        expectShown(keyboard)
        save("edit-number-ax5")
        checkNumberAboveKeyboard(field("spelers.sheet.number"))
        XCTAssertTrue(inView(saveButton), "Bewaren is available with the number pad open")
        tap(saveButton)
        expectRow("8", containing: "Lotte")
        expectGone(row("7"))
    }

    @MainActor
    func testAtAccessibilityLTheEmptyStateAndTheAddSheetAreUsable() throws {
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        launch()
        let empty = app.staticTexts["spelers.empty"], open = app.buttons["spelers.emptyAdd"]
        expectShown(empty)
        XCTAssertTrue(open.appears(timeout: Self.timeout) && isReachable(open), "the button is on screen, clear of the bars")
        XCTAssertLessThanOrEqual(empty.frame.maxX, app.frame.maxX, "the sentence is not pushed off the screen")
        XCTAssertGreaterThanOrEqual(empty.frame.minX, app.frame.minX)
        save("spelers-empty-axl")

        tap(open)
        expectShown(addSheet)
        XCTAssertTrue(waitUntil { self.hasFocus(self.field("spelers.name")) }, "the name field is ready")
        save("spelers-add-sheet-axl")
        replace(field("spelers.name"), with: "Marie-Charlotte Anne")
        replace(field("spelers.number"), with: "88")
        // The number pad is up: its Toevoegen adds, as the form's button does.
        let add = app.buttons["spelers.keyboardSubmit"]
        XCTAssertTrue(add.appears(timeout: Self.timeout) && add.isHittable, "Toevoegen is in reach")
        tap(add)
        expectValue(field("spelers.name"), "Voornaam")
        // A refusal is readable in the sheet.
        replace(field("spelers.name"), with: "Fien")
        replace(field("spelers.number"), with: "88")
        tap(add)
        expectMessage("Rugnummer 88 is al van Marie-Charlotte Anne.")
        let message = app.staticTexts["spelers.message"]
        expectGone(keyboard, "the number pad and its toolbar must clear the warning")
        message.waitUntilStill()
        save("spelers-add-sheet-message-axl")
        XCTAssertTrue(app.frame.contains(message.frame), "the refusal is readable without a drag")
        expectValue(field("spelers.name"), "Fien")
        expectValue(field("spelers.number"), "88")
        let done = app.buttons["spelers.addSheet.done"]
        XCTAssertTrue(done.isHittable, "Klaar is in reach")
        tap(done)
        expectGone(addSheet)
        expectRow("88", containing: "Marie-Charlotte Anne")
    }

    // MARK: - Helpers

    /// The toolbar + (#177).
    @MainActor private var addButton: XCUIElement { app.buttons["spelers.add"] }

    /// Scrolls until the element can be tapped where it is. Swipes only while the element does not exist yet, to find
    /// it; once it exists, only `nudgeIntoTheClear`'s slow, held drags move it, as a swipe can fling it past the clear
    /// space between the bars (#223, #232). Fails with the element's frame and the clear space when it still cannot be
    /// reached.
    @MainActor private func reveal(_ element: XCUIElement) {
        let list = app.collectionViews.firstMatch
        for _ in 0..<8 where !element.exists { list.swipeUp(velocity: .slow) }
        settle(element)
        var reachable = element.exists && isReachable(element)
        if !reachable, element.exists {
            nudgeIntoTheClear(element, in: list)
            reachable = isReachable(element)
        }
        XCTAssertTrue(reachable, "could not scroll to \(element): \(placeDescription(element))")
    }

    /// Whether the element can be tapped where it is: on screen, below the navigation bar and above the tab bar.
    /// `inView` alone counts an element under either bar, and a tap there lands on the bar (#237).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard inView(element) else { return false }
        let (top, bottom) = clearSpace(for: element)
        return element.frame.minY >= top && element.frame.maxY <= bottom
    }

    /// Between the navigation bar and the bars that float over the element (or the screen's bottom).
    @MainActor private func clearSpace(for element: XCUIElement) -> (top: CGFloat, bottom: CGFloat) {
        let screen = app.frame
        let navigationBar = app.navigationBars["Spelers"]
        let top = navigationBar.exists ? navigationBar.frame.maxY : screen.minY
        let frame = element.exists ? element.frame : screen
        var bottom = screen.maxY
        // The action to Match (#304) floats over the rows, as the tab bar under it does.
        for bar in [app.matchShortcut, app.tabBars.firstMatch] where bar.exists {
            let barFrame = bar.frame
            if barFrame.minX < frame.maxX, barFrame.maxX > frame.minX { bottom = min(bottom, barFrame.minY) }
        }
        return (top, bottom)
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

    @MainActor private func launch() {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        // #254: the tree can show Spelers before the window is on screen; a first tap then misses.
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Spelers"), "the Spelers tab can be tapped after launch")
    }

    @MainActor private func field(_ id: String) -> XCUIElement { app.textFields[id] }

    @MainActor private func row(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["spelers.player.\(number)"].firstMatch
    }

    /// Adds a player through the add sheet (#241), waits until the form is empty again, closes the sheet with Klaar and
    /// waits until she is listed, so the next step starts from the settled list.
    @MainActor private func addPlayer(_ name: String, _ number: String) {
        add(name, number)
        expectValue(field("spelers.name"), "Voornaam", "the form is cleared after adding")
        closeAddSheet()
        expectRow(number, containing: name)
    }

    /// Opens the add sheet with the toolbar + when it is not open yet, fills in the player and taps Toevoegen. The
    /// sheet stays open, as after a Toevoegen.
    @MainActor private func add(_ name: String, _ number: String) {
        openAddSheet()
        replace(field("spelers.name"), with: name)
        replace(field("spelers.number"), with: number)
        tap(submitButton)
    }

    /// The add sheet (#241), found by its title.
    @MainActor private var addSheet: XCUIElement { app.navigationBars["Spelers toevoegen"] }

    /// Opens the add sheet with the toolbar +, unless it is open already.
    @MainActor private func openAddSheet(file: StaticString = #filePath, line: UInt = #line) {
        guard !addSheet.exists else { return }
        tap(addButton, file: file, line: line)
        expectShown(addSheet, "the + opens the add sheet", file: file, line: line)
    }

    /// Closes the add sheet with Klaar in its bar, and waits until it is gone.
    @MainActor private func closeAddSheet(file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons["spelers.addSheet.done"], file: file, line: line)
        expectGone(addSheet, "Klaar closes the add sheet", file: file, line: line)
    }

    /// The form's Toevoegen / Bewaren button. Tapped by its identifier: while the number field is focused, the
    /// keyboard toolbar carries a button with the same label (#145).
    @MainActor private var submitButton: XCUIElement { app.buttons["spelers.submit"] }

    /// The edit actions live in the navigation bar, or in a fixed row at the largest sizes.
    @MainActor private var sheet: XCUIElement {
        let pinned = app.descendants(matching: .any)["spelers.sheet.actions"]
        return pinned.exists ? pinned : app.navigationBars.containing(.button, identifier: "spelers.sheet.save").firstMatch
    }
    @MainActor private var saveButton: XCUIElement { app.buttons["spelers.sheet.save"] }
    @MainActor private var cancelButton: XCUIElement { app.buttons["spelers.sheet.cancel"] }

    /// Whether the element is on screen and can be tapped; false when the list has unloaded it.
    @MainActor private func inView(_ element: XCUIElement) -> Bool { element.exists && element.isHittable }

    /// The season summary over the table (#304).
    @MainActor private var seasonCard: XCUIElement { app.buttons["spelers.season"] }

    /// Waits for the season summary to count this many players, then asserts it.
    @MainActor private func expectCount(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let label = "\(count) van 15 spelers"
        _ = waitUntil { self.seasonCard.exists && self.seasonCard.label == label }
        XCTAssertTrue(seasonCard.exists, "the season summary is shown", file: file, line: line)
        XCTAssertEqual(seasonCard.label, label, file: file, line: line)
    }

    /// Hides the keyboard in the sheet with its Klaar button, when the keyboard is up.
    @MainActor private func hideSheetKeyboard(file: StaticString = #filePath, line: UInt = #line) {
        let done = app.buttons["spelers.sheet.keyboardDone"]
        if done.exists {
            done.tap()
            expectGone(keyboard, "Klaar hides the keyboard in the sheet", file: file, line: line)
        }
    }

    /// Drags the edit sheet down by its title bar, as a coach closes it with a swipe.
    @MainActor private func swipeSheetDown() { swipeDown(sheet) }

    /// Drags a sheet down by its title bar (`bar`), as a coach closes it with a swipe.
    @MainActor private func swipeDown(_ bar: XCUIElement) {
        XCTAssertTrue(bar.appears(timeout: Self.timeout))
        // A swipe on a sheet that is still sliding in does not close it.
        bar.waitUntilStill()
        let from = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = from.withOffset(CGVector(dx: 0, dy: app.frame.height))
        from.press(forDuration: 0.05, thenDragTo: to)
    }

    /// The software keyboard, shown while a field is being edited.
    @MainActor private var keyboard: XCUIElement { app.keyboards.firstMatch }

    /// Whether the text field has the keyboard focus.
    @MainActor private func hasFocus(_ element: XCUIElement) -> Bool {
        (element.value(forKey: "hasKeyboardFocus") as? Bool) ?? false
    }

    /// Taps a button in a player's row. After Toevoegen the add sheet stays open (quick entry, #241) and covers the
    /// rows, so close it with Klaar first, as a coach would.
    @MainActor private func tapInRow(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        if addSheet.exists { closeAddSheet(file: file, line: line) }
        tap(element, file: file, line: line)
    }

    /// Taps an element once it is there, instead of failing at once when the screen is still catching up.
    @MainActor private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.appears(timeout: Self.timeout), "\(element) never appeared", file: file, line: line)
        // A tap on a sheet, button or bar that is still sliding in or out (the keyboard coming up moves the form)
        // lands beside it (#287: the wait above no longer takes a second, which used to cover this).
        element.waitUntilStill(timeout: 2)
        element.tap()
    }

    // MARK: - Waiting (a busy simulator is slow, so nothing is read the moment after a launch or tap)

    /// How long an element may take to appear, change or go away.
    private static let timeout: TimeInterval = 5

    /// Polls `condition` (every 0.1 s) until it holds or `timeout` has passed; true when it held.
    @MainActor private func waitUntil(_ timeout: TimeInterval = SpelersUITests.timeout, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline { return false }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        return true
    }

    @MainActor private func expectShown(
        _ element: XCUIElement, _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            element.appears(timeout: Self.timeout), "\(message) (\(element) never appeared)",
            file: file, line: line
        )
    }

    @MainActor private func expectGone(
        _ element: XCUIElement, _ message: String = "", file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertTrue(
            element.waitUntilGone(timeout: Self.timeout), "\(message) (\(element) is still there)",
            file: file, line: line
        )
    }

    /// Waits for a text field to hold `expected` (an empty field reads as its placeholder), then asserts it.
    @MainActor private func expectValue(
        _ element: XCUIElement, _ expected: String, _ message: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        _ = waitUntil { element.exists && element.value as? String == expected }
        XCTAssertEqual(element.value as? String, expected, message, file: file, line: line)
    }

    /// Waits for the validation message (in the add sheet, or `id`) to read `expected`, then asserts it.
    @MainActor private func expectMessage(
        _ expected: String, in id: String = "spelers.message", file: StaticString = #filePath, line: UInt = #line
    ) {
        let text = app.staticTexts[id]
        _ = waitUntil { text.exists && text.label == expected }
        XCTAssertTrue(text.exists, "no message shown", file: file, line: line)
        XCTAssertEqual(text.label, expected, file: file, line: line)
    }

    /// Waits for the player's row to exist and, when given, to carry `name` in its label.
    @MainActor private func expectRow(
        _ number: String, containing name: String? = nil, file: StaticString = #filePath, line: UInt = #line
    ) {
        let element = row(number)
        expectShown(element, "row \(number)", file: file, line: line)
        guard let name else { return }
        _ = waitUntil { element.exists && element.label.contains(name) }
        XCTAssertTrue(element.label.contains(name), "got \(element.label)", file: file, line: line)
    }

    /// Clears a text field and types the new text.
    @MainActor private func replace(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.appears(timeout: 5))
        field.waitUntilStill(timeout: 2)
        field.tap()
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        if !text.isEmpty { field.typeText(text) }
    }

    /// Keeps a screenshot with the test result, and writes it to `VERVANGING_SHOTS` when that folder is set (for the
    /// PR's screenshots), as the other UI test files do.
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

    @MainActor private func storedRoster() throws -> [String: Any] {
        let data = try Data(contentsOf: rosterFile)
        return try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @MainActor private func plant(players: [(id: Int, name: String, number: String)]) throws {
        let object: [String: Any] = [
            "version": 1,
            "nextId": (players.map(\.id).max() ?? 0) + 1,
            "players": players.map { ["id": $0.id, "name": $0.name, "number": $0.number] },
        ]
        try JSONSerialization.data(withJSONObject: object).write(to: rosterFile)
    }
}
