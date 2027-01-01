import Foundation
import Testing
@testable import Vervanging

/// The Spelers model's number check (#214): a leading zero counts as the same shirt number ("7" = "07"), but "0" and
/// "00" stay two numbers. The web twin is #213; both apps refuse the same inputs with the same message.
@MainActor
struct SpelersModelTests {
    let directory: URL
    let store: RosterStore

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("spelers-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = RosterStore(directory: directory)
    }

    func model(_ players: [(String, String)]) -> SpelersModel {
        var roster = Roster.empty
        for (name, number) in players { roster = roster.adding(name: name, number: number) }
        #expect(store.save(roster))
        return SpelersModel(store: store, history: HistoryStore(directory: directory))
    }

    // MARK: - The rule

    @Test(arguments: [
        ("7", "07", true), ("07", "7", true), ("7", "7", true), ("07", "07", true), ("10", "10", true),
        ("0", "00", false), ("00", "0", false), ("0", "0", true), ("00", "00", true),
        ("7", "70", false), ("1", "10", false), ("01", "10", false), ("0", "07", false), ("00", "7", false),
    ])
    func sameJerseyNumber(a: String, b: String, same: Bool) {
        #expect(RosterStore.sameJerseyNumber(a, b) == same)
    }

    // MARK: - Adding

    @Test func addingZeroSevenWhileSevenIsTakenIsRefused() {
        let model = model([("Gwen", "7")])
        #expect(!model.submit(name: "Lotte", number: "07"))
        #expect(model.message == "Rugnummer 07 is al van Gwen.")
        #expect(model.roster.players.count == 1)
    }

    @Test func addingSevenWhileZeroSevenIsTakenIsRefused() {
        let model = model([("Gwen", "07")])
        #expect(!model.submit(name: "Lotte", number: " 7 "))
        #expect(model.message == "Rugnummer 7 is al van Gwen.")
        #expect(model.roster.players.count == 1)
    }

    @Test func zeroAndDoubleZeroCanBothBeInOneTeam() {
        let model = model([("Gwen", "0")])
        #expect(model.submit(name: "Lotte", number: "00"))
        #expect(model.message.isEmpty)
        #expect(model.roster.players.map(\.number) == ["0", "00"])
        #expect(!model.submit(name: "Mira", number: "0"))
        #expect(model.message == "Rugnummer 0 is al van Gwen.")
    }

    @Test func theNumberLimitsStay() {
        let model = model([])
        for bad in ["", "100", "007", "-1", "7a", "٧"] {
            #expect(!model.submit(name: "Lotte", number: bad), "\(bad)")
            #expect(model.message == "Vul een rugnummer van 0 tot 99 in.")
        }
        #expect(model.submit(name: "Lotte", number: "99"))
    }

    // MARK: - Editing

    @Test func editingToZeroSevenWhileSevenIsTakenIsRefused() {
        let model = model([("Gwen", "7"), ("Lotte", "12")])
        let lotte = model.roster.players[1]
        model.startEditing(lotte)
        #expect(!model.saveEditing(name: "Lotte", number: "07"))
        #expect(model.editMessage == "Rugnummer 07 is al van Gwen.")
        #expect(model.roster.players[1].number == "12")
    }

    @Test func editingToSevenWhileZeroSevenIsTakenIsRefused() {
        let model = model([("Gwen", "07"), ("Lotte", "12")])
        model.startEditing(model.roster.players[1])
        #expect(!model.saveEditing(name: "Lotte", number: "7"))
        #expect(model.editMessage == "Rugnummer 7 is al van Gwen.")
    }

    @Test func aPlayerCanChangeTheirOwnSevenToZeroSeven() {
        let model = model([("Gwen", "7")])
        model.startEditing(model.roster.players[0])
        #expect(model.saveEditing(name: "Gwen", number: "07"))
        #expect(model.roster.players[0].number == "07")
    }

    // MARK: - An older roster with both "7" and "07"

