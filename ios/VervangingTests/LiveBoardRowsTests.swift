import Foundation
import Testing
import VervangingCore
@testable import Vervanging

/// The room the substitution board keeps (#239): `LiveModel.boardRows` is the most subs at one change in the plan as
/// set up, and stays the same for the whole match, also when In the zone, uit or terug make a bigger change later, after
/// an undo, and after a relaunch. A change with more players than that is drawn denser in the same room, so the board
/// and everything under it stay where they are.
@MainActor
struct LiveBoardRowsTests {
    let store: MatchStore

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("board-rows-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = MatchStore(directory: directory)
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 0)
    }

    func model(_ count: Int = 12, clock: Clock = Clock()) throws -> LiveModel {
        LiveModel.start(try LiveModelTests.started(count), store: store, now: { clock.now })
    }

    func wissel(_ model: LiveModel, _ clock: Clock) {
        clock.now += 1
        model.tapWissel()
    }

    /// The model the app opens after a relaunch: the match as stored.
    func relaunched() throws -> LiveModel {
        LiveModel(match: try #require(store.load()), store: store)
    }

    /// The most players on one side of the coming change, and of every change still to come.
    func biggestChangeLeft(_ model: LiveModel) -> Int {
        Planner.maxSubsFrom(model.state.grid, fromChange: model.state.block - 1)
    }

    @Test func theRoomIsThePlansBiggestChange() throws {
        let model = try model()
        #expect(model.boardRows == 2, "12 players, seed 7: two subs at every change")
        #expect(model.boardRows == Planner.maxSubsFrom(model.state.base))
        #expect(try self.model(15).boardRows == 3, "15 players, seed 7: up to three subs at a change")
    }

    @Test func inTheZoneMakesABiggerChangeButNotABiggerRoomAndUndoAndARelaunchKeepIt() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let rows = model.boardRows
        // In the zone at block 1: the player due off stays on, so the next change takes three players off.
        model.chooseZone(try #require(model.zoneCandidates.first))
        wissel(model, clock)
        #expect(model.state.block == 2)
        #expect(biggestChangeLeft(model) > rows, "the live plan now has a change bigger than the room")
        #expect(model.nextChange.map { max($0.off.count, $0.on.count) } == 3, "the coming change: three players")
        #expect(model.boardRows == rows, "the room stays")

        #expect(try relaunched().boardRows == rows, "the same after a relaunch")

        model.undo()
        #expect(model.state.block == 1)
        #expect(model.boardRows == rows, "the same after the undo")
        #expect(try relaunched().boardRows == rows)
    }

    @Test func uitAndTerugKeepTheRoom() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let rows = model.boardRows
        let player = try #require(model.onCourt.first)
        model.uit(player)
        #expect(model.boardRows == rows, "after uit")
        wissel(model, clock)
        clock.now += 1
        model.terug(player)
        #expect(!model.isOut(player))
        #expect(model.boardRows == rows, "after terug")
        #expect(try relaunched().boardRows == rows, "after a relaunch")
        model.undo()
        #expect(model.boardRows == rows, "after the undo")
    }

    @Test func theRoomIsTheSameThroughAWholeMatchWithInTheZoneAtEveryBlock() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let rows = model.boardRows
        var bigger = 0
        while model.isRunning {
            if let keep = model.zoneCandidates.first { model.chooseZone(keep) }
            if let change = model.nextChange, max(change.off.count, change.on.count) > rows { bigger += 1 }
            wissel(model, clock)
            #expect(model.boardRows == rows, "block \(model.state.block)")
        }
        #expect(bigger > 0, "some changes had more players than the room, and were drawn denser")
        #expect(try relaunched().boardRows == rows, "after the end and a relaunch")
    }
}
