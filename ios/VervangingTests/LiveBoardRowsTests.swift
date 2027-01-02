import Foundation
import Testing
import VervangingCore
@testable import Vervanging

/// The lineup board's places (#306) and the room they keep (#239): Op het veld and Na de wissel always have five places,
/// however many change, also when In the zone, uit or terug make a bigger change later, after an undo and after a
/// relaunch, so the board and everything under it stay where they are. A player who stays on keeps their place, from one
/// lineup to the next and from block to block; where nobody changes, and in the last block, the board suggests no wissel.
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

    /// How many places each lineup fills: Op het veld, Na de wissel.
    func room(_ model: LiveModel) -> [Int] { [model.lineup.count, model.lineup.compactMap(\.next).count] }

    /// Every player in both lineups is in the same place in both, and the others come on where someone goes off.
    func expectUnchangedPlayersInTheirPlace(_ model: LiveModel, _ context: Comment) {
        let lineup = model.lineup
        #expect(lineup.map(\.id) == Array(0..<5), context)
        #expect(Set(lineup.map(\.now.id)) == Set(model.state.onCourt), context)
        let on = Set(lineup.map(\.now.id))
        for place in lineup {
            guard let next = place.next else { continue }
            #expect(!place.changes || !on.contains(next.id), context)
        }
    }

    @Test func bothLineupsHaveFivePlacesWhateverThePlansBiggestChange() throws {
        let twelve = try model()
        #expect(Planner.maxSubsFrom(twelve.state.base) == 2, "12 players, seed 7: two subs at every change")
        #expect(room(twelve) == [5, 5])
        let fifteen = try model(15)
        #expect(Planner.maxSubsFrom(fifteen.state.base) == 3, "15 players, seed 7: up to three subs at a change")
        #expect(room(fifteen) == [5, 5])
    }

    @Test func inTheZoneMakesABiggerChangeButNotABiggerRoomAndUndoAndARelaunchKeepIt() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let first = model.lineup
        let planned = Planner.maxSubsFrom(model.state.base)
        // In the zone at block 1: the player due off stays on, so the next change takes three players off.
        model.chooseZone(try #require(model.zoneCandidates.first))
        wissel(model, clock)
        #expect(model.state.block == 2)
        #expect(biggestChangeLeft(model) > planned, "the live plan now has a change bigger than any in the plan as set up")
        #expect(model.nextChange.map { max($0.off.count, $0.on.count) } == 3, "the coming change: three players")
        #expect(room(model) == [5, 5], "the room stays")

        #expect(try relaunched().lineup == model.lineup, "the same after a relaunch")

        model.undo()
        #expect(model.state.block == 1)
        #expect(model.lineup == first, "the same places after the undo")
        #expect(try relaunched().lineup == first)
    }

    @Test func uitAndTerugKeepTheRoomAndWhoComesOnTakesThePlace() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let before = model.lineup
        let player = before[2].now
        model.uit(player)
        #expect(room(model) == [5, 5], "after uit")
        #expect(model.lineup[2].now.id == model.state.replaced.first?.replacement, "the replacement stands in the same place")
        #expect(model.lineup.filter { $0.id != 2 }.map(\.now) == before.filter { $0.id != 2 }.map(\.now), "nobody else moves")
        #expect(try relaunched().lineup == model.lineup, "after a relaunch in the same block")
        model.undo()
        #expect(model.lineup == before, "after the undo of the uit")

        clock.now += 1
        model.uit(player)
        wissel(model, clock)
        clock.now += 1
        model.terug(player)
        #expect(!model.isOut(player))
        #expect(room(model) == [5, 5], "after terug")
        let again = try relaunched()
        #expect(room(again) == [5, 5], "after a relaunch")
        model.undo()
        #expect(room(model) == [5, 5], "after the undo")
    }

    @Test func thePlacesHoldThroughAWholeMatchWithInTheZoneAtEveryBlock() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let planned = Planner.maxSubsFrom(model.state.base)
        var bigger = 0
        while model.isRunning {
            if let keep = model.zoneCandidates.first { model.chooseZone(keep) }
            if let change = model.nextChange, max(change.off.count, change.on.count) > planned { bigger += 1 }
            let shown = model.lineup
            let last = model.isLastBlock
            wissel(model, clock)
            if !last { #expect(model.lineup.map(\.now) == shown.compactMap(\.next), "block \(model.state.block): as Na de wissel showed") }
            #expect(room(model) == (model.isLastBlock ? [5, 0] : [5, 5]), "block \(model.state.block)")
            expectUnchangedPlayersInTheirPlace(model, "block \(model.state.block)")
        }
        #expect(bigger > 0, "some changes had more players than any in the plan as set up")
        #expect(try relaunched().lineup.count == 5, "after the end and a relaunch")
    }

    /// The prototype's rule: unchanged players in the same columns, and who comes on where someone goes off, lowest number
    /// with lowest.
    @Test func whoComesOnStandsWhereSomeoneGoesOff() {
        let order = [1, 2, 3, 4, 5, 6, 7, 8]
        #expect(LiveModel.places([4, 2, 5, 1, 3], after: [1, 2, 3, 7, 8], by: order) == [7, 2, 8, 1, 3])
        #expect(LiveModel.places([7, 2, 8, 1, 3], after: [1, 2, 3, 4, 5], by: order) == [4, 2, 5, 1, 3], "and back")
        #expect(LiveModel.places([1, 2, 3, 4, 5], after: [1, 2, 3, 4, 5], by: order) == [1, 2, 3, 4, 5])
    }

    @Test func theBoardNamesWhoGoesOffAndWhoComesOn() throws {
        let model = try model()
        let change = try #require(model.nextChange)
        #expect(model.comingChange.off == change.off)
        #expect(model.comingChange.on == change.on)
        #expect(model.lineup.filter(\.changes).count == change.off.count)
    }

    @Test func withFivePlayersNobodyChanges() throws {
        let model = try model(5)
        #expect(room(model) == [5, 5])
        #expect(model.lineup.allSatisfy { !$0.changes }, "the same five stay on")
        #expect(model.comingChange.off.isEmpty && model.comingChange.on.isEmpty)
    }

    @Test func theLastBlockAndTheEndSuggestNoWissel() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        for _ in 1..<12 { wissel(model, clock) }
        #expect(model.isLastBlock)
        #expect(room(model) == [5, 0], "five on court, and nobody after it")
        #expect(model.comingChange.off.isEmpty && model.comingChange.on.isEmpty)
        wissel(model, clock)
        #expect(model.state.ended)
        #expect(model.lineup.allSatisfy { $0.next == nil && !$0.changes })
        #expect(model.comingChange.off.isEmpty && model.comingChange.on.isEmpty)
    }
}
