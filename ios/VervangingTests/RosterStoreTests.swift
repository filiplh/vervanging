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

    @Test func zeroSevenForATakenSevenAndNoNumberAreRefusedAndNothingIsSaved() throws {
        let spelers = launch()
        #expect(spelers.submit(name: "Lotte", number: "7"))
        func refused(_ name: String, _ number: String, _ message: String) {
            spelers.addName = name
            spelers.addNumber = number
            #expect(!spelers.submitTyped())
            #expect(spelers.message == message)
        }
        refused("   ", "8", "Vul een voornaam in.")
        refused("Fien", "7", "Rugnummer 7 is al van Lotte.")
        refused("Fien", "07", "Rugnummer 07 is al van Lotte.")
        refused("Fien", "", "Vul een rugnummer van 0 tot 99 in.")
        #expect(spelers.sortedPlayers.map(\.name) == ["Lotte"])
        #expect(try stored().players.count == 1, "nothing refused was saved")
    }

    @Test func anUnreadableFileStartsAnEmptyRosterAndIsReplacedOnTheNextChange() throws {
        try Data("{ dit is geen JSON".utf8).write(to: store.fileURL)
        let spelers = launch()
        #expect(spelers.roster == .empty)
        #expect(spelers.submit(name: "Lotte", number: "7"))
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

        #expect(spelers.submit(name: "Mila", number: "4"))
        let file = try stored()
        let mila = try #require(file.players.first { $0["name"] as? String == "Mila" })
        #expect(mila["id"] as? Int == 1, "no id above the limit is free, so the smallest free one is used")
        #expect(file.nextId == 2)
        #expect(launch().sortedPlayers.map(\.number) == ["4", "12"])
    }

    @Test func aNextIdFarAboveTheLimitIsDamagedAndTheFirstPlayerGetsIdOne() throws {
        try plant(["version": 1, "nextId": Int.max, "players": [] as [Any]])
        #expect(launch().submit(name: "Lotte", number: "7"))
        let file = try stored()
        #expect(file.players.first?["id"] as? Int == 1)
        #expect(file.nextId == 2)
    }

    @Test func aNextIdAtTheLimitIsUsedAndTheOneAfterItIsAFreeSmallId() throws {
        try plant(["version": 1, "nextId": maxId, "players": [] as [Any]])
        let spelers = launch()
        #expect(spelers.submit(name: "Lotte", number: "7"))
        #expect(spelers.submit(name: "Fien", number: "12"))
        let file = try stored()
        #expect(file.players.compactMap { $0["id"] as? Int } == [maxId, 1])
        #expect(file.nextId == 2)
    }
}
