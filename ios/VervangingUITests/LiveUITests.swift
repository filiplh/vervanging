import UIKit
import Vision
import XCTest

/// The live screen (#102): Wissel through a whole match, the minutes at a glance and in the table, undo, a double tap
/// that counts once, the match restored after a force-quit, long names on one line above the Wissel bar (#152), whole
/// minutes and bar labels at an accessibility text size (#199), the screen kept awake only while the match runs, and
/// the question before a new Start replaces a running match. The time board and the substitution board at the top
/// (#174): the coming wissel on them, nothing on them moving on its own, and no rolling numbers with Reduce Motion. The
/// screen keeping its shape from block to block, at the end of a quarter, in the last block and after the end (#239).
/// The accessibility pass (#180): VoiceOver labels for the drawn parts and the line read out after each action, and
/// every screen and action at Accessibility L, or with the settings a screenshot pass gives it.
///
/// Every test gives the app its own storage folder through `VERVANGING_STORAGE_DIR` and a fixed first seed through
/// `VERVANGING_SEED` (both read by debug builds only). The checks wait for elements instead of reading them at once.
final class LiveUITests: XCTestCase {
    private var storageDir: URL!
    private var app: XCUIApplication!
    /// When the last Wissel tap was sent: taps are kept more than 600 ms apart, so none is taken as a double tap.
    private var lastWissel = Date.distantPast

