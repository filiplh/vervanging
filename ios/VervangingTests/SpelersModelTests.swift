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
}
