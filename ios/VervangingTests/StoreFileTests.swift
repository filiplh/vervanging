import Foundation
import Testing
import VervangingCore
@testable import Vervanging

/// The four stores write through one shared writer (`StoreFile`, #186). Every store still writes the same bytes as
/// before, and still answers false, without throwing, when its file cannot be written: when the folder cannot be made
/// (a file stands where the folder should be) and when the file itself cannot be written (a folder stands at its path).
@MainActor
struct StoreFileTests {
    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("storefile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// A folder path where a plain file stands, so the folder cannot be made.
    func blockedFolder() throws -> URL {
        let blocked = directory.appendingPathComponent("geen-map")
        try Data("x".utf8).write(to: blocked)
        return blocked
    }

    /// One save per store into `folder`, each answering whether it wrote.
    func saveAll(in folder: URL) throws -> [String: Bool] {
        let setup = try LiveModelTests.started()
        let match = LiveMatch(setup: setup, state: .start(setup.plan, setupSavedAt: "2026-11-30T10:00:00.000Z"))
        return [
            "roster": RosterStore(directory: folder).save(Roster.empty.adding(name: "Lotte", number: "7")),
            "setup": SetupStore(directory: folder).save(LastSetup(useHistory: true, attendance: [1], startingFive: [])),
            "match": MatchStore(directory: folder).save(match),
            "history": HistoryStore(directory: folder).save(History()),
        ]
    }

    @Test func everyStoreSaysFalseWhenItsFolderCannotBeMade() throws {
        let results = try saveAll(in: try blockedFolder())
        #expect(results == ["roster": false, "setup": false, "match": false, "history": false])
    }

    @Test func everyStoreSaysFalseWhenItsFileCannotBeWritten() throws {
        for name in [RosterStore.fileName, SetupStore.fileName, MatchStore.fileName, HistoryStore.fileName] {
            try FileManager.default.createDirectory(at: directory.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        let results = try saveAll(in: directory)
        #expect(results == ["roster": false, "setup": false, "match": false, "history": false])
    }

    @Test func everyStoreMakesAMissingFolderAndWrites() throws {
        let nested = directory.appendingPathComponent("a/b", isDirectory: true)
        let results = try saveAll(in: nested)
        #expect(results == ["roster": true, "setup": true, "match": true, "history": true])
    }

    @Test func theRosterAndSetupBytesAreUnchanged() throws {
        #expect(RosterStore(directory: directory).save(Roster.empty.adding(name: "Lotte", number: "7")))
        #expect(try String(contentsOf: directory.appendingPathComponent("roster.json"), encoding: .utf8)
            == #"{"nextId":2,"players":[{"id":1,"name":"Lotte","number":"7"}],"version":1}"#)
        #expect(SetupStore(directory: directory).save(LastSetup(useHistory: true, attendance: [1, 2],
                                                               startingFive: [1, 2, 3, 4, 5])))
        #expect(try String(contentsOf: directory.appendingPathComponent("setup.json"), encoding: .utf8)
            == #"{"attendance":[1,2],"startingFive":[1,2,3,4,5],"useHistory":true,"version":1}"#)
    }
}