    private let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë",
                         "Roos", "Kato", "Nina"]
    private let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5", "6", "9", "17"]

    @MainActor override func setUp() async throws {
        continueAfterFailure = false
        storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: storageDir, withIntermediateDirectories: true)
        app = XCUIApplication()
        app.launchEnvironment["VERVANGING_STORAGE_DIR"] = storageDir.path
        app.launchEnvironment["VERVANGING_SEED"] = "7"
    }

    @MainActor override func tearDown() async throws {
        app?.terminate()
        // The inner screen turned is checked on a turned phone; the next test starts upright.
        XCUIDevice.shared.orientation = .portrait
        XCUIDevice.shared.appearance = .light
        if let storageDir { try? FileManager.default.removeItem(at: storageDir) }
    }

    // MARK: - A whole match

    @MainActor
    func testElevenWisselsAndEindeMatchShowTheMinutesAndKeepTheScreenAwakeUntilTheEnd() throws {
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"), "the screen stays on during the match")
        XCTAssertEqual(subTime(), "Wissel op 6:40")
        // One cell here and one row at the end show that the screen has the model's minutes; every player's are in
        // WholeMatchTests (#325).
        XCTAssertEqual(minutes(overviewCell("4")), "0:00", "only finished blocks count at tip-off (#54)")

        for block in 2...12 { tapWissel(expecting: "Blok \(block) van 12") }
        XCTAssertEqual(subTime(), "Laatste blok")
        XCTAssertEqual(wisselButton().label, "Einde match")
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"))

        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        let row = tableRow("4")
        reveal(row)
        XCTAssertEqual(minutes(row), "16:40", "#4")
        XCTAssertTrue(waitFor(awakeProbe(), value: "off"), "the screen may dim and lock again after the end")

        // Undo of the end goes back to the last block and keeps the screen on again.
        tapReveal(app.buttons["live.undo"])
        XCTAssertTrue(app.staticTexts["Blok 12 van 12"].appears(timeout: 5))
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"))
        tapWissel(expecting: "Einde match")

        tapReveal(app.buttons["live.newMatch"])
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        XCTAssertTrue(waitFor(awakeProbe(), value: "off"))
        XCTAssertFalse(app.buttons["setup.backToMatch"].appears(timeout: 1), "the match has ended")
    }

    // MARK: - Force-quit

    @MainActor
    func testForceQuittingMidMatchAndReopeningShowsTheSameBlockPlayersAndMinutes() throws {
        try plantRoster(10)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        for block in 2...4 { tapWissel(expecting: "Blok \(block) van 12") }
        let court = labels("live.court.")
        let off = labels("live.off.")
        let on = labels("live.on.")
        let overview = numbers.prefix(10).map { minutes(overviewCell($0)) }
        XCTAssertEqual(court.count, 5)
        XCTAssertEqual(overview.compactMap { $0 }.count, 10)

        let file = try JSONSerialization.jsonObject(with: Data(contentsOf: storageDir.appendingPathComponent("match.json")))
        XCTAssertEqual((file as? [String: Any])?["version"] as? Int, 1)

        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["Blok 4 van 12"].appears(timeout: 10), "the app opens on the match")
        XCTAssertTrue(wisselButton().appears(timeout: 5))
        // The Wissel button is the live screen's on-screen signal (#254, #256); the tabs are there too, with Match
        // selected (#303).
        waitUntilLiveIsOnScreen()
        XCTAssertTrue(app.tabButton("Match").isSelected, "Match is selected on the match the app opens on")
        XCTAssertFalse(app.tabButton("Spelers").isSelected)
        XCTAssertTrue(app.tabButton("Spelers").isHittable, "Spelers is there to pick")
        XCTAssertEqual(labels("live.court."), court)
        XCTAssertEqual(labels("live.off."), off)
        XCTAssertEqual(labels("live.on."), on)
        XCTAssertEqual(numbers.prefix(10).map { minutes(overviewCell($0)) }, overview)
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"))
    }

    // MARK: - Double tap and undo

    @MainActor
    func testADoubleTapOnWisselCountsOnceAndUndoTakesBackExactlyTheLastAction() throws {
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertFalse(app.buttons["live.undo"].isEnabled, "nothing to undo yet")

        wisselButton().doubleTap()
        lastWissel = Date()
        XCTAssertTrue(app.staticTexts["Blok 2 van 12"].appears(timeout: 5))
        XCTAssertFalse(app.staticTexts["Blok 3 van 12"].appears(timeout: 2), "the second tap is ignored (#49)")
        let wanted = "Wissel gedaan: blok 2. Erin: "
        XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
        let courtInTwo = labels("live.court.")

        tapWissel(expecting: "Blok 3 van 12")
        app.buttons["live.undo"].tap()
        XCTAssertTrue(app.staticTexts["Blok 2 van 12"].appears(timeout: 5), "back one block, not two")
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        XCTAssertTrue(app.staticTexts["live.message"].exists, "a line that fits stays plain text (#244)")
        XCTAssertFalse(app.buttons["live.message"].exists, "a line that fits is no button (#244)")
        XCTAssertEqual(labels("live.court."), courtInTwo)
        XCTAssertTrue(waitFor(app.buttons["live.undo"], enabled: false), "one step only")
        XCTAssertFalse(app.staticTexts["Blok 1 van 12"].exists)
    }

    // MARK: - Long names (#77, #152)

    @MainActor
    func testLongNamesStayOnOneLineAboveTheWisselBarAndToTheEndOfTheMatch() throws {
        // Three-word names of 20 characters (the longest the roster takes), one text size up (XL): before #152 they
        // wrapped to three lines in the half-width Eruit and Erin columns. Now every name stays on one line, cut with …
        // where the column runs out, and VoiceOver still reads the whole name.
        let long = (0..<15).map { "Wassim Mohammed Am\(String(UnicodeScalar(UInt8(65 + $0))))\(String(UnicodeScalar(UInt8(97 + $0))))" }
        try plantRoster(15, names: long)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        // The screen keeps its shape with long names too (#239): the confirmations naming them (three lines and more
        // at this size) stay in their two-line slot, so neither the boards nor the stat sheet move.
        XCTAssertTrue(timeBoard().appears(timeout: 5))
        let first = shape()
        // Wissel at least once, until three players go off at the next change: the confirmation line is then on screen.
        var block = 1
        repeat {
            block += 1
            XCTAssertLessThan(block, 12, "no change of three players in this plan")
            tapWissel(expecting: "Blok \(block) van 12")
            assertShape(first, onScreen: true, sheet: true, "block \(block) with long names")
        } while labels("live.off.").count < 3
        let wanted = "Wissel gedaan: blok \(block)."
        XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
        save("phone-live-long-names")

        // A tap on the long confirmation shows it whole. (This one, of two names, fits its two lines at a smaller size, so
        // it is not cut and shows no cue: the cut line and its cue are checked in
        // `testACutLineEndsInACueAndIsAButtonAndALineThatFitsHasNoCue`, #244.)
        let confirmation = try XCTUnwrap(message())
        XCTAssertGreaterThan(confirmation.count, 60, "a long confirmation: \(confirmation)")
        messageLine().tap()
        let shownWhole = app.staticTexts["live.message.whole"]
        XCTAssertTrue(shownWhole.appears(timeout: 5), "a tap shows the whole line")
        XCTAssertEqual(shownWhole.label, confirmation)
        // The picture shows it whole too: a popover laid out too short once cut its last line. Letters only, with
        // i and l taken as one letter (Vision reads the l of "AmLl" as an I).
        let letters = Self.letters
        let read = try readText(shownWhole)
        XCTAssertEqual(letters(read), letters(confirmation), "the popover shows \"\(read)\"")
        save("phone-live-long-names-whole-line")
        // A tap well under the popover, which covers the time board: on the substitution board, which takes no taps.
        changeBoard().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(waitUntil { !shownWhole.exists }, "a tap elsewhere closes it")
        assertShape(first, onScreen: true, sheet: true, "after reading the whole line")

        let bar = app.descendants(matching: .any)["live.actions"]
        XCTAssertTrue(bar.appears(timeout: 5))
        let barTop = bar.frame.minY
        let line = try lineHeight()
        let whole = Set((0..<15).map { "#\(numbers[$0]) \(long[$0])" })
        let rows = elements("live.off.") + elements("live.on.")
        XCTAssertEqual(elements("live.off.").count, 3)
        XCTAssertGreaterThanOrEqual(rows.count, 4)
        for row in rows {
            XCTAssertTrue(row.isHittable, row.label)
            XCTAssertLessThanOrEqual(row.frame.maxY, barTop, "\(row.label): the whole row sits above the Wissel bar")
        }
        // Every name on the screen: the change, the court and the minutes table. On the substitution board each name
        // sits under its big jersey number (#174), so those rows may be one board number taller.
        XCTAssertEqual(elements("live.minutes.").count, 15)
        assertOneLine(rows, line: line, rowPadding: 4 + boardNumberLine(.extraLarge), whole: whole, "on the board")
        assertOneLine(elements("live.court.") + elements("live.minutes."), line: line, rowPadding: 4, whole: whole,
                      "during the match")

        // The end of the match: the minutes per player, every name still on one line.
        while block < 12 {
            block += 1
            tapWissel(expecting: "Blok \(block) van 12")
        }
        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        XCTAssertEqual(elements("live.minutes.").count, 15)
        assertOneLine(elements("live.minutes."), line: line, rowPadding: 4, whole: whole, "after the end")
        save("phone-end-long-names")
    }

    // MARK: - The cue on a cut line (#244)

    /// A line the slot cuts ends in a cue and is a button to VoiceOver, still read whole; a line that fits has no cue and
    /// stays plain text. Whether a line is cut is read from the screen with Vision, apart from the app's own measure, in
    /// light and dark mode, and the slot keeps its place throughout (#239).
    @MainActor
    func testACutLineEndsInACueAndIsAButtonAndALineThatFitsHasNoCue() throws {
        let long = (0..<15).map { "Wassim Mohammed Am\(String(UnicodeScalar(UInt8(65 + $0))))\(String(UnicodeScalar(UInt8(97 + $0))))" }
        try plantRoster(15, names: long)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(timeBoard().appears(timeout: 5))
        let first = shape()

        // Wissel until a confirmation is cut: the line with three long names is, at this size.
        var looks: [LineLook] = []
        var block = 1
        repeat {
            block += 1
            XCTAssertLessThan(block, 12, "no cut confirmation in this plan")
            tapWissel(expecting: "Blok \(block) van 12")
            let wanted = "Wissel gedaan: blok \(block)."
            XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
            looks.append(try lookAtLine("block \(block)"))
            assertShape(first, onScreen: true, sheet: true, "block \(block)")
        } while !looks.last!.cutOnScreen
        save("phone-live-cut-line-light")

        XCUIDevice.shared.appearance = .dark
        looks.append(try lookAtLine("block \(block), dark"))
        save("phone-live-cut-line-dark")
        // The cue answers like the line: a tap shows it whole.
        messageLine().tap()
        let shownWhole = app.staticTexts["live.message.whole"]
        XCTAssertTrue(shownWhole.appears(timeout: 5), "a tap on the cut line shows it whole")
        XCTAssertEqual(shownWhole.label, looks.last!.label)
        changeBoard().coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(waitUntil { !shownWhole.exists }, "a tap elsewhere closes it")

        // A line that fits: the cue goes.
        app.buttons["live.undo"].tap()
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        looks.append(try lookAtLine("after the undo, dark"))
        save("phone-live-short-line-dark")
        XCUIDevice.shared.appearance = .light
        looks.append(try lookAtLine("after the undo"))
        save("phone-live-short-line-light")
        assertShape(first, onScreen: true, sheet: true, "after the undo")

        // And it comes back with the next cut line.
        tapWissel(expecting: "Blok \(block) van 12")
        XCTAssertTrue(message(startingWith: "Wissel gedaan: blok \(block).") != nil)
        looks.append(try lookAtLine("block \(block) again"))
        assertShape(first, onScreen: true, sheet: true, "block \(block) again")

        try assertCue(looks)
    }

    /// The boundary (review of #259): a line that fits the slot's whole width, but would need a third line in the width
    /// left beside the cue, loses the cue straight after a cut line, and looks the same as when it comes after a line
    /// that fits. The phone run finds a cut line of three names followed by a change of two (from the substitution board),
    /// and the screen is then laid out in the debug canvas at the width where that line of two names sits on the
    /// boundary: half the cue's width more than the line needs, worked out with the system's own text layout.
    @MainActor
    func testALineThatFitsTheWholeSlotLosesTheCueStraightAfterACutLine() throws {
        let long = (0..<15).map { "Wassim Mohammed Am\(String(UnicodeScalar(UInt8(65 + $0))))\(String(UnicodeScalar(UInt8(97 + $0))))" }
        try plantRoster(15, names: long)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXL"]
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])

        // Wissel until the change just made brought on three players and the next one brings on two.
        var block = 1
        var cameOn = 0
        repeat {
            cameOn = labels("live.on.").count
            block += 1
            XCTAssertLessThan(block, 11, "no change of three followed by one of two in this plan")
            tapWissel(expecting: "Blok \(block) van 12")
        } while !(cameOn == 3 && labels("live.on.").count == 2)
        let number = { (label: String) in Int(label.dropFirst().prefix { $0 != " " }) ?? 0 }
        let names = labels("live.on.").sorted { number($0) < number($1) }.joined(separator: ", ")
        let fits = "Wissel gedaan: blok \(block + 1). Erin: \(names)."
        // What the window keeps beside the line: the page's padding, and the device's own side insets (the Duo's outer
        // screen has its status bar at the side), which apply in the canvas too (see `DebugCanvas`). The line, cut or not,
        // spans the slot's width.
        let line = messageLine()
        XCTAssertTrue(line.appears(timeout: 5))
        let margins = app.windows.firstMatch.frame.width - line.frame.width
        // Back to the block before the cut line's change, which the canvas run makes again.
        app.buttons["live.undo"].tap()
        XCTAssertTrue(app.staticTexts["Blok \(block - 1) van 12"].appears(timeout: 5))

        // The width the line of two names needs at its smallest size (the line shrinks to 80%: the same as full size in a
        // width ÷ 0.8), and the cue's width with its gap.
        let font = UIFont.preferredFont(forTextStyle: .callout,
                                        compatibleWith: UITraitCollection(preferredContentSizeCategory: .extraLarge))
        let lines = { (width: CGFloat) -> Int in
            let height = (fits as NSString).boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                                          options: [.usesLineFragmentOrigin], attributes: [.font: font],
                                                          context: nil).height
            return Int((height / font.lineHeight).rounded())
        }
        var low: CGFloat = 100, high: CGFloat = 2000
        while high - low > 0.5 {
            let middle = (low + high) / 2
            if lines(middle) <= 2 { high = middle } else { low = middle }
        }
        let needed = 0.8 * high
        let symbol = UIImage(systemName: "chevron.down.circle",
                             withConfiguration: UIImage.SymbolConfiguration(font: font, scale: .small))
        let cue = 4 + (symbol?.size.width ?? 16)
        let width = (needed + cue / 2 + margins).rounded()
        print("boundary: \"\(fits)\" needs \(needed) pt, cue \(cue) pt, margins \(margins) pt, canvas \(width) pt wide, "
              + "\(Int(app.windows.firstMatch.frame.height)) pt high")

        // As high as this device's window, so the canvas is shown at full scale and Vision reads the line at full size (on
        // the Duo's outer screen a canvas of the iPhone 17 Pro's height was scaled down, and read as cut).
        let height = Int(app.windows.firstMatch.frame.height)
        app.terminate()
        app.launchEnvironment["VERVANGING_CANVAS"] = "\(Int(width))x\(height)@62,0,34,0"
        app.launch()
        XCTAssertTrue(app.windows["debug.canvas"].appears(timeout: 10), "the debug canvas shows the live screen")
        XCTAssertTrue(app.staticTexts["Blok \(block - 1) van 12"].appears(timeout: 10), "the app opens on the match")
        tapWissel(expecting: "Blok \(block) van 12")
        XCTAssertTrue(message(startingWith: "Wissel gedaan: blok \(block).") != nil)
        let cut = try lookAtLine("block \(block), three players on")
        XCTAssertTrue(cut.cutOnScreen, "the line of three names is cut: \(cut.label)")
        tapWissel(expecting: "Blok \(block + 1) van 12")
        XCTAssertTrue(message(startingWith: "Wissel gedaan: blok \(block + 1).") != nil)
        let afterCut = try lookAtLine("block \(block + 1), straight after the cut line")
        save("canvas-line-that-fits-straight-after-a-cut-line")
        app.buttons["live.undo"].tap()
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        let short = try lookAtLine("after the undo")
        tapWissel(expecting: "Blok \(block + 1) van 12")
        XCTAssertTrue(message(startingWith: "Wissel gedaan: blok \(block + 1).") != nil)
        let afterFit = try lookAtLine("block \(block + 1), after a line that fits")

        XCTAssertEqual(afterCut.label, fits, "the line of two names is the one measured")
        XCTAssertEqual(afterFit.label, afterCut.label)
        XCTAssertFalse(afterFit.cutOnScreen, "the line fits the whole slot: \(afterFit.label)")
        XCTAssertFalse(afterCut.cutOnScreen, "straight after the cut line it fits too: \(afterCut.label)")
        XCTAssertEqual(afterCut.isButton, afterFit.isButton, "the same line is a button or not, whatever came before")
        try assertCue([cut, afterCut, short, afterFit])
    }

    /// The Duo's inner screen upright (#105), in the debug canvas: there the line sits under the stat sheet, in its
    /// column, and a cut line ends in the cue too.
    @MainActor
    func testOnTheInnerScreenACutLineEndsInACueAndALineThatFitsHasNoCue() throws {
        let long = (0..<15).map { "Wassim Mohammed Am\(String(UnicodeScalar(UInt8(65 + $0))))\(String(UnicodeScalar(UInt8(97 + $0))))" }
        try plantRoster(15, names: long)
        app.launchEnvironment["VERVANGING_CANVAS"] = "669x951@50,0,20,0"
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(app.windows["debug.canvas"].appears(timeout: 10), "the debug canvas shows the live screen")
        XCTAssertTrue(timeBoard().appears(timeout: 5))
        let first = shape()

        var looks: [LineLook] = []
        var block = 1
        repeat {
            block += 1
            XCTAssertLessThan(block, 12, "no cut confirmation in this plan")
            tapWissel(expecting: "Blok \(block) van 12")
            let wanted = "Wissel gedaan: blok \(block)."
            XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
            looks.append(try lookAtLine("block \(block)"))
            assertShape(first, onScreen: true, sheet: true, "block \(block)")
        } while !looks.last!.cutOnScreen
        save("inner-upright-cut-line")

        app.buttons["live.undo"].tap()
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        looks.append(try lookAtLine("after the undo"))
        save("inner-upright-short-line")
        assertShape(first, onScreen: true, sheet: true, "after the undo")

        try assertCue(looks)
    }

    /// One look at the line under the last action, once it has settled.
    private struct LineLook {
        var context: String
        var label: String
        var frame: CGRect
        var isButton: Bool
        var isText: Bool
        /// Vision reads fewer letters on the screen than the line holds: the slot cut it.
        var cutOnScreen: Bool
        var shot: XCUIScreenshot
    }

    @MainActor private func lookAtLine(_ context: String) throws -> LineLook {
        let line = messageLine()
        XCTAssertTrue(line.appears(timeout: 5), context)
        // Settled: the same frame on two reads 0.2 s apart (the cue, when it comes, narrows the line).
        var last = CGRect.null
        XCTAssertTrue(waitUntil {
            let frame = line.frame
            defer { last = frame }
            return frame == last
        }, "\(context): the line settles")
        let label = line.label
        let read = try readText(line)
        let cutOnScreen = Self.letters(read).count + 3 < Self.letters(label).count
        print("lookAtLine \(context): reads \"\(read)\" of \"\(label)\"")
        return LineLook(context: context, label: label, frame: line.frame, isButton: app.buttons["live.message"].exists,
                        isText: app.staticTexts["live.message"].exists, cutOnScreen: cutOnScreen,
                        shot: XCUIScreen.main.screenshot())
    }

    /// Checks every look: a line cut on the screen is a button, and the cue is drawn at the end of its second line; a
    /// line that fits is plain text. The short line ("Ongedaan gemaakt.") leaves that corner empty, so no cue is drawn
    /// there. (A cut line's frame to the UI tests is the whole row, cue and all; the cut text itself ends well before the
    /// corner, which holds the cue alone.) The line starts at the same height every time: the slot does not move.
    @MainActor private func assertCue(_ looks: [LineLook]) throws {
        let fits = looks.filter { !$0.cutOnScreen }
        let cut = looks.filter(\.cutOnScreen)
        XCTAssertFalse(fits.isEmpty, "a line that fits was seen")
        XCTAssertFalse(cut.isEmpty, "a cut line was seen")
        let top = try XCTUnwrap(looks.first?.frame.minY)
        for look in looks {
            XCTAssertEqual(look.frame.minY, top, accuracy: 1, "\(look.context): the line starts where it always does")
        }
        for look in fits {
            XCTAssertFalse(look.isButton, "\(look.context): a line that fits is no button")
            XCTAssertTrue(look.isText, "\(look.context): a line that fits is plain text")
            if look.label.count < 30 {
                XCTAssertEqual(try cornerInk(look), 0, "\(look.context): no cue at the end of the slot")
            }
        }
        for look in cut {
            XCTAssertTrue(look.isButton, "\(look.context): a cut line is a button to VoiceOver")
            XCTAssertFalse(look.isText, "\(look.context): a cut line is not plain text")
            XCTAssertGreaterThan(look.label.count, 60, "\(look.context): VoiceOver reads it whole: \(look.label)")
            XCTAssertGreaterThan(try cornerInk(look), 20, "\(look.context): the cue is drawn at the end of the slot")
        }
    }

    /// The pixels in the line's bottom-right corner (its last 4%, at most 14 pt, of its second line) that differ clearly
    /// from the page.
    @MainActor private func cornerInk(_ look: LineLook) throws -> Int {
        let width = min(14, look.frame.width * 0.04)
        let corner = CGRect(x: look.frame.maxX - width, y: look.frame.midY, width: width, height: look.frame.height / 2)
        return try inkPixels(in: corner, of: look.shot)
    }

    @MainActor private func inkPixels(in rect: CGRect, of shot: XCUIScreenshot) throws -> Int {
        let image = shot.image
        let cgImage = try XCTUnwrap(image.cgImage)
        let scale = image.scale
        let strip = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale,
                           height: rect.height * scale).integral
        let cropped = try XCTUnwrap(cgImage.cropping(to: strip))
        let width = cropped.width, height = cropped.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: width, height: height,
                                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                                  space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // The page: the colour most pixels have.
        var counts: [Int: Int] = [:]
        for i in stride(from: 0, to: pixels.count, by: 4) {
            counts[Int(pixels[i]) << 16 | Int(pixels[i + 1]) << 8 | Int(pixels[i + 2]), default: 0] += 1
        }
        let mode = counts.max { $0.value < $1.value }?.key ?? 0
        let page = (mode >> 16 & 0xFF, mode >> 8 & 0xFF, mode & 0xFF)
        var ink = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let difference = abs(Int(pixels[i]) - page.0) + abs(Int(pixels[i + 1]) - page.1)
                + abs(Int(pixels[i + 2]) - page.2)
            if difference > 120 { ink += 1 }
        }
        return ink
    }

    /// Letters only, lower case, with i and l taken as one letter (Vision reads the l of "AmLl" as an I).
    private static func letters(_ text: String) -> String {
        text.lowercased().filter(\.isLetter).replacingOccurrences(of: "i", with: "l")
    }

    /// The height of one line of body text: the "Op het veld" heading, a single line in a font of the same size.
    @MainActor private func lineHeight() throws -> CGFloat {
        let heading = app.staticTexts["Op het veld"].firstMatch
        XCTAssertTrue(heading.appears(timeout: 5))
        return heading.frame.height
    }

    /// The height of one line of the substitution board's jersey numbers at this text size: 44 pt Compressed Black for
    /// the default size, scaled like the large title (`wisselBoardNumber(size: 44)` in `LiveBoards.swift`).
    @MainActor private func boardNumberLine(_ size: UIContentSizeCategory) -> CGFloat {
        let traits = UITraitCollection(preferredContentSizeCategory: size)
        let points = UIFontMetrics(forTextStyle: .largeTitle).scaledValue(for: 44, compatibleWith: traits)
        return ceil(UIFont.systemFont(ofSize: points, weight: .black).lineHeight)
    }

    /// No name row is taller than one line (with its own padding): two lines would be about twice the line height.
    /// Each row still carries the whole name for VoiceOver.
    @MainActor private func assertOneLine(_ rows: [XCUIElement], line: CGFloat, rowPadding: CGFloat, whole: Set<String>,
                               _ context: String) {
        XCTAssertFalse(rows.isEmpty, context)
        for row in rows {
            let height = row.frame.height
            XCTAssertLessThanOrEqual(height, 1.5 * line + rowPadding,
                                     "\(context): \(row.identifier) \(row.label) is on one line (\(height) pt; a line is \(line) pt)")
            XCTAssertTrue(whole.contains(row.label), "\(context): \(row.label) is the whole name")
        }
    }

    // MARK: - Accessibility text sizes (#199)

    @MainActor
    func testAtAccessibilityLEveryCellShowsItsWholeMinutesAndTheBarLabelsAreWhole() throws {
        // Accessibility L, the size #180 sets as the target, with 15 players: before #199 the minutes at a glance kept
        // eight cells to a row and cut every minutes value to "0:…", and the Wissel bar's fixed height and width cut
        // "Ongedaan maken" and "Einde match".
        try plantRoster(15)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        tapWissel(expecting: "Blok 2 van 12")
        assertWholeMinutes("block 2")
        try assertWholeBarLabel("live.undo", "Ongedaan maken")
        try assertWholeBarLabel("live.wissel", "Wissel")
        save("phone-live-ax-l")

        for block in 3...12 { tapWissel(expecting: "Blok \(block) van 12") }
        assertWholeMinutes("the last block")
        try assertWholeBarLabel("live.undo", "Ongedaan maken")
        try assertWholeBarLabel("live.wissel", "Einde match")
        save("phone-live-ax-l-last-block")
    }

    /// Every cell of the minutes at a glance is wide enough for its minutes at the full Accessibility L size, in the
    /// cell's boldest font (bold callout, digits of one width), inside its 3 pt padding: shrunk to fit, they were cut.
    @MainActor private func assertWholeMinutes(_ context: String) {
        let traits = UITraitCollection(preferredContentSizeCategory: .accessibilityLarge)
        let size = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: traits).pointSize
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .bold)
        for number in numbers {
            let cell = overviewCell(number)
            reveal(cell)
            guard let value = minutes(cell) else { return XCTFail("\(context): no minutes in cell #\(number)") }
            let needed = ceil((value as NSString).size(withAttributes: [.font: font]).width)
            XCTAssertLessThanOrEqual(needed, cell.frame.width - 6 + 0.5,
                                     "\(context): #\(number) \(value) needs \(needed) pt; the cell is \(cell.frame.width) pt")
        }
    }

    /// The bar button shows its whole label: the text read from a picture of the button (Vision's text recognition) is
    /// the label, with no … where it was cut. The button's accessibility label is always whole, so only the picture
    /// shows a cut.
    @MainActor private func assertWholeBarLabel(_ id: String, _ label: String) throws {
        let button = app.buttons[id]
        reveal(button)
        XCTAssertEqual(button.label, label)
        let read = try readText(button)
        XCTAssertFalse(read.contains("…") || read.contains("..."), "\(id) is cut: \(read)")
        // Exactly the label's letters (spaces and line breaks aside): a cut, wrong or extra word fails. The one
        // tolerated reading is the known misread in `knownMisreads`.
        let letters = { (text: String) in text.lowercased().filter(\.isLetter) }
        let accepted = [letters(label)] + (Self.knownMisreads[label] ?? [])
        XCTAssertTrue(accepted.contains(letters(read)), "\(id) shows \"\(read)\", not \"\(label)\"")
    }

    /// Readings of a whole, uncut bar label that Vision gets wrong, by label, as letters only. On the amber glass of
    /// Wissel (#175) the simulator's Vision reads the uncut "WISSEL" as "WISSELR", while it reads any crop of the same
    /// picture, and macOS Vision the whole picture, as "WISSEL" (seen on iOS 27.2): the extra letter is the
    /// recogniser's, not the screen's. Only this exact reading is let through; any other extra letter still fails.
    private static let knownMisreads: [String: [String]] = ["Wissel": ["wisselr"]]

    /// The text Vision reads in a picture of the element, its lines from top to bottom joined with spaces.
    @MainActor private func readText(_ element: XCUIElement) throws -> String {
        let image = try XCTUnwrap(element.screenshot().image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? [])
            .sorted { $0.boundingBox.minY > $1.boundingBox.minY }
            .compactMap { $0.topCandidates(1).first?.string }
            .joined(separator: " ")
    }

    // MARK: - The boards (#174)

    @MainActor
    func testTheBoardsShowTheComingWisselAndNothingOnThemMovesOnItsOwn() throws {
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(waitFor(boardMotionProbe(), value: "roll"), "the numbers roll to their new value")
        XCTAssertEqual(subTime(), "Wissel op 6:40")
        save("phone-live-boards-top")
        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertEqual(subTime(), "Wissel op 3:20")
        XCTAssertFalse(labels("live.off.").isEmpty)
        XCTAssertFalse(labels("live.on.").isEmpty)
        for row in elements("live.off.") + elements("live.on.") {
            XCTAssertTrue(timeBoard().frame.maxY <= row.frame.minY, "\(row.label) sits under the time board")
            XCTAssertTrue(changeBoard().frame.contains(row.frame), "\(row.label) sits on the substitution board")
        }
        save("phone-live-boards")

        // ADR-001: no clock. The boards look exactly the same seconds later: nothing counts down, ticks or glows.
        let before = [timeBoard(), changeBoard()].map { $0.screenshot().pngRepresentation }
        Thread.sleep(forTimeInterval: 3)
        let after = [timeBoard(), changeBoard()].map { $0.screenshot().pngRepresentation }
        XCTAssertEqual(before, after, "nothing on the boards changes without a tap")

        tapWissel(expecting: "Blok 3 van 12")
        XCTAssertEqual(subTime(), "Einde kwart")
        save("phone-live-boards-end-of-quarter")
    }

    @MainActor
    func testWithReduceMotionTheBoardsSwapTheirNumbersWithoutRolling() throws {
        // Debug builds force Reduce Motion on with this variable: the simulator's own setting cannot be changed from a
        // UI test.
        app.launchEnvironment["VERVANGING_REDUCE_MOTION"] = "1"
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(waitFor(boardMotionProbe(), value: "swap"), "no transition and no animation")
        tapWissel(expecting: "Blok 2 van 12")
        XCTAssertEqual(subTime(), "Wissel op 3:20")
        XCTAssertTrue(waitFor(boardMotionProbe(), value: "swap"))
        save("phone-live-boards-reduce-motion")
    }

    /// With Reduce Motion, an action taken lower down the page brings the page back to its top with the block's title in
    /// view (#270). On the iPhone Duo's outer screen the title sits in the page and hides as the page scrolls down; after
    /// the jump to the top it stayed hidden, so the coach saw no "Blok 2 van 12" and no quarter above the line. On the
    /// iPhone 17 Pro the title stays in the navigation bar.
    @MainActor
    func testWithReduceMotionAnActionLowerDownBringsBackTheBlockTitle() throws {
        app.launchEnvironment["VERVANGING_REDUCE_MOTION"] = "1"
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(waitFor(boardMotionProbe(), value: "swap"), "Reduce Motion is on")
        tapWissel(expecting: "Blok 2 van 12")
        // Down to the end of the minutes table, where the title in the page is hidden, then Uit in a row's menu.
        reveal(tableRow(numbers[11]))
        let starter = try XCTUnwrap(elements("live.court.").first?.label)
        let number = String(starter.dropFirst().prefix { $0 != " " })
        let menu = app.buttons["live.menu.\(number)"]
        tapReveal(menu)
        let uit = app.buttons["live.uit.\(number)"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5), "the row's menu opens")
        uit.tap()
        XCTAssertTrue(waitUntil { menu.label.hasPrefix("Terug:") }, "\(starter) uit")
        let title = app.staticTexts["Blok 2 van 12"]
        XCTAssertTrue(title.appears(timeout: 5), "the block's title is in view after the action")
        XCTAssertTrue(title.isHittable, "the block's title is on screen: \(title.frame)")
        let line = messageLine()
        XCTAssertTrue(line.appears(timeout: 5) && line.isHittable, "the line under the action is in view")
        XCTAssertGreaterThanOrEqual(line.frame.minY, title.frame.maxY, "the line sits below the title")
        save("phone-reduce-motion-title-after-action")
    }

    // MARK: - One shape through the match (#239)

    /// The live screen keeps its shape (#239): from block 1 through the end of a quarter, the last block and the end,
    /// the time board and the substitution board keep their frames, and while the match runs the stat sheet keeps its
    /// top, also when the first confirmation comes in under In the zone. Before #239 the time board lost its "Wissel op"
    /// row at "Einde kwart" and the page under it moved up and down again.
    @MainActor
    func testTheBoardsAndTheStatSheetKeepTheirPlaceFromBlockToBlockAndAfterTheEnd() throws {
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        try assertOneShapeThroughTheMatch("phone", onScreen: true, readWords: true)
    }

    /// The same at Accessibility L (the size #180 sets as the target), where the words must fit the slot without being
    /// cut. The page is taller than the screen there; the line under the last action sits at its top, so the first
    /// confirmation scrolls nothing and the boards keep their places on the screen too.
    @MainActor
    func testAtAccessibilityLTheBoardsKeepTheirShapeAndTheWordsFitTheSlot() throws {
        try plantRoster(12)
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        try assertOneShapeThroughTheMatch("phone-ax-l", onScreen: true, readWords: true)
    }

    /// In the zone makes the next change bigger than the plan's biggest (three players against two in this match), and
    /// the substitution board draws the three rows denser in the room it kept: it keeps its size, the rows stay on it,
    /// and the stat sheet stays where it was; an undo back to the smaller change changes nothing either (#239). Choosing
    /// In the zone opens its choice and may scroll the page to it, so the shape is checked as the boards' sizes and the
    /// distances between them and the stat sheet.
    @MainActor
    func testABiggerChangeAfterInTheZoneFitsTheBoardWithoutMovingAnything() throws {
        try plantRoster(12)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(timeBoard().appears(timeout: 5))
        let first = shape()
        XCTAssertEqual(elements("live.off.").count, 2, "the plan's changes have two players")

        let keep = try XCTUnwrap(elements("live.off.").first?.label)
        let menu = app.buttons["live.zone.keep"]
        XCTAssertTrue(menu.appears(timeout: 5))
        // On the iPhone Duo's outer screen In the zone sits under the Wissel bar at scroll 0 with two rows on the board
        // (y 572 against the bar's 578): a tap where it is lands on Wissel. So it is brought into the clear first, as
        // every other control in these tests (#263).
        tapReveal(menu)
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", keep, "live.zone.keep"))
            .firstMatch
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(keep) in the menu")
        item.tap()
        XCTAssertTrue(app.descendants(matching: .any)["live.zone.note"].appears(timeout: 5), "In the zone chosen")
        tapWissel(expecting: "Blok 2 van 12")

        XCTAssertEqual(elements("live.off.").count, 3, "In the zone made the coming change three players")
        XCTAssertEqual(elements("live.on.").count, 3)
        assertShape(first, onScreen: false, sheet: true, "block 2, three players at the coming change")
        let board = changeBoard().frame
        for row in elements("live.off.") + elements("live.on.") {
            XCTAssertTrue(board.contains(row.frame), "\(row.label) sits on the board: \(row.frame) in \(board)")
        }
        save("phone-dense-board")

        tapReveal(app.buttons["live.undo"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertTrue(waitUntil { self.elements("live.off.").count == 2 }, "back to the change of two")
        assertShape(first, onScreen: false, sheet: true, "after the undo")
    }

    /// The Duo's inner screen turned (#179), in the debug canvas: the boards at their wide size keep their frames too.
    @MainActor
    func testTheTurnedInnerScreenKeepsItsBoardsInPlaceThroughTheMatch() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_CANVAS"] = "951x669@0,0,31,83"
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        let canvas = app.windows["debug.canvas"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the debug canvas shows the live screen")
        // The Duo simulator's outer screen does not turn (#263): known from its window's size, before turning, so a turn
        // that fails anywhere else fails the test.
        try XCTSkipIf(app.isDuoOuterScreen, "the Duo's outer screen does not turn to landscape in the simulator")
        // Turned, the phone is 874 × 402 pt: the canvas is scaled to 402 / 669 of its size (see WideLayoutUITests).
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(waitUntil { abs(canvas.frame.height - 402) < 2 }, "the canvas fills the turned phone's height")
        try assertOneShapeThroughTheMatch("inner-turned", onScreen: true, readWords: false)
    }

    /// The Duo's inner screen upright (#179), in the debug canvas.
    @MainActor
    func testTheUprightInnerScreenKeepsItsBoardsInPlaceThroughTheMatch() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_CANVAS"] = "669x951@50,0,20,0"
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        XCTAssertTrue(app.windows["debug.canvas"].appears(timeout: 10), "the debug canvas shows the live screen")
        try assertOneShapeThroughTheMatch("inner-upright", onScreen: true, readWords: false)
    }

    /// Where the boards and the stat sheet sit: their frames, and the top of the stat sheet (its heading).
    private struct Shape {
        var timeBoard: CGRect
        var changeBoard: CGRect
        var sheetTop: CGFloat

        /// The same shape within 1 pt. `onScreen`: also in the same place on the screen; otherwise only the boards' sizes
        /// and the distances from the time board's top to the substitution board and the stat sheet.
        func matches(_ other: Shape, onScreen: Bool, sheet: Bool) -> Bool {
            let close = { (a: CGFloat, b: CGFloat) in abs(a - b) <= 1 }
            let sizes = close(timeBoard.width, other.timeBoard.width) && close(timeBoard.height, other.timeBoard.height)
                && close(changeBoard.width, other.changeBoard.width)
                && close(changeBoard.height, other.changeBoard.height)
            let offsets = close(changeBoard.minY - timeBoard.minY, other.changeBoard.minY - other.timeBoard.minY)
                && close(changeBoard.minX, other.changeBoard.minX) && close(timeBoard.minX, other.timeBoard.minX)
                && (!sheet || close(sheetTop - timeBoard.minY, other.sheetTop - other.timeBoard.minY))
            return sizes && offsets && (!onScreen || close(timeBoard.minY, other.timeBoard.minY))
        }
    }

    @MainActor private func shape() -> Shape {
        Shape(timeBoard: timeBoard().frame, changeBoard: changeBoard().frame,
              sheetTop: app.staticTexts["live.table.heading"].frame.minY)
    }

    /// Steps through the whole match from block 1 (the screen open, nothing done yet) and checks at every block, and
    /// after the end, that the shape is the one block 1 had; the stat sheet only while the match runs (after the end the
    /// minutes at a glance and Op het veld go). Screenshots of the four states: a block with a time, the end of a
    /// quarter, the last block and after the end. With `readWords`, the board's text is read from a picture of it: the
    /// label row "Wissel op" in every state, and the words whole, not cut.
    @MainActor private func assertOneShapeThroughTheMatch(_ name: String, onScreen: Bool, readWords: Bool) throws {
        XCTAssertTrue(timeBoard().appears(timeout: 5))
        XCTAssertTrue(changeBoard().appears(timeout: 5))
        XCTAssertTrue(app.staticTexts["live.table.heading"].appears(timeout: 5))
        XCTAssertFalse(messageLine().exists, "nothing done yet: no confirmation")
        XCTAssertEqual(subTime(), "Wissel op 6:40")
        let first = shape()
        if readWords { try assertSlot(reads: nil, "block 1") }
        save("\(name)-steady-time")

        for block in 2...12 {
            tapWissel(expecting: "Blok \(block) van 12")
            let expected = block == 12 ? "Laatste blok"
                : ["Wissel op 6:40", "Wissel op 3:20", "Einde kwart"][(block - 1) % 3]
            XCTAssertEqual(subTime(), expected, "block \(block)")
            assertShape(first, onScreen: onScreen, sheet: true, "block \(block), \(expected)")
            if block == 2 {
                let wanted = "Wissel gedaan: blok 2."
                XCTAssertTrue(message(startingWith: wanted)?.hasPrefix(wanted) == true, message() ?? "no message")
            }
            if block == 3 {
                if readWords { try assertSlot(reads: "Einde kwart", "block 3") }
                save("\(name)-steady-end-of-quarter")
            }
            if block == 12 {
                if readWords { try assertSlot(reads: "Laatste blok", "block 12") }
                save("\(name)-steady-last-block")
            }
        }

        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        XCTAssertTrue(waitUntil { self.app.staticTexts["live.subTime"].label == "Einde match" },
                      "the board says the match has ended")
        assertShape(first, onScreen: onScreen, sheet: false, "after the end")
        if readWords { try assertSlot(reads: "Einde match", "after the end") }
        save("\(name)-steady-end")
    }

    /// Waits for the layout to settle after a tap, then checks the shape against `expected`.
    @MainActor private func assertShape(_ expected: Shape, onScreen: Bool, sheet: Bool, _ context: String) {
        if waitUntil(timeout: 3, { self.shape().matches(expected, onScreen: onScreen, sheet: sheet) }) { return }
        let now = shape()
        XCTFail("\(context): the screen changed shape. Time board \(now.timeBoard) (was \(expected.timeBoard)), "
                + "substitution board \(now.changeBoard) (was \(expected.changeBoard)), "
                + "stat sheet top \(now.sheetTop) (was \(expected.sheetTop)); rows on the board: "
                + (elements("live.off.") + elements("live.on.")).map { "\($0.label) \($0.frame)" }.joined(separator: ", "))
    }

    /// The time board's first part, read from a picture of it: "WISSEL OP" over the time, or over `words` whole (not
    /// cut, nothing missing or added).
    @MainActor private func assertSlot(reads words: String?, _ context: String) throws {
        let slot = app.staticTexts["live.subTime"]
        // At the larger text sizes the confirmation scrolls the page, so the board may sit under the navigation bar or
        // above the screen: back to the top first.
        let bar = app.navigationBars.firstMatch
        for _ in 0..<8 where !slot.isHittable || timeBoard().frame.minY < bar.frame.maxY {
            app.swipeDown(velocity: .slow)
        }
        XCTAssertGreaterThanOrEqual(timeBoard().frame.minY, bar.frame.maxY, "\(context): the board is in view")
        let read = try readText(slot)
        let letters = { (text: String) in text.lowercased().filter(\.isLetter) }
        XCTAssertFalse(read.contains("…") || read.contains("..."), "\(context): the board is cut: \(read)")
        if let words {
            XCTAssertEqual(letters(read), "wisselop" + letters(words), "\(context): the board shows \"\(read)\"")
        } else {
            XCTAssertTrue(letters(read).hasPrefix("wisselop"), "\(context): the board shows \"\(read)\"")
        }
    }

    @MainActor private func waitUntil(timeout: TimeInterval = 5, _ condition: @escaping () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < end
        return condition()
    }

    // MARK: - A running match and a new Start

    /// Setup leads back to a running match and asks before a new Start replaces it (#102, #303). Back from block 5 opens
    /// setup, with Match still selected and Terug naar de match back to block 5. Another basisvijf prepared on setup
    /// leaves the running match as it was; Annuleren keeps block 5; Nieuwe match starts block 1 with the new basisvijf.
    /// The screen is kept awake on the live screen only: off on setup and on Spelers, on again on the way back.
    @MainActor
    func testSetupLeadsBackToARunningMatchAndAsksBeforeANewStartReplacesIt() throws {
        try plantRoster(8)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        for block in 2...5 { tapWissel(expecting: "Blok \(block) van 12") }
        let court = labels("live.court.")
        XCTAssertEqual(court.count, 5)

        goBackToSetup()
        XCTAssertTrue(app.tabButton("Match").isSelected, "Match stays selected on setup")
        XCTAssertTrue(waitFor(awakeProbe(), value: "off"), "the screen may dim on setup")
        tapReveal(app.buttons["setup.backToMatch"])
        XCTAssertTrue(app.staticTexts["Blok 5 van 12"].appears(timeout: 5))
        XCTAssertEqual(labels("live.court."), court)
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"))

        // Spelers and back through Match: off on Spelers, on again on the match.
        app.openTab("Spelers")
        XCTAssertTrue(waitFor(awakeProbe(), value: "off"), "the screen may dim on Spelers")
        returnToMatch(expecting: "Blok 5 van 12")
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"), "the screen stays on again back on the match")

        // Another basisvijf prepared on setup leaves the running match as it was.
        goBackToSetup()
        let four = app.buttons["setup.starter.4"], twelve = app.buttons["setup.starter.12"]
        tapReveal(four)
        let cancel = app.buttons["setup.replace.cancel"]
        XCTAssertTrue(cancel.appearsAndStill(timeout: 5), "a jersey asks who comes in")
        cancel.tap()
        XCTAssertTrue(cancel.waitUntilGone())
        XCTAssertTrue(four.exists && !twelve.exists, "Annuleren keeps the prepared basisvijf")
        tapReveal(four)
        XCTAssertTrue(app.buttons["setup.replace.12"].appearsAndStill(timeout: 5))
        app.buttons["setup.replace.12"].tap()
        XCTAssertTrue(twelve.appears(timeout: 5), "#12 is in the prepared basisvijf")
        XCTAssertTrue(four.waitUntilGone(), "in the place of #4")
        tapReveal(app.buttons["setup.backToMatch"])
        XCTAssertTrue(app.staticTexts["Blok 5 van 12"].appears(timeout: 5), "preparing a basisvijf keeps the match")
        XCTAssertEqual(labels("live.court."), court, "the same players on court")

        goBackToSetup()
        tapReveal(app.buttons["setup.start"])
        let alert = app.alerts["De lopende match stoppen en een nieuwe beginnen?"]
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["Annuleren"].tap()
        tapReveal(app.buttons["setup.backToMatch"])
        XCTAssertTrue(app.staticTexts["Blok 5 van 12"].appears(timeout: 5), "Annuleren keeps the match at block 5")
        XCTAssertEqual(labels("live.court."), court)

        goBackToSetup()
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(alert.appears(timeout: 5))
        alert.buttons["Nieuwe match"].tap()
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5), "a new match at block 1")
        XCTAssertFalse(app.buttons["live.undo"].isEnabled)
        XCTAssertEqual(Set(labels("live.court.").map(number)), ["7", "8", "10", "11", "12"],
                       "the new match starts with the prepared basisvijf")
        XCTAssertTrue(app.tabButton("Match").isSelected)
    }

    /// Back from the live screen opens setup with Terug naar de match also when the roster has fewer than five players
    /// (#303): two players removed on Spelers mid-match, setup asks for more players and still leads back to the same
    /// block, with the same players on court (the match keeps its own players).
    @MainActor
    func testBackOpensSetupWithTerugNaarDeMatchAlsoWithFewerThanFivePlayers() throws {
        try plantRoster(6)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        for block in 2...3 { tapWissel(expecting: "Blok \(block) van 12") }
        let court = labels("live.court.")

        app.openTab("Spelers")
        for (number, name) in [("12", "Anna"), ("4", "Lotte")] {
            tapReveal(app.buttons["spelers.remove.\(number)"])
            let alert = app.alerts["#\(number) \(name) verwijderen?"]
            XCTAssertTrue(alert.appears(timeout: 5))
            alert.buttons["Verwijder"].tap()
            XCTAssertTrue(app.descendants(matching: .any)["spelers.player.\(number)"].waitUntilGone(), "#\(number) removed")
        }
        // Four players are left: the way back to the running match stays open (#304).
        app.tapMatchShortcut("Terug naar de match · Blok 3")
        XCTAssertTrue(showsBlock("Blok 3 van 12"), "Spelers' own action leads back to the block")
        XCTAssertEqual(labels("live.court."), court, "the match keeps its players")
        app.openTab("Spelers")
        returnToMatch(expecting: "Blok 3 van 12")
        XCTAssertEqual(labels("live.court."), court, "the match keeps its players")

        goBackToSetup()
        XCTAssertTrue(app.staticTexts["setup.tooFew"].appears(timeout: 5), "setup asks for more players")
        let back = app.buttons["setup.backToMatch"]
        XCTAssertTrue(back.appears(timeout: 5), "Terug naar de match is there with four players")
        XCTAssertTrue(back.isHittable, "Terug naar de match can be tapped")
        save("fewer-than-five-setup")
        back.tap()
        XCTAssertTrue(app.staticTexts["Blok 3 van 12"].appears(timeout: 5), "back to the same block")
        XCTAssertEqual(labels("live.court."), court)
    }

    /// Spelers' own way back to the running match (#304): the action names the block, under the note that changes count
    /// from the next match. It opens the same play directly: from Spelers, after a change of a player's name, and after
    /// Back to setup, where the Match tab would show setup. The block in its words follows the match.
    @MainActor
    func testSpelersLeadsStraightBackToTheRunningBlock() throws {
        try plantRoster(8)
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        for block in 2...5 { tapWissel(expecting: "Blok \(block) van 12") }
        let court = labels("live.court.")
        XCTAssertEqual(court.count, 5)

        app.openTab("Spelers")
        let note = app.staticTexts["spelers.runningNote"]
        XCTAssertTrue(note.appears(timeout: 5), "the note about changes")
        XCTAssertEqual(note.label, "Wijzigingen gelden vanaf de volgende match.")
        save("spelers-running")
        app.tapMatchShortcut("Terug naar de match · Blok 5")
        XCTAssertTrue(showsBlock("Blok 5 van 12"), "straight back to block 5")
        XCTAssertEqual(labels("live.court."), court)

        // After a changed name, and through setup.
        goBackToSetup()
        app.openTab("Spelers")
        tapReveal(app.buttons["spelers.edit.4"])
        let field = app.textFields["spelers.sheet.name"]
        XCTAssertTrue(field.appearsAndStill(timeout: 5))
        replaceText(field, with: "Lotje")
        app.buttons["spelers.sheet.save"].tap()
        XCTAssertTrue(field.waitUntilGone(), "Bewaren closes the sheet")
        app.tapMatchShortcut("Terug naar de match · Blok 5")
        XCTAssertTrue(showsBlock("Blok 5 van 12"), "straight to block 5, not to setup")
        XCTAssertEqual(labels("live.court."), court, "the match keeps its own names")
        XCTAssertTrue(waitFor(awakeProbe(), value: "on"), "the screen stays on again back on the match")

        // The tab on its own still shows what Match showed last: here setup.
        goBackToSetup()
        app.openTab("Spelers")
        app.openTab("Match")
        XCTAssertTrue(app.buttons["setup.backToMatch"].appears(timeout: 5), "the Match tab shows setup, as it was")

        app.openTab("Spelers")
        app.tapMatchShortcut("Terug naar de match · Blok 5")
        tapWissel(expecting: "Blok 6 van 12")
        app.openTab("Spelers")
        app.expectMatchShortcut("Terug naar de match · Blok 6")
    }

    /// Back to the running match through the Match tab, from Spelers: the live screen at `title` (#303).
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

    /// "#10 Noor" → "10".
    private func number(_ label: String) -> String { String(label.dropFirst().prefix { $0 != " " }) }

    // MARK: - Turning mid-match (#256)

    /// Turning the phone to the wide layout and back, mid-match, leaves the app idle: the next action after every turn
    /// goes ahead within seconds. On the setup before #253 about one turn in six left a UIView animation open on a freed
    /// layer, and every later action then waited XCTest's whole 60 s idle limit (WideLayoutUITests
    /// `testTurningToTheWideLayoutAndBackLeavesTheAppIdle`). The live screen keeps one scroll view for all its layouts.
    @MainActor
    func testTurningTheLiveScreenToTheWideLayoutAndBackLeavesTheAppIdle() throws {
        try plantRoster(12)
        app.launchEnvironment["VERVANGING_WIDE_LAYOUT_MIN"] = "500x0"
        try startMatch(basisvijf: ["4", "7", "8", "10", "11"])
        for block in 2...3 { tapWissel(expecting: "Blok \(block) van 12") }
        let window = app.windows.firstMatch
        // Known before turning, from the window's size (#263): a turn that fails anywhere else fails the test.
        try XCTSkipIf(app.isDuoOuterScreen, "the Duo's outer screen does not turn to landscape in the simulator")
        for turn in 1...20 {
            XCUIDevice.shared.orientation = .landscapeLeft
            guard waitUntil({ window.frame.width > window.frame.height }) else {
                return XCTFail("turn \(turn): the window did not turn to landscape: \(window.frame)")
            }
            XCTAssertTrue(waitUntil { self.isWideLive() }, "turn \(turn): the minutes table sits beside the court")
            assertNextActionIsNotHeldUp("turn \(turn) to the wide layout")
            XCUIDevice.shared.orientation = .portrait
            XCTAssertTrue(waitUntil { window.frame.height > window.frame.width }, "turn \(turn): upright")
            XCTAssertTrue(waitUntil { !self.isWideLive() }, "turn \(turn): back to the phone layout")
            assertNextActionIsNotHeldUp("turn \(turn) back to the phone layout")
        }
        // The match goes on after the turns.
        tapWissel(expecting: "Blok 4 van 12")
    }

    /// Times one harmless action (a press on the navigation bar, which XCTest only sends once the app is idle): with an
    /// animation that never ends it takes XCTest's whole 60 s idle limit, otherwise a second or two.
    @MainActor private func assertNextActionIsNotHeldUp(_ context: String) {
        let bar = app.navigationBars.firstMatch
        XCTAssertTrue(bar.appears(timeout: 5), "\(context): the navigation bar")
        let started = Date()
        bar.press(forDuration: 0.05)
        let took = Date().timeIntervalSince(started)
        print("turn timing: \(context): \(String(format: "%.2f", took)) s")
        XCTAssertLessThan(took, 30, "\(context): the next action waited \(Int(took)) s for the app to go idle")
    }

    /// The wide layout (either way round): the first player's row of the minutes table sits beside who is on court.
    @MainActor private func isWideLive() -> Bool {
        let row = tableRow(numbers[0])
        guard row.exists, let court = elements("live.court.").first else { return false }
        return row.frame.minX >= court.frame.maxX - 1
    }

    // MARK: - The accessibility pass (#180)

    @MainActor
    func testTheEditSheetShowsItsWholeTitleFromLargeThroughXXXL() throws {
        try plantRoster(1)
        for size in ["L", "XL", "XXL", "XXXL"] {
            app.launchArguments = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategory" + size]
            app.launch()
            app.waitUntilOnScreen()
            tapReveal(app.buttons["spelers.edit.4"])
            try assertWholeTitle("Speler wijzigen", bar: sheetBar(holding: "spelers.sheet.save"),
                                 heading: app.staticTexts["spelers.sheet.title"], expectHeading: size != "L",
                                 "the edit sheet at \(size)")
            save("spelers-edit-\(size)")
            app.terminate()
        }
    }

    /// The accessibility label remains complete even when the row cuts the name. Check the rendered text too.
    @MainActor
    func testAtXXXLTheRosterShowsTheWholeLongName() throws {
        try plantRoster(2, names: ["Mohammed-Abderrahman", "Gwendolyn Wouterssen"])
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
        app.launch()
        app.waitUntilOnScreen()
        for (number, name) in [("4", "Mohammed-Abderrahman"), ("7", "Gwendolyn Wouterssen")] {
            let row = app.descendants(matching: .any)["spelers.player." + number]
            reveal(row)
            row.waitUntilStill()
            let text = try readText(row)
            save("roster-xxxl-" + number)
            XCTAssertTrue(text.lowercased().filter(\.isLetter).contains(name.lowercased().filter(\.isLetter)),
                          "Expected the full name \(name), read \(text)")
        }
    }

    /// VoiceOver labels for the drawn parts (#180, plan decision #49), in Dutch with today's terms: each "B" key and
    /// each LED-strip row of the plan on setup; on the live board the time board's sentence, the LED strip, the Eruit
    /// and Erin headings and each of their rows. After every action VoiceOver is asked to read the line under it (the
    /// debug probe of `Announcer`), after the last Wissel "Einde match". And no two per-player buttons share a name, the
    /// web app's gap in #205: Wijzig and Verwijder on Spelers, the "B" keys, and the rows' menus on the live screen
    /// each name their player.
    @MainActor
    func testVoiceOverReadsTheDrawnPartsInDutchAndTheLineAfterEveryAction() throws {
        try plantRoster(12)
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        let roster = Array(zip(numbers.prefix(12), names.prefix(12)))

        // Spelers: Wijzig and Verwijder name their player.
        for (number, name) in roster {
            let edit = app.buttons["spelers.edit.\(number)"]
            reveal(edit)
            XCTAssertEqual(edit.label, "Wijzig #\(number) \(name)")
            XCTAssertEqual(app.buttons["spelers.remove.\(number)"].label, "Verwijder #\(number) \(name)")
        }

        // Setup: the "B" keys, then the plan's rows.
        app.openTab("Match")
        app.openAttendance()
        for (number, name) in roster {
            let key = app.buttons["setup.basis.\(number)"]
            app.revealInAttendance(key)
            XCTAssertEqual(key.label, "Basis #\(number) \(name)")
        }
        for number in numbers.prefix(5) {
            let key = app.buttons["setup.basis.\(number)"]
            app.toggleInAttendance(key)
            XCTAssertTrue(waitUntil { key.isSelected }, "B for #\(number) is on")
        }
        app.closeAttendance()
        for (number, name) in roster.prefix(5) {
            XCTAssertEqual(app.buttons["setup.starter.\(number)"].label, "#\(number) \(name)", "the jersey names its player")
        }
        for (number, name) in roster {
            let row = app.buttons["setup.row.\(number)"]
            reveal(row)
            XCTAssertEqual(row.label, "#\(number) \(name)")
            assertPlanRowValue(row)
        }
        // The pick and the swap are each read out.
        let posts = announcementCount()
        let swapped = app.staticTexts["setup.message"]
        tapReveal(app.buttons["setup.row.\(numbers[5])"])
        reveal(swapped)
        XCTAssertTrue(waitUntil { swapped.exists && swapped.label.hasSuffix("om mee te ruilen.") }, "the first row is picked")
        assertAnnounced(swapped.label, after: posts, "the pick")
        tapReveal(app.buttons["setup.row.\(numbers[6])"])
        reveal(swapped)
        XCTAssertTrue(waitUntil { swapped.exists && swapped.label.hasSuffix("geruild.") }, "the two rows swapped")
        assertAnnounced(swapped.label, after: posts + 1, "the swap")

        // The live board.
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertEqual(subTime(), "Wissel op 6:40")
        let strip = app.descendants(matching: .any)["live.ledStrip"]
        XCTAssertTrue(strip.appears(timeout: 5), "the LED strip is an element for VoiceOver")
        XCTAssertEqual(strip.label, "Blokken")
        XCTAssertEqual(strip.value as? String, "blok 1 van 12, kwart 1")
        XCTAssertTrue(timeBoard().frame.contains(strip.frame), "the strip is on the time board")
        let board = changeBoard().frame
        for heading in ["Eruit", "Erin"] {
            let text = changeBoard().descendants(matching: .any).matching(NSPredicate(format: "label == %@", heading))
                .firstMatch
            XCTAssertTrue(text.exists && board.contains(text.frame), "\(heading) is read on the substitution board")
        }
        let rowLabels = Set(roster.map { "#\($0.0) \($0.1)" })
        let changeRows = elements("live.off.") + elements("live.on.")
        XCTAssertFalse(changeRows.isEmpty)
        for row in changeRows { XCTAssertTrue(rowLabels.contains(row.label), "\(row.identifier) reads \(row.label)") }
        // Each row's menu names its player; none shares a name.
        for (number, name) in roster {
            let menu = app.buttons["live.menu.\(number)"]
            reveal(menu)
            XCTAssertEqual(menu.label, "Uit: #\(number) \(name)")
        }

        // After each action the line under it is read out.
        var count = announcementCount()
        tapWissel(expecting: "Blok 2 van 12")
        let line = try XCTUnwrap(message(startingWith: "Wissel gedaan: blok 2."))
        assertAnnounced(line, after: count, "Wissel")
        XCTAssertTrue(waitFor(strip, value: "blok 2 van 12, kwart 1"))
        tapWissel(expecting: "Blok 3 van 12")
        tapWissel(expecting: "Blok 4 van 12")
        XCTAssertTrue(waitFor(strip, value: "blok 4 van 12, kwart 2"), "a new quarter: \(strip.value ?? "")")

        count = announcementCount()
        tapReveal(app.buttons["live.undo"])
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        assertAnnounced("Ongedaan gemaakt.", after: count, "Ongedaan maken")

        let starter = try XCTUnwrap(elements("live.court.").first?.label)
        let number = String(starter.dropFirst().prefix { $0 != " " })
        count = announcementCount()
        tapReveal(app.buttons["live.menu.\(number)"])
        let uit = app.buttons["live.uit.\(number)"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5))
        uit.tap()
        XCTAssertTrue(waitUntil { self.app.buttons["live.menu.\(number)"].label.hasPrefix("Terug:") }, "\(starter) uit")
        let uitLine = try XCTUnwrap(message())
        assertAnnounced(uitLine, after: count, "Uit")

        for block in 4...12 { tapWissel(expecting: "Blok \(block) van 12") }
        count = announcementCount()
        tapWissel(expecting: "Einde match")
        assertAnnounced("Einde match", after: count, "the last Wissel")
        XCTAssertTrue(app.buttons["live.newMatch"].appears(timeout: 5))
        XCTAssertFalse(app.buttons["live.wissel"].exists)
    }

    /// A plan row's value: the blocks the player plays and the planned minutes, "5 blokken: 1, 2, 5, 6, 9 · 16:40",
    /// with as many blocks listed as counted and the minutes 3:20 a block (the equal schema).
    @MainActor private func assertPlanRowValue(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        let value = row.value as? String ?? ""
        let parts = value.components(separatedBy: " · ")
        let head = parts.first?.components(separatedBy: " blokken: ") ?? []
        guard parts.count == 2, head.count == 2, let count = Int(head[0]) else {
            return XCTFail("\(row.identifier) reads \"\(value)\"", file: file, line: line)
        }
        let blocks = head[1].components(separatedBy: ", ").compactMap { Int($0) }
        XCTAssertEqual(blocks.count, count, "\(row.identifier): \(value)", file: file, line: line)
        XCTAssertTrue(blocks.allSatisfy { (1...12).contains($0) }, "\(row.identifier): \(value)", file: file, line: line)
        let seconds = count * 200
        XCTAssertEqual(parts[1], "\(seconds / 60):\(String(format: "%02d", seconds % 60))", "\(row.identifier): \(value)",
                       file: file, line: line)
    }

    /// The probe of what VoiceOver was last asked to read: "3: Wissel gedaan: blok 2. …" (debug builds only).
    @MainActor private func announcementProbe() -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "debug.announcement").firstMatch
    }

    @MainActor private func announcementCount() -> Int {
        let probe = announcementProbe()
        guard probe.appears(timeout: 5), let value = probe.value as? String else { return -1 }
        return Int(value.prefix { $0 != ":" }) ?? -1
    }

    /// Exactly one more post than `before`, and it is `text`.
    @MainActor private func assertAnnounced(_ text: String, after before: Int, _ context: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        let expected = "\(before + 1): \(text)"
        XCTAssertTrue(waitFor(announcementProbe(), value: expected),
                      "\(context): VoiceOver reads \"\(text)\"; the probe has \(announcementProbe().value ?? "nothing")",
                      file: file, line: line)
    }

    /// Every screen of the app with its actions done once, and screenshots of each (#180): Spelers (Toevoegen, Bewaren in
    /// the edit sheet, Verwijder with its question), setup (present off and on, the basisvijf, Ander plan, a swap, Start),
    /// the live screen (In the zone, Op de bank, Extra minuten, Wissel, Uit and Terug in a row's menu, Ongedaan maken,
    /// the whole match) and Nieuwe match. At Accessibility L by default, so the Swift check holds that these actions can
    /// still be done at that size. The accessibility pass runs
    /// it again with other settings, given to the test runner on the xcodebuild command line:
    /// - `TEST_RUNNER_VERVANGING_A11Y_PASS`: the screenshots' name prefix (default `ax-l`);
    /// - `TEST_RUNNER_VERVANGING_A11Y_SIZE`: a content size category (`UICTContentSizeCategoryAccessibilityL` by
    ///   default), or `default` for the simulator's own size;
    /// - `TEST_RUNNER_VERVANGING_APPEARANCE=dark` for dark mode;
    /// - `TEST_RUNNER_VERVANGING_A11Y_EXPECT`: the settings the simulator was given (`contrast`, `transparency`,
    ///   `motion`, comma-separated): the test fails unless the live screen sees exactly those on, so a screenshot never
    ///   claims a setting that was not on;
    /// - `TEST_RUNNER_VERVANGING_A11Y_CANVAS`: `upright` or `turned`, for the setup and the live screen in the inner
    ///   screen's debug canvas (Spelers has no canvas), with `TEST_RUNNER_VERVANGING_CANVAS_SHOTS` for its full-size
    ///   pictures;
    /// - `TEST_RUNNER_VERVANGING_SHOTS`: a folder on the Mac for the screenshots.
    @MainActor
    func testEveryScreenAndActionWorksWithTheAccessibilitySettings() throws {
        let environment = ProcessInfo.processInfo.environment
        let pass = environment["VERVANGING_A11Y_PASS"] ?? "ax-l"
        let size = environment["VERVANGING_A11Y_SIZE"] ?? "UICTContentSizeCategoryAccessibilityL"
        if size != "default" { app.launchArguments += ["-UIPreferredContentSizeCategoryName", size] }
        if environment["VERVANGING_APPEARANCE"] == "dark" { XCUIDevice.shared.appearance = .dark }
        // Checked only when the pass names its settings: the Swift check runs on whatever the simulator has.
        let expected = environment["VERVANGING_A11Y_EXPECT"].map { Set($0.split(separator: ",").map(String.init)) }
        var roster = Array(names.prefix(12))
        // One long name, to see where the name gives way (#152).
        roster[6] = "Anne-Sophie Vermeulen"
        try plantRoster(12, names: roster)
        if let canvas = environment["VERVANGING_A11Y_CANVAS"], !canvas.isEmpty {
            return try canvasPass(pass, turned: canvas == "turned", expected: expected)
        }

        let accessible = size.hasPrefix("UICTContentSizeCategoryAccessibility")

        // Spelers: a player added with Toevoegen, her name changed with Bewaren, and removed after the question, each
        // checked in her row (review of PR #268). The planted twelve are as they were afterwards.
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        app.waitUntilOnScreen()
        save("\(pass)-1-spelers")
        let add = app.buttons["spelers.add"]
        XCTAssertTrue(add.appears(timeout: 5))
        add.tap()
        let done = app.buttons["spelers.addSheet.done"]
        XCTAssertTrue(done.appears(timeout: 5), "the add sheet opens")
        try assertWholeTitle("Spelers toevoegen", bar: sheetBar(holding: "spelers.addSheet.done"), "the add sheet")
        replaceText(app.textFields["spelers.name"], with: "Kato")
        replaceText(app.textFields["spelers.number"], with: "50")
        save("\(pass)-2-spelers-add")
        // Toevoegen above the number pad (the form's own button can sit under the keyboard on a short screen).
        let keyboardAdd = app.buttons["spelers.keyboardSubmit"]
        if keyboardAdd.appears(timeout: 2), keyboardAdd.isHittable { keyboardAdd.tap() } else {
            app.buttons["spelers.submit"].tap()
        }
        XCTAssertTrue(waitUntil { (self.app.textFields["spelers.name"].value as? String) == "Voornaam" },
                      "Toevoegen added the player and emptied the form")
        done.tap()
        XCTAssertTrue(waitUntil { !done.exists }, "the add sheet closes")
        let added = app.descendants(matching: .any)["spelers.player.50"]
        reveal(added)
        XCTAssertEqual(added.label, "#50 Kato", "the new player's row")

        tapReveal(app.buttons["spelers.edit.50"])
        let saveEdit = app.buttons["spelers.sheet.save"]
        XCTAssertTrue(saveEdit.appears(timeout: 5), "the edit sheet opens")
        let category = size == "default" ? UIApplication.shared.preferredContentSizeCategory : UIContentSizeCategory(rawValue: size)
        try assertWholeTitle("Speler wijzigen", bar: sheetBar(holding: "spelers.sheet.save"),
                             heading: app.staticTexts["spelers.sheet.title"], expectHeading: category >= .extraLarge,
                             "the edit sheet")
        replaceText(app.textFields["spelers.sheet.name"], with: "Kaat")
        save("\(pass)-3-spelers-edit")
        saveEdit.tap()
        XCTAssertTrue(waitUntil { !saveEdit.exists }, "Bewaren closes the edit sheet")
        XCTAssertTrue(waitUntil { added.exists && added.label == "#50 Kaat" }, "the row has the new name: \(added.label)")

        tapReveal(app.buttons["spelers.remove.50"])
        let question = app.alerts["#50 Kaat verwijderen?"]
        XCTAssertTrue(question.appears(timeout: 5), "Verwijder asks first")
        save("\(pass)-3b-spelers-remove")
        question.buttons["Verwijder"].tap()
        XCTAssertTrue(waitUntil { !added.exists }, "the player is removed")
        // The list is lazy: the first row is brought back into view before it is read.
        let first = app.descendants(matching: .any)["spelers.player.\(numbers[0])"]
        reveal(first)
        XCTAssertEqual(first.label, "#\(numbers[0]) \(roster[0])", "the others stay")

        // Setup: present off and on, the basisvijf, a swap, Start.
        app.openTab("Match")
        save("\(pass)-4-setup")
        let present = app.buttons["setup.present.\(numbers[11])"]
        app.openAttendance()
        save("\(pass)-4b-setup-attendance")
        app.toggleInAttendance(present)
        XCTAssertTrue(waitUntil { (present.value as? String) == "afwezig" }, "#\(numbers[11]) absent")
        app.toggleInAttendance(present)
        XCTAssertTrue(waitUntil { (present.value as? String) == "aanwezig" }, "#\(numbers[11]) present again")
        app.closeAttendance()
        app.tapBasis(Array(numbers.prefix(5)))
        let row = app.buttons["setup.row.\(numbers[5])"]
        reveal(row)
        if accessible { assertBlockNumbersApart(pass) }
        save("\(pass)-5-setup-plan")
        // Ander plan with a row picked: the plan is made again, which lets go of the pick and clears its line. (A debug
        // build takes every seed from VERVANGING_SEED, so here the new plan comes out the same as the old one; run 6
        // of PR #268 failed on comparing the two.)
        let swapped = app.staticTexts["setup.message"]
        row.tap()
        XCTAssertTrue(waitUntil { row.isSelected }, "the row is picked")
        tapReveal(app.buttons["setup.anotherPlan"])
        reveal(row)
        XCTAssertTrue(waitUntil { !row.isSelected }, "Ander plan lets go of the picked row")
        XCTAssertFalse(swapped.exists, "Ander plan clears the line under the pick: \(swapped.exists ? swapped.label : "")")
        row.tap()
        // The message sits above the plan in the lazy list: brought into view before it is read.
        reveal(swapped)
        XCTAssertTrue(waitUntil { swapped.exists && swapped.label.hasSuffix("om mee te ruilen.") }, "the first row is picked")
        tapReveal(app.buttons["setup.row.\(numbers[6])"])
        reveal(swapped)
        XCTAssertTrue(waitUntil { swapped.exists && swapped.label.hasSuffix("geruild.") }, "the two rows swapped")
        save("\(pass)-6-setup-swapped")
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))

        // The live screen.
        assertSettings(expected)
        save("\(pass)-7-live")
        let keep = try XCTUnwrap(elements("live.off.").first?.label)
        let zone = app.buttons["live.zone.keep"]
        tapReveal(zone)
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", keep, "live.zone.keep"))
            .firstMatch
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(keep) in the In the zone menu")
        item.tap()
        let note = app.descendants(matching: .any)["live.zone.note"]
        XCTAssertTrue(note.appears(timeout: 5), "In the zone chosen")
        // Op de bank: another player of the change stays on the bench, where the change has one.
        let bench = app.buttons["live.zone.bench"]
        reveal(bench)
        // Read before the menu opens, while the menu button itself is in reach.
        let current = bench.value as? String ?? ""
        bench.tap()
        // The menu's items: "#14 Hanne"; the screen's other buttons with a player's label carry a `live.` identifier.
        let others = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '#' AND label != %@ AND NOT (identifier BEGINSWITH 'live.')",
                                                      current))
        if others.firstMatch.appears(timeout: 2) {
            let other = others.firstMatch.label
            others.firstMatch.tap()
            XCTAssertTrue(waitUntil { note.label.contains("\(other) blijft op de bank") }, "Op de bank: \(note.label)")
        } else {
            // One player comes on: the menu lists only the one chosen.
            print("Op de bank: \(current) is the only player coming on; the menu was opened, nothing else to choose")
            let only = app.buttons.matching(NSPredicate(format: "label == %@ AND NOT (identifier BEGINSWITH 'live.')", current))
                .firstMatch
            if only.exists { only.tap() }
        }
        // Extra minuten on.
        let extra = app.switches["live.zone.extra"]
        reveal(extra)
        extra.switches.firstMatch.tap()
        XCTAssertTrue(waitFor(extra, value: "1"), "Extra minuten on")
        XCTAssertTrue(waitUntil { note.label.contains("extra blok") }, "Extra minuten: \(note.label)")
        reveal(note)
        save("\(pass)-8-live-zone")
        tapWissel(expecting: "Blok 2 van 12")
        save("\(pass)-9-live-wissel")
        let starter = try XCTUnwrap(elements("live.court.").first?.label)
        let number = String(starter.dropFirst().prefix { $0 != " " })
        let menu = app.buttons["live.menu.\(number)"]
        tapReveal(menu)
        let uit = app.buttons["live.uit.\(number)"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5), "the row's menu opens")
        save("\(pass)-10-live-menu")
        uit.tap()
        XCTAssertTrue(waitUntil { menu.label.hasPrefix("Terug:") }, "\(starter) uit")
        reveal(tableRow(number))
        save("\(pass)-11-live-table-uit")
        tapReveal(menu)
        let terug = app.buttons["live.terug.\(number)"]
        XCTAssertTrue(terug.appearsAndStill(timeout: 5))
        terug.tap()
        XCTAssertTrue(waitUntil { self.messageLine().label.contains("terug vanaf het volgende blok") }, "Terug for \(starter)")
        tapReveal(app.buttons["live.undo"])
        XCTAssertEqual(message(becoming: "Ongedaan gemaakt."), "Ongedaan gemaakt.")
        for block in 3...12 { tapWissel(expecting: "Blok \(block) van 12") }
        save("\(pass)-12-live-last-block")
        tapWissel(expecting: "Einde match")
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5))
        save("\(pass)-13-end")
        reveal(tableRow(numbers[11]))
        save("\(pass)-14-end-table")
        tapReveal(app.buttons["live.newMatch"])
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5), "Nieuwe match opens setup")
    }

    /// The live screen sees exactly the settings the pass gave the simulator.
    @MainActor private func assertSettings(_ expected: Set<String>?, file: StaticString = #filePath, line: UInt = #line) {
        guard let expected else { return }
        let probe = app.descendants(matching: .any).matching(identifier: "debug.accessibility").firstMatch
        XCTAssertTrue(probe.appears(timeout: 5), file: file, line: line)
        let wanted = ["contrast", "transparency", "motion"]
            .map { "\($0)=\(expected.contains($0) ? "on" : "off")" }.joined(separator: " ")
        XCTAssertTrue(waitFor(probe, value: wanted), "the settings: \(probe.value ?? "none"), not \(wanted)",
                      file: file, line: line)
        if expected.contains("motion") {
            XCTAssertTrue(waitFor(boardMotionProbe(), value: "swap"), "with Reduce Motion the numbers swap",
                          file: file, line: line)
        }
    }

    /// The setup and the live screen in the inner screen's debug canvas, upright or turned (the turned canvas on a turned
    /// phone; the Duo simulator's outer screen does not turn, #263). The setup opens with a planted basisvijf, so its
    /// plan is there without taps in the scaled canvas. Taps go to the middle of an element's frame: `isHittable` says
    /// no in the scaled canvas window (WideLayoutUITests), so a tap that lands on something else is the failure.
    @MainActor private func canvasPass(_ pass: String, turned: Bool, expected: Set<String>?) throws {
        let setup: [String: Any] = ["version": 1, "useHistory": false, "startingFive": [1, 2, 3, 4, 5]]
        try JSONSerialization.data(withJSONObject: setup).write(to: storageDir.appendingPathComponent("setup.json"))
        app.launchEnvironment["VERVANGING_CANVAS"] = turned ? "951x669@0,0,31,83" : "669x951@50,0,20,0"
        app.launchEnvironment["VERVANGING_CANVAS_SETUP"] = "1"
        if let shots = ProcessInfo.processInfo.environment["VERVANGING_CANVAS_SHOTS"], !shots.isEmpty {
            app.launchEnvironment["VERVANGING_CANVAS_SHOTS"] = "\(shots)/\(pass)"
        }
        app.launch()
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        // Decided before the canvas opens, by name, as in WideLayoutUITests (#263, #265): the Duo's outer screen does
        // not turn, and upright its side column takes part of the canvas, so the canvas does not stand in for the inner
        // screen there (a tap on Wissel missed in this pass's first run). The iPhone 17 Pro runs both.
        try XCTSkipIf(app.isDuoOuterScreen, turned ? "the Duo's outer screen does not turn in the simulator"
                      : "the Duo's outer screen cuts the upright debug canvas with its side column; runs on the iPhone 17 Pro")
        app.openTab("Match")
        let canvas = app.windows["debug.canvas.setup"]
        XCTAssertTrue(canvas.appears(timeout: 10), "the debug canvas shows the setup")
        if turned {
            XCUIDevice.shared.orientation = .landscapeLeft
            let phone = app.windows.matching(NSPredicate(format: "NOT (identifier BEGINSWITH %@)", "debug.canvas"))
                .firstMatch
            XCTAssertTrue(waitUntil { phone.frame.width > phone.frame.height }, "the phone turns")
            XCTAssertTrue(waitUntil { canvas.exists && abs(canvas.frame.height - phone.frame.height) < 2 },
                          "the canvas fills the turned phone's height: \(canvas.frame) in \(phone.frame)")
        }
        XCTAssertTrue(app.buttons["setup.row.\(numbers[0])"].appears(timeout: 5), "the plan is there")
        let size = ProcessInfo.processInfo.environment["VERVANGING_A11Y_SIZE"] ?? "UICTContentSizeCategoryAccessibilityL"
        if size.hasPrefix("UICTContentSizeCategoryAccessibility") { assertBlockNumbersApart(pass) }
        save("\(pass)-1-setup")
        let first = app.buttons["setup.row.\(numbers[0])"], second = app.buttons["setup.row.\(numbers[1])"]
        tapMiddle(first)
        XCTAssertTrue(waitUntil { first.isSelected }, "the first row is picked")
        tapMiddle(second)
        let swapped = app.staticTexts["setup.message"]
        XCTAssertTrue(waitUntil { swapped.exists && swapped.label.hasSuffix("geruild.") }, "the two rows swapped")
        save("\(pass)-2-setup-swapped")
        let start = app.buttons["setup.start"]
        XCTAssertTrue(canvas.frame.insetBy(dx: -0.5, dy: -0.5).contains(start.frame), "Start is in view: \(start.frame)")
        tapMiddle(start)

        let live = app.windows["debug.canvas"]
        XCTAssertTrue(live.appears(timeout: 10), "Start opens the live screen in its canvas")
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        assertSettings(expected)
        save("\(pass)-3-live")
        let wissel = app.buttons["live.wissel"]
        tapMiddle(wissel)
        XCTAssertTrue(app.staticTexts["Blok 2 van 12"].appears(timeout: 5))
        lastWissel = Date()
        save("\(pass)-4-live-wissel")
        let starter = try XCTUnwrap(elements("live.court.").first?.label)
        let number = String(starter.dropFirst().prefix { $0 != " " })
        let menu = app.buttons["live.menu.\(number)"]
        bringIntoCanvas(menu, live)
        tapMiddle(menu)
        let uit = app.buttons["live.uit.\(number)"]
        XCTAssertTrue(uit.appearsAndStill(timeout: 5), "the row's menu opens")
        save("\(pass)-5-live-menu")
        tapMiddle(uit)
        XCTAssertTrue(waitUntil { menu.label.hasPrefix("Terug:") }, "\(starter) uit")
        save("\(pass)-6-live-uit")
        let keep = app.buttons["live.zone.keep"]
        bringIntoCanvas(keep, live)
        tapMiddle(keep)
        let candidate = try XCTUnwrap(elements("live.off.").first?.label)
        let item = app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != %@", candidate, "live.zone.keep"))
            .firstMatch
        XCTAssertTrue(item.appearsAndStill(timeout: 5), "\(candidate) in the In the zone menu")
        tapMiddle(item)
        XCTAssertTrue(app.descendants(matching: .any)["live.zone.note"].appears(timeout: 5), "In the zone chosen")
        save("\(pass)-7-live-zone")
        for block in 3...12 {
            Thread.sleep(forTimeInterval: max(0, 0.7 - Date().timeIntervalSince(lastWissel)))
            tapMiddle(wissel)
            lastWissel = Date()
            XCTAssertTrue(app.staticTexts["Blok \(block) van 12"].appears(timeout: 5), "Blok \(block) van 12")
        }
        save("\(pass)-8-live-last-block")
        Thread.sleep(forTimeInterval: 0.7)
        tapMiddle(wissel)
        XCTAssertTrue(app.staticTexts["Minuten per speler"].appears(timeout: 5), "the end of the match")
        save("\(pass)-9-end")
        let newMatch = app.buttons["live.newMatch"]
        XCTAssertTrue(newMatch.appears(timeout: 5))
        tapMiddle(newMatch)
        XCTAssertTrue(waitUntil(timeout: 10) { !live.exists }, "Nieuwe match closes the live screen")
    }

    /// The plan's twelve block numbers stand apart: between any two neighbours at least a point of space (#180: at
    /// Accessibility L on the inner screen upright their frames met, and "10", "11" and "12" read as "101112").
    @MainActor private func assertBlockNumbersApart(_ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let blocks = (1...12).map { app.staticTexts["setup.block.\($0)"] }
        guard blocks.allSatisfy({ $0.appears(timeout: 5) }) else {
            return XCTFail("\(context): the twelve block numbers", file: file, line: line)
        }
        for (a, b) in zip(blocks, blocks.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.frame.minX - a.frame.maxX, 1,
                                        "\(context): \(a.identifier) and \(b.identifier) touch or overlap: "
                                        + "\(a.frame), \(b.frame)", file: file, line: line)
        }
    }

    /// At AX3 and up the edit sheet pins its actions above the form.
    @MainActor private func sheetBar(holding id: String) -> XCUIElement {
        let pinned = app.descendants(matching: .any)["spelers.sheet.actions"]
        if id == "spelers.sheet.save", pinned.exists { return pinned }
        return app.navigationBars.containing(.button, identifier: id).firstMatch
    }

    /// The sheet's title is shown whole, as read from the screen (Vision's text recognition; the accessibility label is
    /// always whole): in the bar, or, where `expectHeading` (the edit sheet from XL up, #180 and #304), in the
    /// heading over the fields, with no cut text left in the bar. Fails on "Speler w…" and "Speler…", the cuts of the
    /// edit sheet's title in the bar at Accessibility L.
    @MainActor private func assertWholeTitle(_ title: String, bar: XCUIElement, heading: XCUIElement? = nil,
                                             expectHeading: Bool = false, _ context: String,
                                             file: StaticString = #filePath, line: UInt = #line) throws {
        let letters = { (text: String) in text.lowercased().filter(\.isLetter) }
        let isCut = { (text: String) in text.contains("…") || text.contains("...") }
        XCTAssertTrue(bar.appears(timeout: 5), "\(context): the bar", file: file, line: line)
        // A sheet that is still sliding in, or whose title has not faded in, reads as no text at all.
        bar.waitUntilStill()
        var inBar = try readText(bar)
        for _ in 0..<10 where letters(inBar).isEmpty {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
            inBar = try readText(bar)
        }
        XCTAssertFalse(isCut(inBar), "\(context): the bar shows a cut text: \(inBar)", file: file, line: line)
        if expectHeading {
            let heading = try XCTUnwrap(heading, file: file, line: line)
            XCTAssertTrue(heading.appears(timeout: 5), "\(context): the heading", file: file, line: line)
            let read = try readText(heading)
            XCTAssertFalse(isCut(read), "\(context): the heading is cut: \(read)", file: file, line: line)
            XCTAssertEqual(letters(read), letters(title), "\(context): the heading reads \"\(read)\"", file: file,
                           line: line)
        } else {
            XCTAssertTrue(letters(inBar).contains(letters(title)), "\(context): the bar reads \"\(inBar)\", not \"\(title)\"",
                          file: file, line: line)
        }
    }

    /// Replaces a text field's text: taps it and deletes what it holds before typing (a placeholder is not text).
    @MainActor private func replaceText(_ field: XCUIElement, with text: String) {
        XCTAssertTrue(field.appears(timeout: 5), "\(field) is there")
        field.tap()
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
        }
        field.typeText(text)
    }

    /// A tap on the middle of the element's frame, where it is drawn.
    @MainActor private func tapMiddle(_ element: XCUIElement) {
        XCTAssertTrue(element.appears(timeout: 5), "\(element) is there")
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    /// Drags the canvas's page in slow, held steps until the element lies inside the canvas, between its navigation bar
    /// and its Wissel bar (at Accessibility L the wide layout scrolls). At most eight drags.
    @MainActor private func bringIntoCanvas(_ element: XCUIElement, _ canvas: XCUIElement) {
        XCTAssertTrue(element.appears(timeout: 5), "\(element) is there")
        let bar = app.descendants(matching: .any)["live.actions"]
        for _ in 0..<8 {
            let area = canvas.frame
            let top = (app.navigationBars.firstMatch.exists ? app.navigationBars.firstMatch.frame.maxY : area.minY) + 8
            let bottom = (bar.exists ? bar.frame.minY : area.maxY) - 8
            let frame = element.frame
            if frame.minY >= top, frame.maxY <= bottom { return }
            let shift = frame.maxY > bottom ? -min(frame.maxY - bottom + 24, (bottom - top) / 2)
                : min(top - frame.minY + 24, (bottom - top) / 2)
            // 4 pt inside the canvas's leading edge, in the page's side margin, where no control sits.
            let start = app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: area.minX + 4, dy: (top + bottom) / 2 - shift / 2))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: shift)),
                        withVelocity: .slow, thenHoldForDuration: 0.3)
            settle(element)
        }
        XCTFail("could not bring \(element) into the canvas: \(element.frame) in \(canvas.frame)")
    }

    // MARK: - Helpers

    @MainActor private func plantRoster(_ count: Int, names: [String]? = nil) throws {
        let names = names ?? self.names
        let players = (0..<count).map { ["id": $0 + 1, "name": names[$0], "number": numbers[$0]] as [String: Any] }
        let object: [String: Any] = ["version": 1, "nextId": count + 1, "players": players]
        try JSONSerialization.data(withJSONObject: object).write(to: storageDir.appendingPathComponent("roster.json"))
    }

    /// Opens setup, picks the basisvijf in Aanwezig and taps Start: the live screen opens at block 1.
    @MainActor private func startMatch(basisvijf: [String]) throws {
        app.launch()
        XCTAssertTrue(app.navigationBars["Spelers"].appears(timeout: 10))
        XCTAssertTrue(app.tabButton("Match").appears(timeout: 10))
        app.openTab("Match")
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
        app.tapBasis(basisvijf)
        tapReveal(app.buttons["setup.start"])
        XCTAssertTrue(app.staticTexts["Blok 1 van 12"].appears(timeout: 5))
        XCTAssertTrue(wisselButton().appears(timeout: 5))
    }

    /// The back button: in the navigation bar on the iPhone 17 Pro; on the iPhone Duo's outer screen the system shows it
    /// in a side column, outside the navigation bar, as the button `BackButton` without a label (#263).
    @MainActor private func goBackToSetup() {
        let inBar = app.navigationBars.buttons["Match"].firstMatch
        let inColumn = app.buttons["BackButton"].firstMatch
        XCTAssertTrue(waitUntil { inBar.exists || inColumn.exists }, "the back button to setup")
        (inBar.exists ? inBar : inColumn).tap()
        XCTAssertTrue(app.navigationBars["Match"].appears(timeout: 5))
    }

    @MainActor private func wisselButton() -> XCUIElement { app.buttons["live.wissel"] }

    /// After a launch straight onto the live screen: fails unless the app is really on screen
    /// within 10 s, which is when the Wissel button is hittable and sits in the same place on two reads 0.2 s apart
    /// (the live screen's form of `waitUntilOnScreen()`, #254).
    @MainActor private func waitUntilLiveIsOnScreen(file: StaticString = #filePath, line: UInt = #line) {
        let start = Date()
        let end = start.addingTimeInterval(10)
        var last: CGRect?
        repeat {
            let button = wisselButton()
            if button.exists, button.isHittable {
                let frame = button.frame
                if frame == last {
                    let waited = Date().timeIntervalSince(start)
                    if waited > 1 { print("waitUntilLiveIsOnScreen: waited \(String(format: "%.1f", waited)) s") }
                    return
                }
                last = frame
            } else {
                last = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        let button = wisselButton()
        XCTFail("The live screen was not on screen within 10 s of launch: the Wissel button has exists \(button.exists), "
                + "frame \(button.frame), isHittable \(button.exists && button.isHittable)", file: file, line: line)
    }

    /// Taps Wissel (or Einde match) more than 600 ms after the last tap, and waits for the next block's title.
    @MainActor private func tapWissel(expecting title: String) {
        let wait = 0.7 - Date().timeIntervalSince(lastWissel)
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        let button = wisselButton()
        XCTAssertTrue(button.appears(timeout: 5))
        button.tap()
        lastWissel = Date()
        XCTAssertTrue(app.staticTexts[title].appears(timeout: 5), title)
    }

    @MainActor private func subTime() -> String? {
        let text = app.staticTexts["live.subTime"]
        return text.appears(timeout: 5) ? text.label : nil
    }

    @MainActor private func message() -> String? {
        let text = messageLine()
        return text.appears(timeout: 5) ? text.label : nil
    }

    /// The line under the last action: plain text, or a button while the slot cuts it (#244).
    @MainActor private func messageLine() -> XCUIElement { app.descendants(matching: .any)["live.message"] }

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
        let text = messageLine()
        _ = text.waitUntil(predicate)
        return text.exists ? text.label : nil
    }

    /// A cell of the minutes at a glance, scrolled into reach: since #174 the cells sit under the substitution board,
    /// and they are a lazy grid, whose cells are only there while in view.
    @MainActor private func overviewCell(_ number: String) -> XCUIElement {
        let cell = app.descendants(matching: .any)["live.overview.\(number)"]
        reveal(cell)
        return cell
    }

    @MainActor private func tableRow(_ number: String) -> XCUIElement {
        app.descendants(matching: .any)["live.minutes.\(number)"]
    }

    /// A cell's or row's value is "3:20" or "3:20, op het veld".
    @MainActor private func minutes(_ element: XCUIElement) -> String? {
        guard element.appears(timeout: 5), let value = element.value as? String else { return nil }
        return value.split(separator: ",").first.map(String.init)
    }

    @MainActor private func elements(_ prefix: String) -> [XCUIElement] {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
            .allElementsBoundByIndex
    }

    @MainActor private func labels(_ prefix: String) -> [String] {
        XCTAssertTrue(app.staticTexts["live.subTime"].appears(timeout: 5))
        return elements(prefix).map { $0.label }
    }

    @MainActor private func awakeProbe() -> XCUIElement { app.descendants(matching: .any)["debug.screenAwake"] }

    /// How the boards' numbers change, "roll" or "swap" (debug builds only, #174).
    @MainActor private func boardMotionProbe() -> XCUIElement { app.descendants(matching: .any)["debug.boardMotion"] }

    @MainActor private func timeBoard() -> XCUIElement { app.descendants(matching: .any)["live.timeBoard"] }

    @MainActor private func changeBoard() -> XCUIElement { app.descendants(matching: .any)["live.changeBoard"] }

    /// The Wissel bar's own controls, which lie inside the bar by design.
    private let barControls: Set<String> = ["live.undo", "live.wissel", "live.newMatch"]

    /// Whether the element can be tapped where it is: on screen and, on the live screen, wholly above the Wissel bar (a
    /// tap on a row under the bar would land on Wissel; `isHittable` alone counts such a row as reachable). Only the
    /// bar's own controls, found by identifier, are accepted inside the bar; they only need to be hittable. Any other
    /// control also lies below the navigation bar and above the tab bar: a tap under a bar lands on the bar (#237).
    @MainActor private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists, element.isHittable else { return false }
        // The Start bar on setup floats over rows too (#150): a tap there would land on Start. Only its own buttons lie
        // inside it.
        let startBar = app.descendants(matching: .any)["setup.actions"]
        if startBar.exists, !["setup.start", "setup.anotherPlan"].contains(element.identifier),
           element.frame.intersects(startBar.frame) { return false }
        if barControls.contains(element.identifier) { return true }
        let bar = app.descendants(matching: .any)["live.actions"]
        if bar.exists, element.frame.maxY > bar.frame.minY + 1 { return false }
        guard [.button, .switch, .textField].contains(element.elementType) else { return true }
        let navigationBar = app.navigationBars.firstMatch
        if navigationBar.exists, element.frame.minY < navigationBar.frame.maxY { return false }
        return element.frame.maxY <= clearSpace(for: element).bottom + 1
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

    @MainActor private func waitFor(_ element: XCUIElement, value: String) -> Bool {
        element.waitUntil(NSPredicate(format: "value == %@", value))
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

    @MainActor private func waitFor(_ element: XCUIElement, enabled: Bool) -> Bool {
        element.waitUntil(NSPredicate(format: "enabled == %@", NSNumber(value: enabled)))
    }
}
