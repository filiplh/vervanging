import XCTest

/// The live actions (#103): In the zone (with the proposed sitter, which the coach can change) and Extra minuten keep a
/// player on, Uit on court brings a replacement on at once and on the bench changes nobody on court, Terug takes effect
/// from the next block, a refusal says why, and Uit and Terug are undone by one tap. What these do to the minutes at the
/// end, and the undo of a wissel with In the zone, are in WholeMatchTests (#325). The line under the last action comes
/// into view after a Wissel, an undo or a failed save, also when the coach had scrolled down the minutes table (PR #130
/// review).
///
/// Every test gives the app its own storage folder through `VERVANGING_STORAGE_DIR` and a fixed first seed through
/// `VERVANGING_SEED` (both read by debug builds only). The checks wait for elements instead of reading them at once.
final class LiveActionsUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!
    /// When the last Wissel tap was sent: taps are kept more than 600 ms apart, so none is taken as a double tap.
    private var lastWissel = Date.distantPast

    private let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë"]
    private let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5"]
    private let basisvijf = ["4", "7", "8", "10", "11"]

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        // With `TEST_RUNNER_VERVANGING_APPEARANCE=dark` (or `light`) the tests run in that mode (#303's screenshots).
        switch ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] {
        case "dark": XCUIDevice.shared.appearance = .dark
        case "light": XCUIDevice.shared.appearance = .light
        default: break
        }
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("live-actions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        app?.terminate()
        // The layout change is made on a turned phone; the next test starts upright.
        XCUIDevice.shared.orientation = .portrait
        if ProcessInfo.processInfo.environment["VERVANGING_APPEARANCE"] != nil { XCUIDevice.shared.appearance = .light }
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - In the zone and Extra minuten

    @MainActor
    func testInTheZoneKeepsThePlayerOnWithTheChosenSitter() throws {
        try plantRoster(12)
        try startMatch()
        let off = labels("live.off.")
        let on = labels("live.on.")
        let keep = try XCTUnwrap(off.first)

        chooseZone(keep)
        let proposed = try XCTUnwrap(sitter(), "the note names the proposed sitter")
        XCTAssertTrue(on.contains(proposed), "the proposal is a player due on: \(proposed)")
        XCTAssertEqual(zoneNote(), "\(keep) blijft in the zone op het veld, \(proposed) blijft op de bank.")

        // The coach picks another sitter.
        let other = try XCTUnwrap(on.first { $0 != proposed })
        chooseBench(other)
        XCTAssertEqual(zoneNote(), "\(keep) blijft in the zone op het veld, \(other) blijft op de bank.")

        tapWissel(expecting: "Blok 2 van 12")
        let wanted = "Wissel gedaan: blok 2."
        XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
        XCTAssertTrue(labels("live.court.").contains(keep), "\(keep) stays on")
        XCTAssertFalse(labels("live.court.").contains(other), "\(other) stays on the bench")
        XCTAssertTrue(labels("live.court.").contains(proposed), "the proposed sitter came on after all")
        XCTAssertFalse(zoneControl("live.zone.note").exists, "the choice was applied and cleared")
    }

    @MainActor
    func testExtraMinutenKeepsThePlayerOnAndSwitchingBackKeepsTheSitter() throws {
        try plantRoster(12)
        try startMatch()
        let keep = try XCTUnwrap(labels("live.off.").first)
        chooseZone(keep)
        let bench = try XCTUnwrap(sitter())
        setExtra(true)
        XCTAssertEqual(zoneNote(), "\(keep) speelt een extra blok (extra minuten, niet teruggegeven), \(bench) blijft op de bank.")
        setExtra(false)
        XCTAssertEqual(zoneNote(), "\(keep) blijft in the zone op het veld, \(bench) blijft op de bank.",
                       "switching back keeps the sitter")
        setExtra(true)

        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertTrue(labels("live.court.").contains(keep))
        XCTAssertFalse(labels("live.court.").contains(bench))
    }

    // MARK: - Match details (#306)

    /// Plan, Minuten and a player open over block 5 and leave it as it is, with In the zone, another sitter and Extra
    /// minuten prepared: the taps, the sheets, back and Sluiten. What they show and that they change nothing of the match
    /// is checked on the model (LiveActionsModelTests, LiveModelTests). Uit in a player's detail then goes through, and is
    /// undone by one tap.
    @MainActor
    func testTheMatchDetailsOpenOverTheBlockAndLeaveItAsItIs() throws {
        try plantRoster(12)
        try startMatch()
        for block in 2...5 { tapWissel(expecting: "Blok \(block) van 12") }
        let dueOn = labels("live.on.")
        let keep = try XCTUnwrap(labels("live.off.").first)
        chooseZone(keep)
        let proposed = try XCTUnwrap(sitter())
        let bench = try XCTUnwrap(dueOn.first { $0 != proposed })
        chooseBench(bench)
        setExtra(true)
        let next = labels("live.next.")
        XCTAssertTrue(next.count == 5 && next.contains(keep) && !next.contains(bench), "the proposed five: \(next)")
        XCTAssertTrue(zoneControl("live.zone.minutes").exists, "the minutes the choice changes")
        save("details-1-zone")
        let before = try play()

        // Plan, with the choice in it.
        let plan = app.buttons["live.plan"]
        reveal(plan)
        XCTAssertGreaterThanOrEqual(min(plan.frame.height, plan.frame.width), 43.5, "Plan is a full target: \(plan.frame)")
        plan.tap()
        let grid = app.descendants(matching: .any)["live.plan.grid"]
        XCTAssertTrue(grid.appears(timeout: 5), "the plan opens")
        XCTAssertEqual(labels("live.preview.", inMatch: false), next, "the plan shows the same five")
        let forecast = app.descendants(matching: .any)["live.forecast.\(number(keep))"]
        XCTAssertEqual(forecast.label, "\(keep) van 16:40 naar 20:00")
        XCTAssertTrue(app.staticTexts["live.plan.note"].label.hasPrefix("Blok 5 is omlijnd."))
        save("details-2-plan")
        closeDetail()
        XCTAssertEqual(try play(), before, "closing the plan keeps block 5 and the choice")

        // A jersey opens its player, with In the zone and Uit; closing leads back.
        let jersey = app.buttons["live.court.\(number(keep))"]
        reveal(jersey)
        XCTAssertGreaterThanOrEqual(min(jersey.frame.height, jersey.frame.width), 43.5, "a jersey is a full target: \(jersey.frame)")
        jersey.tap()
        let player = app.descendants(matching: .any)["live.player"]
        XCTAssertTrue(player.appears(timeout: 5), "the player opens")
        XCTAssertEqual(player.label, "\(keep), Op het veld, Blijft op het veld.")
        XCTAssertTrue(app.buttons["live.player.zone"].exists && app.buttons["live.player.uit"].exists, "their actions")
        save("details-3-player")
        closeDetail()
        XCTAssertEqual(try play(), before, "closing the player keeps block 5 and the choice")

        // Minuten: the players of this match, and back from one to the list. Not the Spelers tab.
        tapReveal(app.buttons["live.allMinutes"])
        XCTAssertTrue(app.staticTexts["live.sheet.note"].appears(timeout: 5), "Minuten opens")
        XCTAssertEqual(labels("live.sheet.row.", inMatch: false).count, 12, "every player of the match")
        XCTAssertFalse(app.buttons["spelers.edit.\(number(keep))"].exists, "nothing to edit here, as on Spelers")
        save("details-4-minutes")
        app.buttons["live.sheet.row.\(number(keep))"].tap()
        XCTAssertTrue(player.appears(timeout: 5), "a row opens its player")
        let inBar = app.navigationBars.buttons["Minuten tot nu"].firstMatch, inColumn = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntil { inBar.exists || inColumn.exists }, "the way back to Minuten")
        (inBar.exists ? inBar : inColumn).tap()
        XCTAssertTrue(app.staticTexts["live.sheet.note"].appears(timeout: 5), "back in Minuten")
        closeDetail()
        XCTAssertEqual(try play(), before, "Minuten keeps block 5 and the choice")
        XCTAssertTrue(app.tabButton("Match").isSelected, "Match stays selected throughout")

        // Uit from the detail: the sheet closes on the line that says so, and one tap undoes it.
        tapReveal(app.buttons["live.court.\(number(keep))"])
        let uit = app.buttons["live.player.uit"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5))
        uit.tap()
        let gone = "\(keep) uit, "
        XCTAssertTrue(message(startingWith: gone)?.hasPrefix(gone) == true, message() ?? "no message")
        XCTAssertTrue(waitForVisible(app.staticTexts["live.message"]), "the line is in view")
        undo(expecting: "Blok 5 van 12")
        XCTAssertEqual(labels("live.court.").sorted(), before.court)
    }

    /// Sluiten in a match detail: back on the live screen.
    @MainActor private func closeDetail() {
        let close = app.buttons["live.detail.close"]
        XCTAssertTrue(close.appearsAndStill(timeout: 5), "Sluiten is there")
        close.tap()
        XCTAssertTrue(close.waitUntilGone(), "the detail closes")
    }

    // MARK: - Spelers mid-match (#303)

    /// Spelers mid-match: at block 5, with In the zone and Extra minuten prepared, the coach opens Spelers, renames the
    /// player kept on and comes back through Match. The block, who is on court, the coming change, the minutes, the
    /// prepared choice and Ongedaan maken are as they were, under the player's old name: the match keeps its own
    /// players. The new name is for the next setup, which shows it. The prepared choice still goes through at the Wissel.
    @MainActor
    func testSpelersMidMatchKeepsThePlayAndTheEditIsForTheNextSetup() throws {
        try plantRoster(12)
        try startMatch()
        let (keep, bench, before) = try prepareBlockFive()
        save("midmatch-1-live")

        rename(number(keep), to: "Fleur")
        returnToMatch(expecting: "Blok 5 van 12")
        XCTAssertEqual(try play(), before, "the same play after Spelers")
        save("midmatch-2-live-again")

        goBackToSetup()
        let present = app.buttons["setup.present.\(number(keep))"]
        app.openAttendance()
        app.revealInAttendance(present)
        XCTAssertEqual(present.label, "#\(number(keep)) Fleur", "the next setup has the new name")
        app.closeAttendance()
        tapReveal(app.buttons["setup.backToMatch"])
        XCTAssertTrue(showsBlock("Blok 5 van 12"))
        XCTAssertEqual(try play(), before, "the same play after setup")

        tapWissel(expecting: "Blok 6 van 12")
        XCTAssertTrue(labels("live.court.").contains(keep), "\(keep) plays the extra block, under the match's name")
        XCTAssertFalse(labels("live.court.").contains(bench), "\(bench) stays on the bench")
    }

    /// The same across a layout change (#303), with both thresholds lowered so a turned phone has the Duo's inner screen
    /// shape (a stand-in, not an unfolded Duo): the coach renames the player on Spelers, the phone turns there, and Match
    /// leads back to the same play in the wide layout, with the tabs in the rail; Spelers and Match once more, then
    /// upright again in the phone layout with the bar: the same play each time, and the choice goes through.
    @MainActor
    func testSpelersMidMatchKeepsThePlayAcrossALayoutChange() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        app.launchEnvironment["VERVANGING_TABS_INNER_MIN"] = "500x0"
        try startMatch()
        // Decided before any turn, by name (#263, #265): the Duo's outer screen does not turn in the simulator.
        try XCTSkipIf(app.isDuoOuterScreen, "the Duo's outer screen does not turn to landscape in the simulator")
        let (keep, bench, before) = try prepareBlockFive()

        rename(number(keep), to: "Fleur")
        XCUIDevice.shared.orientation = .landscapeLeft
        let window = app.windows.firstMatch
        XCTAssertTrue(waitUntil { window.frame.width > window.frame.height }, "the phone turns on Spelers")
        XCTAssertTrue(waitUntil { self.app.tabButton("Spelers").frame.maxY <= self.app.tabButton("Match").frame.minY + 1 },
                      "turned, the tabs move to the rail")
        returnToMatch(expecting: "Blok 5 van 12")
        XCTAssertTrue(waitUntil { self.isWideLive() }, "the wide layout")
        save("midmatch-layout-1-wide")
        XCTAssertEqual(try play(), before, "the same play in the wide layout")

        app.openTab("Spelers")
        returnToMatch(expecting: "Blok 5 van 12")
        XCTAssertEqual(try play(), before, "the same play after Spelers in the wide layout")

        XCUIDevice.shared.orientation = .portrait
        XCTAssertTrue(waitUntil { window.frame.height > window.frame.width }, "the phone turns upright")
        XCTAssertTrue(waitUntil { !self.isWideLive() }, "the phone layout again")
        XCTAssertTrue(waitUntil { abs(self.app.tabButton("Spelers").frame.midY - self.app.tabButton("Match").frame.midY) < 1 },
                      "upright, the tabs are the bar again")
        save("midmatch-layout-2-phone")
        XCTAssertEqual(try play(), before, "the same play back in the phone layout")

        tapWissel(expecting: "Blok 6 van 12")
        XCTAssertTrue(labels("live.court.").contains(keep), "\(keep) plays the extra block")
        XCTAssertFalse(labels("live.court.").contains(bench), "\(bench) stays on the bench")
    }

    /// What the coach sees of the match: the block, who is on court, the coming change, every player's minutes in the
    /// table (whose rows exist in every layout), the prepared choice and whether Ongedaan maken can be tapped.
    private struct Play: Equatable {
        var title: String
        var court: [String]
        var off: [String]
        var on: [String]
        var minutes: [String]
        var note: String?
        var extra: String?
        var undo: Bool
    }

    @MainActor private func play() throws -> Play {
        // The LED strip's value, "blok 5 van 12, kwart 2": the block's title hides on the Duo's outer screen once the
        // page scrolls (#270).
        let strip = app.descendants(matching: .any)["live.ledStrip"]
        XCTAssertTrue(strip.appears(timeout: 5))
        let note = zoneControl("live.zone.note"), extra = app.switches["live.zone.extra"]
        let title = try XCTUnwrap(strip.value as? String, "missing block on the LED strip")
        XCTAssertEqual(title, "blok 5 van 12, kwart 2", "the LED strip identifies the prepared block")
        let minutes = try numbers.map { number in
            let value = try XCTUnwrap(rowValue(number), "missing minutes for #\(number)")
            XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "empty minutes for #\(number)")
            return value
        }
        return Play(title: title, court: labels("live.court.").sorted(), off: labels("live.off.").sorted(),
                    on: labels("live.on.").sorted(), minutes: minutes,
                    note: note.exists ? note.label : nil, extra: extra.exists ? extra.value as? String : nil,
                    undo: app.buttons["live.undo"].isEnabled)
    }

    /// Wissel to block 5, then In the zone for the first player due off with Extra minuten: the player kept on, the
    /// sitter and the play.
    @MainActor private func prepareBlockFive() throws -> (String, String, Play) {
        for block in 2...5 { tapWissel(expecting: "Blok \(block) van 12") }
        let keep = try XCTUnwrap(labels("live.off.").first)
        chooseZone(keep)
        let bench = try XCTUnwrap(sitter())
        setExtra(true)
        let before = try play()
        XCTAssertEqual(before.note, "\(keep) speelt een extra blok (extra minuten, niet teruggegeven), \(bench) blijft op de bank.")
        XCTAssertEqual(before.extra, "1")
        XCTAssertTrue(before.undo, "Ongedaan maken can be tapped")
        XCTAssertEqual(before.court.count, 5)
        return (keep, bench, before)
    }

    /// Opens Spelers and gives the player this name in the edit sheet. The sheet covers the tabs for a while; after
    /// Bewaren both can be tapped again.
    @MainActor private func rename(_ number: String, to name: String) {
        app.openTab("Spelers")
        let edit = app.buttons["spelers.edit.\(number)"]
        func reachable() -> Bool {
            guard edit.exists, edit.isHittable else { return false }
            let bar = app.tabBars.firstMatch
            return !bar.exists || edit.frame.maxY <= bar.frame.minY
        }
        for _ in 0..<8 where !reachable() { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(reachable(), "Wijzig for #\(number) can be tapped")
        edit.waitUntilStill()
        edit.tap()
        let field = app.textFields["spelers.sheet.name"]
        XCTAssertTrue(field.appears(timeout: 5), "the edit sheet")
        field.waitUntilStill(timeout: 2)
        field.tap()
        if let current = field.value as? String, !current.isEmpty {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(name)
        let save = app.buttons["spelers.sheet.save"]
        XCTAssertTrue(save.appears(timeout: 5))
        save.tap()
        XCTAssertTrue(field.waitUntilGone(), "Bewaren closes the sheet")
        let row = app.descendants(matching: .any)["spelers.player.\(number)"].firstMatch
        XCTAssertTrue(row.waitUntil(NSPredicate(format: "label CONTAINS %@", name)), "Spelers lists the new name")
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"), "the tabs can be tapped again after the sheet")
    }

    /// Back to the running match through the Match tab: the live screen at `title`, with Match selected.
    @MainActor private func returnToMatch(expecting title: String) {
        XCTAssertTrue(app.waitUntilTabCanBeTapped("Match"), "the Match tab can be tapped")
        app.tabButton("Match").tap()
        XCTAssertTrue(showsBlock(title), "Match leads back to \(title)")
        XCTAssertTrue(app.tabButton("Match").isSelected)
    }

    /// Whether the live screen shows this block ("Blok 5 van 12"), read from the LED strip's value ("blok 5 van 12,
    /// kwart 2"): the block's title sits in the page on the Duo's outer screen and hides once the page scrolls (#270).
    @MainActor private func showsBlock(_ title: String, timeout: TimeInterval = 5) -> Bool {
        app.descendants(matching: .any)["live.ledStrip"]
            .waitUntil(NSPredicate(format: "value BEGINSWITH %@", title.lowercased() + ","), timeout: timeout)
    }

    /// The back button to setup: in the navigation bar on the iPhone 17 Pro; on the iPhone Duo's outer screen in a side
    /// column, as the button `BackButton` without a label (#263).
    @MainActor private func goBackToSetup() {
        let inBar = app.navigationBars.buttons["Match"].firstMatch
        let inColumn = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntil { inBar.exists || inColumn.exists }, "the back button to setup")
        (inBar.exists ? inBar : inColumn).tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    /// The wide layout (either way round): the first player's row of the minutes table sits beside who is on court.
    @MainActor private func isWideLive() -> Bool {
        let row = tableRow(numbers[0])
        let court = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "live.court."))
            .firstMatch
        guard row.exists, court.exists else { return false }
        return row.frame.minX >= court.frame.maxX - 1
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

    @MainActor private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        return condition()
    }

    // MARK: - Uit and terug

    @MainActor
    func testUitOnCourtBringsOnAPlayerDueOnAndTerugWaitsForTheNextBlock() throws {
        try plantRoster(12)
        try startMatch()
        let dueOn = labels("live.on.")
        let player = try XCTUnwrap(labels("live.court.").first)

        choose("uit", number(player))
        let line = try XCTUnwrap(message())
        let replacement = try XCTUnwrap(dueOn.first { line == "\(player) uit, \($0) erin." },
                                        "\(line): a player due on at the next wissel comes on")
        XCTAssertTrue(waitForVisible(app.staticTexts["live.message"]), "the line comes into view after Uit")
        XCTAssertTrue(labels("live.court.").contains(replacement))
        XCTAssertFalse(labels("live.court.").contains(player))
        let note = app.staticTexts["live.replaced.\(number(player))"]
        XCTAssertTrue(note.appears(timeout: 5))
        XCTAssertEqual(note.label, "\(replacement) kwam erin voor \(player) (uit). Het blok telt voor \(player).")
        XCTAssertEqual(rowValue(number(player)), "0:00, uit")
        XCTAssertTrue(waitFor(overviewCell(number(player)), value: "0:00, uit"))

        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertEqual(minutes(overviewCell(number(player))), "3:20", "the block counts for the starter")
        choose("terug", number(player))
        let wanted = "\(player) terug vanaf het volgende blok."
        XCTAssertEqual(message(becoming: wanted), wanted)
        XCTAssertEqual(rowValue(number(player)), "3:20", "no longer uit")
        XCTAssertFalse(labels("live.court.").contains(player), "not back in the current block")
    }

    @MainActor
    func testUitOnTheBenchKeepsTheCourtAndBelowFiveSaysWhy() throws {
        try plantRoster(6)
        try startMatch()
        let court = labels("live.court.")
        let benched = try XCTUnwrap(names.prefix(6).indices.map { "#\(numbers[$0]) \(names[$0])" }
            .first { !court.contains($0) })

        choose("uit", number(benched))
        XCTAssertEqual(message(becoming: "\(benched) uit."), "\(benched) uit.")
        XCTAssertEqual(labels("live.court."), court, "nobody changes on court")

        choose("uit", number(try XCTUnwrap(court.first)))
        let wanted = "Dat kan nu niet: er moeten minstens 5 spelers overblijven."
        XCTAssertEqual(message(becoming: wanted), wanted)
        let inView = waitForVisible(app.staticTexts["live.message"])
        // The screen at this moment, kept with the result: the refusal under the title on the Duo's outer screen before
        // #263, in view after it.
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = "phone-refusal-line"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(inView, "the reason comes into view")
        XCTAssertEqual(labels("live.court."), court, "refused: nothing changed")
    }

    // MARK: - Undo

    @MainActor
    func testUitAndTerugAreUndoneByOneTap() throws {
        try plantRoster(12)
        try startMatch()
        tapWissel(expecting: "Blok 2 van 12")
        let court = labels("live.court.")
        let off = labels("live.off.")
        let on = labels("live.on.")

        // Uit on court.
        let player = try XCTUnwrap(court.first)
        let played = try XCTUnwrap(minutes(tableRow(number(player))))
        choose("uit", number(player))
        XCTAssertFalse(labels("live.court.").contains(player))
        undo(expecting: "Blok 2 van 12")
        XCTAssertEqual(labels("live.court."), court, "\(player) is back on")
        XCTAssertEqual(labels("live.off."), off, "the plan is as before")
        XCTAssertEqual(labels("live.on."), on)
        XCTAssertEqual(rowValue(number(player)), "\(played), op het veld")
        XCTAssertFalse(app.staticTexts["live.replaced.\(number(player))"].exists)

        // Terug.
        choose("uit", number(player))
        choose("terug", number(player))
        let wanted = "\(player) terug vanaf het volgende blok."
        XCTAssertEqual(message(becoming: wanted), wanted)
        undo(expecting: "Blok 2 van 12")
        XCTAssertEqual(rowValue(number(player)), "\(played), uit", "undo of Terug leaves the player uit")
        XCTAssertEqual(app.buttons["live.menu.\(number(player))"].label, "Terug: \(player)", "the menu offers Terug")
        // The menu really holds Terug again, with its VoiceOver label; it is not tapped.
        tapReveal(app.buttons["live.menu.\(number(player))"])
        let terug = app.buttons["live.terug.\(number(player))"]
        XCTAssertTrue(terug.appearsAndStill(timeout: 5), "Terug is back in the menu of \(player)")
        XCTAssertEqual(terug.label, "Terug: \(player)")
    }

    // MARK: - The line comes into view (PR #130 review)

    @MainActor
    func testTheLineUnderTheChangeComesIntoViewAfterAWisselAnUndoOrAFailedSave() throws {
        try plantRoster(12)
        try startMatch()

        scrollToTheBottom()
        let line = app.staticTexts["live.message"]
        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertTrue(message(startingWith: "Wissel gedaan: blok 2.")?.hasPrefix("Wissel gedaan: blok 2.") == true)
        XCTAssertTrue(waitForVisible(line), "after Wissel")

        scrollToTheBottom()
        XCTAssertFalse(isVisible(line), "scrolled away from the line")
        app.buttons["live.undo"].tap()
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        XCTAssertTrue(waitForVisible(line), "after Ongedaan maken")

        // A folder where the match file should be: the next write fails.
        let file = storageDir.appendingPathComponent("match.json")
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        scrollToTheBottom()
        XCTAssertFalse(isVisible(line))
        tapWissel(expecting: "Blok 2 van 12")
        let wanted = "Opslaan lukte niet: de telefoon weigert opslag."
        XCTAssertEqual(message(becoming: wanted), wanted)
        XCTAssertTrue(waitForVisible(line), "after a failed save")
    }

    // MARK: - Helpers

    @MainActor private func plantRoster(_ count: Int) throws {
        let players = (0..<count).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    /// Opens setup, picks the basisvijf in Aanwezig and taps Start: the live screen opens at block 1.
    @MainActor private func startMatch() throws {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        app.tapBasis(basisvijf)
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertTrue(app.buttons["live.wissel"].appears(timeout: 5))
    }

    /// "#10 Noor" → "10".
    @MainActor private func number(_ label: String) -> String {
        String(label.dropFirst().prefix { $0 != " " })
    }

    @MainActor private func zoneControl(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id] }

    /// Picks an option in one of the zone's menus.
    @MainActor private func pick(_ option: String, in id: String) {
        let menu = app.buttons[id]
        tapReveal(menu)
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'live.')", option)).firstMatch
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(option) in the menu")
        item.tap()
    }

    @MainActor private func chooseZone(_ player: String) {
        pick(player, in: "live.zone.keep")
        XCTAssertTrue(zoneControl("live.zone.note").appears(timeout: 5), "In the zone chosen")
    }

    @MainActor private func chooseBench(_ player: String) {
        pick(player, in: "live.zone.bench")
        XCTAssertTrue(waitFor(zoneControl("live.zone.note"), labelContaining: "\(player) blijft op de bank"))
    }

    @MainActor private func setExtra(_ on: Bool) {
        let toggle = app.switches["live.zone.extra"]
        reveal(toggle)
        if (toggle.value as? String == "1") != on { toggle.switches.firstMatch.tap() }
        XCTAssertTrue(waitFor(toggle, value: on ? "1" : "0"))
    }

    @MainActor private func zoneNote() -> String? {
        let note = zoneControl("live.zone.note")
        return note.appears(timeout: 5) ? note.label : nil
    }

    /// The player the note says stays on the bench.
    @MainActor private func sitter() -> String? {
        guard let note = zoneNote(), let comma = note.range(of: ", ", options: .backwards),
              let end = note.range(of: " blijft op de bank.") else { return nil }
        return String(note[comma.upperBound..<end.lowerBound])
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

    @MainActor private func undo(expecting title: String) {
        let button = app.buttons["live.undo"]
        XCTAssertTrue(waitFor(button, enabled: true))
        button.tap()
        XCTAssertTrue(app.staticTexts[title].appears(timeout: 5), title)
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
    }

    @MainActor private func message() -> String? {
        let text = app.staticTexts["live.message"]
        return text.appears(timeout: 5) ? text.label : nil
    }

    /// The line under the change once it reads `expected`, or what it reads after 5 s (nil when there is none). A tap
    /// changes the line a moment later, so reading it once can still give the previous line (#237, #232).
    @MainActor private func message(becoming expected: String) -> String? {
        message(matching: NSPredicate(format: "label == %@", expected))
    }

    /// The line under the change once it starts with `prefix`, or what it reads after 5 s (nil when there is none).
    @MainActor private func message(startingWith prefix: String) -> String? {
        message(matching: NSPredicate(format: "label BEGINSWITH %@", prefix))
    }

    @MainActor private func message(matching predicate: NSPredicate) -> String? {
        let text = app.staticTexts["live.message"]
        _ = text.waitUntil(predicate)
        return text.exists ? text.label : nil
    }

    /// A cell of the minutes at a glance, scrolled into view: since #174 the cells sit under the substitution board, and
    /// they are a lazy grid, whose cells are only there while in view.
    @MainActor private func overviewCell(_ number: String) -> XCUIElement {
        let cell = app.descendants(matching: .any)["live.overview.\(number)"]
        reveal(cell)
        return cell
    }

    @MainActor private func tableRow(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["live.minutes.\(number)"]
    }

    /// A row's whole value: "3:20", "3:20, op het veld" or "3:20, uit".
    @MainActor private func rowValue(_ number: String) -> String? {
        let row = tableRow(number)
        guard row.appears(timeout: 5) else { return nil }
        return row.value as? String
    }

    /// A cell's or row's minutes: "3:20" from "3:20, op het veld".
    @MainActor private func minutes(_ element: XCUIElement) -> String? {
        guard element.appears(timeout: 5), let value = element.value as? String else { return nil }
        return value.split(separator: ",").first.map(String.init)
    }

    /// The labels of the elements whose identifier starts with `prefix`, once the live screen is there (`inMatch` false:
    /// in a match detail over it).
    @MainActor private func labels(_ prefix: String, inMatch: Bool = true) -> [String] {
        if inMatch { XCTAssertTrue(app.staticTexts["live.subTime"].appears(timeout: 5)) }
        return app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .allElementsBoundByIndex.map { $0.label }
    }

    /// Whether the element sits wholly between the navigation bar and the Wissel bar.
    @MainActor private func isVisible(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let bar = app.descendants(matching: .any)["live.actions"]
        let frame = element.frame
        let top = app.navigationBars.firstMatch.frame.maxY
        return frame.minY >= top - 1 && frame.maxY <= bar.frame.minY + 1
    }

    @MainActor private func waitForVisible(_ element: XCUIElement) -> Bool {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if isVisible(element) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return false
    }

    /// Drags the page up in slow, held steps until the minutes table's last row stops moving: the end of the page. A
    /// fast swipe left the page gliding on while the test went on, and its distance varies with how the events arrive
    /// (#223, #232).
    @MainActor private func scrollToTheBottom() {
        let last = tableRow(numbers[numbers.count - 1])
        var previous: CGFloat?
        for _ in 0..<16 {
            guard drag(by: -app.frame.height / 3, toReveal: last, in: app.scrollViews.firstMatch) else { break }
            let now = last.exists ? last.frame.minY : nil
            if let now, let previous, abs(now - previous) < 1 { break }
            previous = now
        }
        XCTAssertTrue(last.exists && last.isHittable, "the end of the minutes table is on screen")
    }

    /// Whether the element can be tapped where it is: on screen, clear of the Start bar on setup (#150: a tap there
    /// would land on Start; only its own buttons lie inside it), and on the live screen wholly between the navigation
    /// bar and the Wissel bar (a tap on a row under the bar would land on Wissel).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let startBar = app.descendants(matching: .any)["setup.actions"]
        if startBar.exists, !["setup.start", "setup.anotherPlan"].contains(element.identifier),
           element.frame.intersects(startBar.frame) { return false }
        return !app.descendants(matching: .any)["live.actions"].exists || isVisible(element)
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
            (app.tabBars.firstMatch, []),
        ]
        for (bar, own) in bars where !own.contains(identifier) && bar.exists {
            let barFrame = bar.frame
            if barFrame.minX < frame.maxX, barFrame.maxX > frame.minX { bottom = min(bottom, barFrame.minY) }
        }
        return (top, bottom)
    }

    /// Uit or Terug through the player's row (#175): the ⋯ menu at the end of the row in the minutes table, then the
    /// item, which keeps today's identifier (`live.uit.4`, `live.terug.4`).
    @MainActor private func choose(_ action: String, _ number: String) {
        tapReveal(app.buttons["live.menu.\(number)"])
        let item = app.buttons["live.\(action).\(number)"]
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(action) in the menu of #\(number)")
        item.tap()
    }

    @MainActor private func tapReveal(_ element: XCUIElement) {
        reveal(element)
        element.tap()
    }

    @MainActor private func waitFor(_ element: XCUIElement, value: String) -> Bool {
        element.waitUntil(NSPredicate(format: "value == %@", value))
    }

    @MainActor private func waitFor(_ element: XCUIElement, labelContaining text: String) -> Bool {
        element.waitUntil(NSPredicate(format: "label CONTAINS %@", text))
    }

    @MainActor private func waitFor(_ element: XCUIElement, enabled: Bool) -> Bool {
        element.waitUntil(NSPredicate(format: "enabled == %@", NSNumber(value: enabled)))
    }
}