    @Test func anOlderRosterWithSevenAndZeroSevenLoadsUnchanged() throws {
        let json = #"{"version":1,"nextId":3,"players":[{"id":1,"name":"Gwen","number":"7"},"#
            + #"{"id":2,"name":"Lotte","number":"07"}]}"#
        try Data(json.utf8).write(to: store.fileURL)
        let model = SpelersModel(store: store, history: HistoryStore(directory: directory))
        #expect(model.roster.players == [Player(id: 1, name: "Gwen", number: "7"),
                                         Player(id: 2, name: "Lotte", number: "07")])
        #expect(model.roster.nextId == 3)
        #expect(try String(contentsOf: store.fileURL, encoding: .utf8) == json, "loading rewrites nothing")
    }

    @Test func eachOfThemCanStillBeEditedWithoutChangingItsNumber() throws {
        let model = model([("Gwen", "7"), ("Lotte", "12")])
        // Build the older roster by hand: the checks would refuse it now.
        var older = model.roster
        older.players[1].number = "07"
        #expect(store.save(older))
        let reloaded = SpelersModel(store: store, history: HistoryStore(directory: directory))

        reloaded.startEditing(reloaded.roster.players[0])
        #expect(reloaded.saveEditing(name: "Gwenny", number: "7"))
        reloaded.startEditing(reloaded.roster.players[1])
        #expect(reloaded.saveEditing(name: "Lotje", number: " 07 "))
        #expect(reloaded.roster.players.map(\.name) == ["Gwenny", "Lotje"])
        #expect(reloaded.roster.players.map(\.number) == ["7", "07"])

        // Changing to the other one's form of the number is still refused.
        reloaded.startEditing(reloaded.roster.players[1])
        #expect(!reloaded.saveEditing(name: "Lotje", number: "7"))
        #expect(reloaded.editMessage == "Rugnummer 7 is al van Gwenny.")
    }

    @Test func keepingYourNumberStillClashesWithTheExactSameText() throws {
        // A damaged roster with two players on exactly "7": as in the web app, keeping it is refused.
        let json = #"{"version":1,"nextId":3,"players":[{"id":1,"name":"Gwen","number":"7"},"#
            + #"{"id":2,"name":"Lotte","number":"7"}]}"#
        try Data(json.utf8).write(to: store.fileURL)
        let model = SpelersModel(store: store, history: HistoryStore(directory: directory))
        model.startEditing(model.roster.players[1])
        #expect(!model.saveEditing(name: "Lotte", number: "7"))
        #expect(model.editMessage == "Rugnummer 7 is al van Gwen.")
    }

    /// Every pair of valid numbers ("0" to "99", with and without a leading zero) gives what the web app's
    /// `sameNumber` (#213) gives: equal as typed, or the same value and not zero.
    @Test func theRuleMatchesTheWebAppForEveryPair() {
        let all = (0...99).map(String.init) + (0...9).map { "0\($0)" }
        for a in all {
            for b in all {
                let web = a == b || (Int(a)! == Int(b)! && Int(a)! != 0)
                #expect(RosterStore.sameJerseyNumber(a, b) == web, "\(a) vs \(b)")
            }
        }
    }

    // MARK: - The way to Match (#304)

    @Test(arguments: [
        (true, true, MatchShortcut.running(block: 5), "Terug naar de match · Blok 5"),
        (true, false, .running(block: 5), "Terug naar de match · Blok 5"),
        (false, true, .result, "Bekijk resultaat"),
        (false, false, .setup, "Naar Match"),
    ])
    func theShortcutFollowsTheMatch(isRunning: Bool, keepsResult: Bool, expected: MatchShortcut, title: String) {
        let shortcut = MatchShortcut(isRunning: isRunning, block: 5, keepsResult: keepsResult)
        #expect(shortcut == expected)
        #expect(shortcut.title == title)
    }

    /// Setup needs five players; a match that runs or has ended keeps its own.
    @Test func onlyNaarMatchNeedsFivePlayers() {
        #expect((0...6).map { MatchShortcut.setup.isAvailable(players: $0) } == [false, false, false, false, false, true, true])
        #expect(MatchShortcut.running(block: 3).isAvailable(players: 0))
        #expect(MatchShortcut.result.isAvailable(players: 0))
    }

    @Test(arguments: [(0, "Nog geen matchen"), (1, "1 match"), (6, "6 matchen")])
    func theSummaryCountsTheMatches(count: Int, text: String) {
        #expect(SpelersModel.matchesText(count) == text)
    }

    // MARK: - What is typed through a fold (#304)

    @Test func aTypedPlayerMovesFromTheAddSheetToTheFormAndBack() {
        let model = model([("Gwen", "7")])
        model.startAdding()
        model.addName = "Lotte"
        model.layoutChanged(isWide: true)
        #expect(!model.adding, "the wide layout has no add sheet")
        #expect(model.addName == "Lotte")
        model.addNumber = "12"
        model.layoutChanged(isWide: false)
        #expect(model.adding, "back on the phone the sheet opens with what was typed")
        #expect(model.submitTyped())
        #expect(model.roster.players.map(\.name) == ["Gwen", "Lotte"])
        #expect(model.addName.isEmpty && model.addNumber.isEmpty, "ready for the next player")
        #expect(model.adding, "the sheet stays open for the next player")
    }

    @Test func anUntouchedFormOpensNoSheetAfterAFold() {
        let model = model([("Gwen", "7")])
        model.layoutChanged(isWide: true)
        model.layoutChanged(isWide: false)
        #expect(!model.adding)
    }

    @Test func aRefusedEntryAndItsReasonStayThroughAFold() {
        let model = model([("Gwen", "7")])
        model.layoutChanged(isWide: true)
        model.addName = "Lotte"
        model.addNumber = "07"
        #expect(!model.submitTyped())
        model.layoutChanged(isWide: false)
        #expect(model.addName == "Lotte" && model.addNumber == "07")
        #expect(model.message == "Rugnummer 07 is al van Gwen.")
    }

    @Test func aChangedNameStaysThroughAFoldAndClosingTheAddSheetDropsItsEntry() {
        let model = model([("Gwen", "7"), ("Lotte", "12")])
        model.startAdding()
        model.addName = "Mi"
        model.stopAdding()
        #expect(!model.adding && model.addName.isEmpty, "closing the sheet drops what was not added")

        model.startEditing(model.roster.players[1])
        #expect(model.editName == "Lotte" && model.editNumber == "12")
        model.editName = "Lotje"
        model.layoutChanged(isWide: true)
        model.layoutChanged(isWide: false)
        #expect(model.editing?.name == "Lotte", "still being edited, not saved")
        #expect(model.editName == "Lotje")
        #expect(!model.adding, "only the edit sheet opens")
        #expect(model.saveTyped())
        #expect(model.roster.players[1] == Player(id: 2, name: "Lotje", number: "12"))
    }

    @Test func removingThePlayerBeingEditedClosesTheForm() {
        let model = model([("Gwen", "7"), ("Lotte", "12")])
        model.startEditing(model.roster.players[1])
        model.remove(model.roster.players[1])
        #expect(model.editing == nil)
        #expect(model.roster.players.map(\.name) == ["Gwen"])
    }

    // MARK: - The season bar's length (#177)

    /// `PlayerRow.barFraction`: the share of the Seizoen column a player's bar fills, the player's total over the
    /// roster's highest total.
    @Test func aPlayerWithoutMinutesHasNoBar() {
        #expect(PlayerRow.barFraction(0, top: 2400) == 0)
    }

    @Test func thePlayerWithTheSeasonMaximumFillsTheColumn() {
        #expect(PlayerRow.barFraction(2400, top: 2400) == 1)
    }

    @Test(arguments: [(1200, 2400, 0.5), (600, 2400, 0.25), (1600, 4800, 1.0 / 3), (1, 4000, 0.00025)])
    func aPlayerInBetweenFillsTheirShare(seconds: Int, top: Int, expected: Double) {
        #expect(abs(Double(PlayerRow.barFraction(seconds, top: top)) - expected) < 1e-9)
    }

    /// An empty roster or a season in which nobody has played yet: the highest total is 0, so every bar is empty (and
    /// nothing is divided by zero).
    @Test func anAllZeroSeasonHasNoBars() {
        #expect(PlayerRow.barFraction(0, top: 0) == 0)
    }

    /// The clamps: never more than the full column, never a negative length, and no bar without a positive maximum.
    @Test(arguments: [(3000, 2400, 1.0), (-60, 2400, 0.0), (600, 0, 0.0), (600, -1, 0.0)])
    func theFractionStaysBetweenZeroAndOne(seconds: Int, top: Int, expected: Double) {
        // As a Double: the function returns a CGFloat, and the arguments are Doubles.
        #expect(Double(PlayerRow.barFraction(seconds, top: top)) == expected)
    }
}
