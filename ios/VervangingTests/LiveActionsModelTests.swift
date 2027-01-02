import Foundation
import Testing
import VervangingCore
@testable import Vervanging

/// The live actions in the model (#103): In the zone with the engine's proposed sitter, Extra minuten, Uit and Terug,
/// each the engine's own step, saved after the tap and undone by one Ongedaan maken, with the web app's lines and
/// refusal reasons.
@MainActor
struct LiveActionsModelTests {
    let store: MatchStore

    init() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("live-actions-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = MatchStore(directory: directory)
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 0)
    }

    func model(_ count: Int = 12, clock: Clock = Clock()) throws -> LiveModel {
        LiveModel.start(try LiveModelTests.started(count), store: store, now: { clock.now })
    }

    func wissel(_ model: LiveModel, _ clock: Clock, times count: Int = 1) {
        for _ in 0..<count {
            clock.now += 1
            model.tapWissel()
        }
    }

    func player(_ model: LiveModel, _ id: Int) throws -> Player { try #require(model.players.first { $0.id == id }) }

    /// The first player due off at the coming wissel.
    func dueOff(_ model: LiveModel) throws -> Player { try #require(model.nextChange?.off.first) }

    func seconds(_ model: LiveModel, _ id: Int) -> Int? { model.minutes.first { $0.player.id == id }?.seconds }

    // MARK: - In the zone

    @Test func inTheZoneProposesTheEnginesSitterAndKeepsThePlayerOn() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let change = try #require(model.nextChange)
        let keep = try #require(change.off.first)
        model.chooseZone(keep)
        let bench = try #require(model.state.proposedBench)
        #expect(model.zone == Zone(keep: keep.id, bench: bench, extra: false))
        #expect(model.zoneNote == "\(LiveModel.label(keep)) blijft in the zone op het veld, "
            + "\(LiveModel.label(try player(model, bench))) blijft op de bank.")

        let expected = try model.state.wissel(keep: keep.id, bench: bench)
        wissel(model, clock)
        #expect(model.state == expected, "the engine's wissel with keep and bench")
        #expect(model.state.onCourt.contains(keep.id))
        #expect(!model.state.onCourt.contains(bench))
        #expect(model.zone == nil, "applied and cleared")
        #expect(store.load()?.state == model.state, "saved after the tap")
    }

    @Test func inTheZoneGivesTheBlockBackSoEveryPlayerEndsAtTheirPlannedMinutes() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let keep = try #require(model.nextChange?.off.first)
        model.chooseZone(keep)
        wissel(model, clock)
        #expect(seconds(model, keep.id) == 200, "block 1 played")
        wissel(model, clock, times: 11)
        #expect(model.state.ended)
        #expect(model.minutes.allSatisfy { $0.seconds == 1000 }, "every player 16:40: the zone block is given back")
    }

    @Test func choosingAnotherSitterOrTheSamePlayerAgainOrNobody() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let change = try #require(model.nextChange)
        let keep = try #require(change.off.first)
        model.chooseZone(keep)
        let proposed = try #require(model.zone?.bench)
        let other = try #require(change.on.first { $0.id != proposed })
        model.chooseBench(other)
        #expect(model.zone?.bench == other.id)
        model.setExtra(true)
        model.setExtra(false)
        #expect(model.zone == Zone(keep: keep.id, bench: other.id, extra: false), "Extra minuten keeps the sitter")
        if let second = change.off.dropFirst().first {
            model.chooseZone(second)
            #expect(model.zone == Zone(keep: second.id, bench: other.id, extra: false), "another player, same sitter")
            model.chooseZone(second)
        } else {
            model.chooseZone(keep)
        }
        #expect(model.zone == nil, "the chosen player again cancels")
        model.chooseZone(keep)
        model.chooseZone(nil)
        #expect(model.zone == nil, "Niemand cancels")

        model.chooseZone(keep)
        model.chooseBench(other)
        let expected = try model.state.wissel(keep: keep.id, bench: other.id)
        wissel(model, clock)
        #expect(model.state == expected)
        #expect(!model.state.onCourt.contains(other.id))
        #expect(model.state.onCourt.contains(proposed))
    }

    @Test func onlyAPlayerDueOffCanStayOnAndOnlyAPlayerDueOnCanSit() throws {
        let model = try model()
        let change = try #require(model.nextChange)
        let staying = try #require(model.onCourt.first { !change.off.contains($0) })
        model.chooseZone(staying)
        #expect(model.zone == nil)
        let keep = try #require(change.off.first)
        model.chooseZone(keep)
        let notDue = try #require(model.players.first { !change.on.contains($0) && !model.onCourt.contains($0) })
        let before = model.zone
        model.chooseBench(notDue)
        #expect(model.zone == before)
    }

    // MARK: - Extra minuten

    @Test func extraMinutenKeepsTheBlockWithoutGivingItBack() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let keep = try #require(model.nextChange?.off.first)
        model.chooseZone(keep)
        model.setExtra(true)
        let bench = try #require(model.zone?.bench)
        #expect(model.zoneNote == "\(LiveModel.label(keep)) speelt een extra blok (extra minuten, niet teruggegeven), "
            + "\(LiveModel.label(try player(model, bench))) blijft op de bank.")
        let expected = try model.state.wissel(keep: keep.id, bench: bench, extra: true)
        wissel(model, clock)
        #expect(model.state == expected)
        #expect(model.state.extra == [keep.id])
        wissel(model, clock, times: 11)
        #expect(model.state.ended)
        #expect(seconds(model, keep.id) == 1200, "planned 16:40 plus the extra block: 20:00")
        let total: Int = model.minutes.map(\.seconds).reduce(0, +)
        #expect(total == 12_000, "every block still has five players: the blocks left went to the others")
    }

    // MARK: - Uit and terug

    @Test func uitOnCourtBringsAReplacementOnAtOncePreferringOneDueOn() throws {
        let model = try model()
        let player = try #require(model.onCourt.first)
        let dueOn = try #require(model.nextChange?.on)
        let expected = try model.state.uit(player.id)
        model.uit(player)
        #expect(model.state == expected, "the engine's uit")
        let replacement = try #require(model.replacements.first)
        #expect(replacement.starter == player)
        #expect(dueOn.contains(replacement.replacement), "a player due on at the next wissel comes on")
        #expect(model.onCourt.contains(replacement.replacement))
        #expect(!model.onCourt.contains(player))
        #expect(model.message == "\(LiveModel.label(player)) uit, \(LiveModel.label(replacement.replacement)) erin.")
        #expect(model.confirmed)
        #expect(model.minutes.first { $0.player == player }?.out == true)
        #expect(store.load()?.state == model.state)
    }

    @Test func uitOnTheBenchTakesThePlayerOutOfLaterBlocks() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let benched = try #require(model.players.first { !model.onCourt.contains($0) })
        model.uit(benched)
        #expect(model.message == "\(LiveModel.label(benched)) uit.")
        #expect(model.replacements.isEmpty)
        #expect(!model.state.grid.dropFirst().contains { $0.contains(benched.id) }, "in no later block")
        wissel(model, clock, times: 12)
        #expect(seconds(model, benched.id) == 0)
    }

    @Test func terugBringsThePlayerBackFromTheNextBlock() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let player = try #require(model.onCourt.first)
        model.uit(player)
        wissel(model, clock)
        #expect(model.canTerug)
        let expected = try model.state.terug(player.id)
        model.terug(player)
        #expect(model.state == expected, "the engine's terug")
        #expect(model.message == "\(LiveModel.label(player)) terug vanaf het volgende blok.")
        #expect(!model.isOut(player))
        #expect(!model.state.onCourt.contains(player.id), "not in the current block")
        #expect(model.state.grid[model.state.block...].contains { $0.contains(player.id) }, "planned again later")
        #expect(store.load()?.state == model.state)
    }

    @Test func terugIsNotOfferedInTheLastBlockAndSaysWhy() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let player = try #require(model.onCourt.first)
        model.uit(player)
        wissel(model, clock, times: 11)
        #expect(model.isLastBlock)
        #expect(!model.canTerug)
        let state = model.state
        model.terug(player)
        #expect(model.state == state)
        #expect(model.message == "Dat kan nu niet: dit is het laatste blok.")
        #expect(!model.confirmed)
    }

    /// Each row's menu (#175) offers Uit for a player not uit, Terug for a player uit while a next block exists, and
    /// nothing for a player uit in the last block or for anyone after the end.
    @Test func eachRowOffersUitOrTerugOrNothing() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        func action(_ player: Player) -> LiveModel.RowAction? {
            model.minutes.first { $0.player.id == player.id }.flatMap(model.action(for:))
        }
        let player = try #require(model.onCourt.first)
        let benched = try #require(model.players.first { !model.onCourt.contains($0) })
        #expect(action(player) == .uit, "on court")
        #expect(action(benched) == .uit, "on the bench")

        model.uit(player)
        #expect(action(player) == .terug, "uit, with a next block")
        #expect(action(benched) == .uit)

        wissel(model, clock, times: 11)
        #expect(model.isLastBlock)
        #expect(action(player) == nil, "uit in the last block: Terug cannot apply")
        #expect(action(benched) == .uit, "Uit works in the last block too")

        wissel(model, clock)
        #expect(!model.isRunning)
        #expect(model.minutes.allSatisfy { model.action(for: $0) == nil }, "nothing after the end")
    }

    @Test func uitBelowFiveAvailablePlayersIsRefusedWithTheReason() throws {
        let clock = Clock()
        let model = try model(6, clock: clock)
        model.uit(try #require(model.onCourt.first))
        let state = model.state
        clock.now += 1 // past the Uit double-tap guard (#193)
        model.uit(try #require(model.onCourt.first))
        #expect(model.state == state)
        #expect(model.message == "Dat kan nu niet: er moeten minstens 5 spelers overblijven.")
        #expect(!model.confirmed)
    }

    @Test func otherRefusalsKeepThePlainLine() {
        #expect(LiveModel.refusalText(MatchError("the match has ended")) == "Dat kan nu niet.")
        #expect(LiveModel.refusalText(MatchError("at least 5 players must be available, really")) == "Dat kan nu niet.")
        #expect(LiveModel.refusalText(CocoaError(.fileWriteUnknown)) == "Dat kan nu niet.")
    }

    // MARK: - Undo and the zone after an action

    @Test func eachActionIsUndoneByOneTap() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        wissel(model, clock)

        func undone(_ action: () throws -> Void) throws {
            let before = model.state
            clock.now += 1 // past the Uit and Terug double-tap guard (#193)
            try action()
            #expect(model.state != before)
            model.undo()
            #expect(model.state.block == before.block)
            #expect(model.state.grid == before.grid)
            #expect(model.state.out == before.out)
            #expect(model.state.replaced == before.replaced)
            #expect(model.state.extra == before.extra)
            #expect(model.message == "Ongedaan gemaakt.")
            #expect(store.load()?.state == model.state)
        }
        try undone {
            model.chooseZone(try dueOff(model))
            wissel(model, clock)
        }
        try undone {
            model.chooseZone(try dueOff(model))
            model.setExtra(true)
            wissel(model, clock)
        }
        try undone { model.uit(try #require(model.onCourt.first)) }
        let player = try #require(model.onCourt.first)
        clock.now += 1
        model.uit(player)
        try undone { model.terug(player) }
        #expect(model.isOut(player), "undo of terug leaves the player uit")
    }

    @Test func onlyAWisselMovesTheWisselCounterNotTheZoneUitTerugOrUndo() throws {
        // The counter drives the Wissel haptic (#174): no other tap may give it.
        let clock = Clock()
        let model = try model(clock: clock)
        let keep = try dueOff(model)
        model.chooseZone(keep)
        let other = try #require(model.nextChange?.on.first { $0.id != model.zone?.bench })
        model.chooseBench(other)
        model.setExtra(true)
        model.setExtra(false)
        model.chooseZone(nil)
        #expect(model.wissels == 0, "choosing In the zone, Op de bank or Extra minuten is not a wissel")

        let player = try #require(model.onCourt.first)
        model.uit(player)
        clock.now += 1 // past the Uit and Terug double-tap guard (#193)
        model.terug(player)
        clock.now += 1
        model.undo()
        #expect(model.wissels == 0, "Uit, Terug and Ongedaan maken are not a wissel")

        let six = Clock()
        let short = try self.model(6, clock: six)
        short.uit(try #require(short.onCourt.first))
        six.now += 1
        short.uit(try #require(short.onCourt.first))
        #expect(short.message == "Dat kan nu niet: er moeten minstens 5 spelers overblijven.")
        #expect(short.wissels == 0, "a refused Uit is not a wissel")

        model.chooseZone(try dueOff(model))
        model.setExtra(true)
        wissel(model, clock)
        #expect(model.state.block == 2)
        #expect(model.wissels == 1, "a wissel with In the zone and Extra minuten counts once")
    }

    @Test func anyActionClearsTheZoneAndCountsForTheScreen() throws {
        let model = try model()
        let count = model.actions
        model.chooseZone(try dueOff(model))
        #expect(model.actions == count, "choosing is not an action")
        model.uit(try #require(model.players.first { !model.onCourt.contains($0) }))
        #expect(model.zone == nil)
        #expect(model.actions == count + 1)
        model.undo()
        #expect(model.actions == count + 2)
        let sixClock = Clock()
        let six = try self.model(6, clock: sixClock)
        six.uit(try #require(six.onCourt.first))
        sixClock.now += 1 // past the Uit double-tap guard (#193)
        six.uit(try #require(six.onCourt.first))
        #expect(six.actions == 2, "a refused action counts too, so its reason is brought into view")
    }

    // MARK: - What In the zone gives, before Wissel (#306)

    /// At block 5 with In the zone and Extra minuten chosen, and another sitter than the proposed one.
    func prepared(_ clock: Clock) throws -> (model: LiveModel, keep: Player, bench: Player) {
        let model = try model(clock: clock)
        wissel(model, clock, times: 4)
        let keep = try dueOff(model)
        model.chooseZone(keep)
        let bench = try #require(model.nextChange?.on.first { $0.id != model.zone?.bench })
        model.chooseBench(bench)
        model.setExtra(true)
        return (model, keep, bench)
    }

    @Test func aChoiceShowsTheFiveItGivesAndOnlyWisselPlaysIt() throws {
        let clock = Clock()
        let (model, keep, bench) = try prepared(clock)
        let before = model.state
        let shown = model.lineup.compactMap(\.next)
        #expect(shown.contains(keep), "the player kept on is in Na de wissel")
        #expect(!shown.contains(bench), "the sitter is not")
        #expect(!model.comingChange.off.contains(keep) && !model.comingChange.on.contains(bench))
        #expect(model.state == before, "nothing of the match has changed")
        #expect(model.state.block == 5)

        wissel(model, clock)
        #expect(model.state.block == 6)
        #expect(model.lineup.map(\.now) == shown, "Wissel plays the five that were shown")
        #expect(model.preview == nil)
    }

    @Test func theMinutesItChangesAreShownBeforeAndAfter() throws {
        let clock = Clock()
        let (model, keep, bench) = try prepared(clock)
        let forecast = model.forecast
        #expect(forecast.first == MinutesForecast(player: keep, before: 1000, after: 1200), "16:40 becomes 20:00")
        #expect(forecast.dropFirst().first?.player == bench)
        #expect(forecast.reduce(0) { $0 + $1.after - $1.before } == 0, "a block more for one is a block less for others")
        #expect(forecast.dropFirst(2).allSatisfy { $0.changes }, "the others only when their minutes change")
        let text = try #require(model.forecastText).replacingOccurrences(of: "\u{A0}", with: " ")
        #expect(text.hasPrefix("Speeltijd: #\(keep.number) 16:40 → 20:00 · #"))
        #expect(model.forecastSpoken?.hasPrefix("Speeltijd: \(LiveModel.label(keep)) van 16:40 naar 20:00, ") == true)

        let planned = Dictionary(uniqueKeysWithValues: model.planRows.map { ($0.id, $0.seconds) })
        for line in forecast { #expect(planned[line.id] == line.after, "the plan has the same minutes") }
        wissel(model, clock)
        for row in model.planRows { #expect(row.seconds == planned[row.id], "and Wissel gives exactly that plan") }

        model.undo()
        #expect(model.forecast.isEmpty && model.forecastText == nil, "no choice, nothing to show")
        #expect(model.planRows.allSatisfy { $0.seconds == 1000 }, "the plan as it was")
    }

    @Test func inTheZoneWithoutExtraMinutenKeepsEveryonesMinutes() throws {
        let clock = Clock()
        let (model, keep, bench) = try prepared(clock)
        model.setExtra(false)
        #expect(model.forecast == [MinutesForecast(player: keep, before: 1000, after: 1000),
                                   MinutesForecast(player: bench, before: 1000, after: 1000)])
        #expect(model.forecastText == "Iedereen houdt de geplande speeltijd.")
        model.chooseZone(nil)
        #expect(model.preview == nil && model.forecast.isEmpty)
    }

    // MARK: - Match details (#306)

    /// Opening and closing a detail never advances a block, uses the undo, changes the season or reads the clock, and the
    /// coach's In the zone stays chosen.
    @Test func openingAndClosingADetailChangesNothing() throws {
        final class Reads { var count = 0 }
        let clock = Clock(), reads = Reads()
        let model = LiveModel.start(try LiveModelTests.started(12), store: store, now: {
            reads.count += 1
            return clock.now
        })
        wissel(model, clock, times: 4)
        model.chooseZone(try dueOff(model))
        model.setExtra(true)
        let state = model.state, zone = model.zone, actions = model.actions, message = model.message
        let wissels = model.wissels, read = reads.count
        let match = try Data(contentsOf: store.fileURL)
        let history = HistoryStore(directory: store.fileURL.deletingLastPathComponent())
        let season = history.load()

        for detail in [LiveDetail.plan, .minutes] + model.players.map({ .player($0.id) }) {
            model.open(detail)
            #expect(model.detail == detail)
            _ = (model.planRows, model.forecast, model.lineup, model.players.map { model.playerDetail($0.id) })
            model.closeDetail()
            #expect(model.detail == nil)
        }
        #expect(model.state == state, "the same block and plan")
        #expect(model.state.block == 5)
        #expect(model.canUndo, "the undo is still there")
        #expect(model.zone == zone, "the choice waits")
        #expect(model.actions == actions && model.wissels == wissels && model.message == message)
        #expect(reads.count == read, "no clock was read: no timer of any kind (ADR-001)")
        #expect(try Data(contentsOf: store.fileURL) == match, "nothing was saved")
        #expect(history.load() == season, "the season is as it was")

        model.undo()
        #expect(model.state.block == 4, "the undo takes back the last Wissel, not the looking")
    }

    @Test func anActionClosesItsDetailAndAnIgnoredTapDoesNot() throws {
        let clock = Clock()
        let model = try model(6, clock: clock)
        let (first, second) = (try #require(model.onCourt.first), try #require(model.onCourt.last))
        model.open(.player(first.id))
        clock.now += 1
        model.uit(first)
        #expect(model.detail == nil, "the live screen says what the tap did")
        #expect(model.message.hasPrefix("\(LiveModel.label(first)) uit"))

        model.open(.player(second.id))
        clock.now += 0.3
        model.uit(second)
        #expect(model.detail == .player(second.id), "a second tap too soon is ignored")
        clock.now += 1
        let before = model.state
        model.uit(second)
        #expect(model.detail == nil, "a refusal closes it too, so the reason is seen")
        #expect(model.message == "Dat kan nu niet: er moeten minstens 5 spelers overblijven.")
        #expect(model.state == before)
    }

    @Test func aPlayersDetailSaysWhereTheyAreAndWhatTheWisselDoes() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        let change = try #require(model.nextChange)
        let off = try #require(change.off.first), on = try #require(change.on.first)
        let stays = try #require(model.onCourt.first { !change.off.contains($0) })
        #expect(model.playerDetail(off.id)?.place == .court)
        #expect(model.playerDetail(off.id)?.coming == "Gaat eruit bij de volgende wissel.")
        #expect(model.canStayOn(off), "In the zone is offered to who goes off")
        #expect(model.playerDetail(on.id)?.place == .bench)
        #expect(model.playerDetail(on.id)?.coming == "Komt erin bij de volgende wissel.")
        #expect(!model.canStayOn(on))
        #expect(model.playerDetail(stays.id)?.coming == nil)
        #expect(!model.canStayOn(stays))

        model.chooseZone(off)
        let bench = try #require(model.zone?.bench)
        #expect(model.playerDetail(off.id)?.coming == "Blijft op het veld.")
        #expect(model.playerDetail(bench)?.coming == "Blijft op de bank.")

        clock.now += 1
        model.uit(off)
        #expect(model.playerDetail(off.id)?.place == .out)
        #expect(!model.canStayOn(off))
        #expect(model.playerDetail(99) == nil, "not in this match")
    }

    @Test func extraMinutenStayNamedInThePlayersDetail() throws {
        let clock = Clock()
        let (model, keep, _) = try prepared(clock)
        #expect(model.playerDetail(keep.id)?.extra == 0, "not before Wissel")
        #expect(model.playerDetail(keep.id)?.planned == 1200)
        wissel(model, clock)
        #expect(model.playerDetail(keep.id)?.extra == 200)
        #expect(model.playerDetail(keep.id)?.planned == 1200)
    }

    @Test func noDetailOpensAfterTheEnd() throws {
        let clock = Clock()
        let model = try model(clock: clock)
        wissel(model, clock, times: 12)
        #expect(model.state.ended)
        model.open(.plan)
        #expect(model.detail == nil)
    }
}
