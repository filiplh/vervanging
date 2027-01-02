import Foundation
import Testing
@testable import Vervanging

/// The roster file with damaged or extreme contents (#100, review of #117), from the file through the Spelers screen's
/// model and back, and the add sheet's refusals in the order the coach met them: read off the screen until #325.
@MainActor
struct RosterStoreTests {
    let directory: URL
    let store: RosterStore
    /// The web app's own id limit (JavaScript's largest safe integer), the largest id the store keeps.
    let maxId = 9_007_199_254_740_991

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("roster-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = RosterStore(directory: directory)
    }

    /// The Spelers screen's model as a launch opens it.
    func launch() -> SpelersModel { SpelersModel(store: store, history: HistoryStore(directory: directory)) }

    func plant(_ object: [String: Any]) throws {
        try JSONSerialization.data(withJSONObject: object).write(to: store.fileURL)
    }

    func stored() throws -> (version: Int?, nextId: Int?, players: [[String: Any]]) {
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: store.fileURL)) as? [String: Any])
        return (object["version"] as? Int, object["nextId"] as? Int, try #require(object["players"] as? [[String: Any]]))
    }

    /// A player added as on the screen: the sheet opens, Toevoegen empties the form, Klaar closes the sheet, and the player
    /// is listed.
    func add(_ name: String, _ number: String, to spelers: SpelersModel) {
        spelers.startAdding()
        #expect(spelers.adding)
        spelers.addName = name
        spelers.addNumber = number
        #expect(spelers.submitTyped())
        #expect(spelers.addName.isEmpty && spelers.addNumber.isEmpty, "the form is cleared after adding")
        #expect(spelers.message.isEmpty)
        spelers.stopAdding()
        #expect(!spelers.adding)
        #expect(spelers.sortedPlayers.contains { $0.name == name && $0.number == number })
    }

    @Test func zeroSevenForATakenSevenAndNoNumberAreRefusedAndNothingIsSaved() throws {
        let spelers = launch()
        add("Lotte", "7", to: spelers)
        spelers.startAdding()
        /// Types the number beside the name in the form and taps Toevoegen: refused, with the sheet and the entry as they were.
        func refused(_ number: String, _ message: String) {
            let name = spelers.addName
            spelers.addNumber = number
            #expect(!spelers.submitTyped())
            #expect(spelers.message == message)
            #expect(spelers.adding && spelers.addName == name && spelers.addNumber == number)
        }
        spelers.addName = "   "
        refused("8", "Vul een voornaam in.")
        spelers.addName = "Fien"
        refused("7", "Rugnummer 7 is al van Lotte.")
        refused("07", "Rugnummer 07 is al van Lotte.")
        refused("", "Vul een rugnummer van 0 tot 99 in.")
        #expect(spelers.sortedPlayers.map(\.name) == ["Lotte"])
        #expect(try stored().players.count == 1, "nothing refused was saved")
    }

    @Test func anUnreadableFileStartsAnEmptyRosterAndIsReplacedOnTheNextChange() throws {
        try Data("{ dit is geen JSON".utf8).write(to: store.fileURL)
        let spelers = launch()
        #expect(spelers.roster == .empty)
        add("Lotte", "7", to: spelers)
        #expect(spelers.sortedPlayers.map(\.name) == ["Lotte"])
        #expect(try stored().version == 1)
        #expect(launch().sortedPlayers.map(\.name) == ["Lotte"])
    }

    @Test func outOfRangeStoredIdsAreDroppedAndAddingStillWorks() throws {
        try plant(["version": 1, "nextId": Int.max, "players": [
            ["id": Int.max, "name": "Lotte", "number": "7"],
            ["id": Int.min, "name": "Noor", "number": "9"],
            ["id": maxId, "name": "Fien", "number": "12"],
        ]])
        let spelers = launch()
        #expect(spelers.sortedPlayers == [Player(id: maxId, name: "Fien", number: "12")],
                "an id at the limit is kept, one above it or below the negative limit is damaged and dropped")

        add("Mila", "4", to: spelers)
        let file = try stored()
        let mila = try #require(file.players.first { $0["name"] as? String == "Mila" })
        #expect(mila["id"] as? Int == 1, "no id above the limit is free, so the smallest free one is used")
        #expect(file.nextId == 2)
        #expect(launch().sortedPlayers.map(\.number) == ["4", "12"])
    }

    @Test func aNextIdFarAboveTheLimitIsDamagedAndTheFirstPlayerGetsIdOne() throws {
        try plant(["version": 1, "nextId": Int.max, "players": [] as [Any]])
        add("Lotte", "7", to: launch())
        let file = try stored()
        #expect(file.players.first?["id"] as? Int == 1)
        #expect(file.nextId == 2)
    }

    @Test func aNextIdAtTheLimitIsUsedAndTheOneAfterItIsAFreeSmallId() throws {
        try plant(["version": 1, "nextId": maxId, "players": [] as [Any]])
        let spelers = launch()
        add("Lotte", "7", to: spelers)
        add("Fien", "12", to: spelers)
        let file = try stored()
        #expect(file.players.compactMap { $0["id"] as? Int } == [maxId, 1])
        #expect(file.nextId == 2)
    }
}
