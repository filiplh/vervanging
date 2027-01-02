import Foundation
import Testing
import VervangingCore
@testable import Vervanging

/// What the UI tests used to read off the screen after playing a match (#325): the minutes, the totals and who is on
/// court, for the same roster, basisvijf and first seed as those tests (`VERVANGING_SEED` 7), from setup through the live
/// screen's model to the season totals. Each screen keeps a UI test that it shows the model's value.
@MainActor
struct WholeMatchTests {
    static let names = ["Lotte", "Fien", "Mila", "Noor", "Lien", "Anna", "Elise", "Hanne", "Jade", "Lore", "Marie", "Zoë"]
    static let numbers = ["4", "7", "8", "10", "11", "12", "13", "14", "15", "21", "23", "5"]

    let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("whole-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    final class Clock {
        var now = Date(timeIntervalSince1970: 1_795_000_000)
    }

    /// The setup the screen opens, on the stored roster, history and last setup, with seed 7.
    func setup(_ count: Int) -> SetupModel {
        var roster = Roster.empty
        for (name, number) in zip(Self.names, Self.numbers).prefix(count) { roster = roster.adding(name: name, number: number) }
        let store = RosterStore(directory: directory)
        store.save(roster)
        return SetupModel(roster: store.load(), store: SetupStore(directory: directory),
                          matches: HistoryStore(directory: directory).load().matches, newSeed: { 7 })
    }

    /// Basisvijf #4, #7, #8, #10 and #11, then Start.
    func match(_ count: Int, _ clock: Clock) throws -> LiveModel {
        let setup = setup(count)
        for id in 1...5 { setup.toggleStart(id) }
        let started = try #require(setup.startMatch(now: clock.now))
        return LiveModel.start(started, store: MatchStore(directory: directory), now: { clock.now })
    }

    func wissel(_ model: LiveModel, _ clock: Clock, times count: Int = 1) {
        for _ in 0..<count {
            clock.now += 1
            model.tapWissel()
        }
    }

    /// Wissel up to and including Einde match, reading each block's title on the way and the board after the end, as the
    /// UI tests did on every match they played.
    func playToTheEnd(_ model: LiveModel, _ clock: Clock, from block: Int) {
        #expect(model.blockTitle == "Blok \(block) van 12")
        if block < 12 {
            for next in (block + 1)...12 {
                wissel(model, clock)
                #expect(model.blockTitle == "Blok \(next) van 12")
            }
        }
        #expect(model.isRunning)
        wissel(model, clock)
        #expect(!model.isRunning)
        #expect(model.boardText == "Einde match")
    }

    /// A player's minutes as the live screen and the result write them.
    func minutes(_ model: LiveModel, _ player: Player) -> String? {
        model.minutes.first { $0.player == player }.map { formatSeconds($0.seconds) }
    }

    // MARK: - The end and the season totals

    @Test func everyPlayerGoesFromZeroToSixteenFortyAndSoDoTheSeasonTotals() throws {
        let clock = Clock()
        let model = try match(12, clock)
        // Spelers stays open behind the match, and reads the history again when the coach comes back to it.
        let spelers = SpelersModel(store: RosterStore(directory: directory), history: HistoryStore(directory: directory))
        #expect(spelers.season.matches == 0)
        #expect(Set(model.minutes.map(\.player.number)) == Set(Self.numbers))
        for row in model.minutes { #expect(formatSeconds(row.seconds) == "0:00", "#\(row.player.number) at tip-off (#54)") }
        playToTheEnd(model, clock, from: 1)
        #expect(model.minutes.count == 12)
        for row in model.minutes { #expect(formatSeconds(row.seconds) == "16:40", "#\(row.player.number) at the end") }

        spelers.reloadHistory()
        #expect(spelers.season.matches == 1)
        #expect(spelers.sortedPlayers.count == 12)
        for player in spelers.sortedPlayers {
            #expect(SpelersModel.formatDuration(spelers.seasonSeconds(player)) == "16:40", "#\(player.number) season total")
        }
    }

    @Test func undoOfTheEndOpensTheLastBlockAndTakesTheMatchOutOfTheHistory() throws {
        let clock = Clock()
        let model = try match(12, clock)
        let history = HistoryStore(directory: directory)
        playToTheEnd(model, clock, from: 1)
        #expect(history.load().matches.count == 1)
        #expect(model.canUndo)
        model.undo()
        #expect(model.blockTitle == "Blok 12 van 12")
        #expect(history.load().matches.isEmpty)
        playToTheEnd(model, clock, from: 12)
        #expect(history.load().matches.count == 1, "ending again counts it once")
    }

    /// Wis geschiedenis with players below and above an hour, and players in no saved match: every total is 0:00 after it.
    @Test func wisGeschiedenisPutsEveryOriginalTotalBackToZero() throws {
        try Data((#"{"version":1,"useHistory":false,"clearedAt":null,"matches":"#
            + #"[{"id":"2026-11-01T10:00:00.000Z","seconds":{"1":1000,"2":4000,"3":600}}]}"#).utf8)
            .write(to: HistoryStore(directory: directory).fileURL)
        _ = setup(12) // stores the roster
        let spelers = SpelersModel(store: RosterStore(directory: directory), history: HistoryStore(directory: directory))
        #expect(spelers.sortedPlayers.count == 12)
        let before = ["4": "16:40", "7": "1:06:40", "8": "10:00"]
        for player in spelers.sortedPlayers {
            #expect(SpelersModel.formatDuration(spelers.seasonSeconds(player)) == before[player.number] ?? "0:00",
                    "#\(player.number) before")
        }
        spelers.clearHistory()
        #expect(spelers.historyMessage == "Geschiedenis gewist.")
        #expect(Set(spelers.sortedPlayers.map(\.number)) == Set(Self.numbers))
        for player in spelers.sortedPlayers {
            #expect(SpelersModel.formatDuration(spelers.seasonSeconds(player)) == "0:00", "#\(player.number) back to 0")
        }
    }

    // MARK: - In the zone, Extra minuten, Uit and Terug

    @Test func inTheZoneWithAnotherSitterIsGivenBackByTheEnd() throws {
        let clock = Clock()
        let model = try match(12, clock)
        let change = try #require(model.nextChange)
        let keep = try #require(change.off.first)
        model.chooseZone(keep)
        let proposed = try #require(model.zone?.bench)
        let other = try #require(change.on.first { $0.id != proposed })
        model.chooseBench(other)
        wissel(model, clock, times: 2)
        #expect(model.blockTitle == "Blok 3 van 12")
        #expect(minutes(model, keep) == "6:40", "two blocks played")
        #expect(minutes(model, other) == "0:00", "the sitter's block went to \(keep.name)")
        playToTheEnd(model, clock, from: 3)
        #expect(model.minutes.count == 12)
        for row in model.minutes { #expect(formatSeconds(row.seconds) == "16:40", "#\(row.player.number): given back") }
    }

    @Test func extraMinutenSwitchedOffAndOnAgainEndsAtTwentyMinutes() throws {
        let clock = Clock()
        let model = try match(12, clock)
        let keep = try #require(model.nextChange?.off.first)
        model.chooseZone(keep)
        model.setExtra(true)
        model.setExtra(false)
        model.setExtra(true)
        playToTheEnd(model, clock, from: 1)
        #expect(minutes(model, keep) == "20:00", "planned 16:40 plus the extra block, not given back")
    }

    @Test func aPlayerBackWithTerugIsOnCourtAgainBeforeTheEnd() throws {
        let clock = Clock()
        let model = try match(12, clock)
        let player = try #require(model.onCourt.first)
        model.uit(player)
        wissel(model, clock)
        model.terug(player)
        #expect(!model.onCourt.contains(player), "not back in the current block")
        var block = 2
        while block < 12, !model.onCourt.contains(player) {
            block += 1
            wissel(model, clock)
            #expect(model.blockTitle == "Blok \(block) van 12")
        }
        #expect(model.onCourt.contains(player), "\(player.name) never came back on")
    }

    @Test func aBenchPlayerUitInATeamOfSixPlaysNoBlock() throws {
        let clock = Clock()
        let model = try match(6, clock)
        let benched = try #require(model.players.first { !model.onCourt.contains($0) })
        model.uit(benched)
        clock.now += 1 // past the Uit double-tap guard (#193)
        model.uit(try #require(model.onCourt.first))
        #expect(model.message == "Dat kan nu niet: er moeten minstens 5 spelers overblijven.")
        playToTheEnd(model, clock, from: 1)
        #expect(minutes(model, benched) == "0:00", "\(benched.name) played no later block")
    }

    /// In the zone, then Extra minuten after the first undo, in one match.
    @Test func undoOfAWisselWithInTheZoneGivesTheSameCourtAndComingChange() throws {
        let clock = Clock()
        let model = try match(12, clock)
        wissel(model, clock)
        let court = model.onCourt
        let change = try #require(model.nextChange)
        for extra in [false, true] {
            model.chooseZone(try #require(change.off.first))
            model.setExtra(extra)
            wissel(model, clock)
            #expect(model.blockTitle == "Blok 3 van 12")
            #expect(model.canUndo)
            model.undo()
            #expect(model.blockTitle == "Blok 2 van 12")
            #expect(model.message == "Ongedaan gemaakt.")
            #expect(model.onCourt == court, "extra \(extra)")
            #expect(model.nextChange?.off == change.off, "extra \(extra): the plan is as before")
            #expect(model.nextChange?.on == change.on, "extra \(extra)")
        }
    }

    // MARK: - The plan on setup

    /// 11 players: 60 places leave five uneven places (6 blocks instead of 5). The five who played least before (#12, #13,
    /// #14, #15, #21, ids 6 to 10) get them.
    @Test func theNextSetupWithTheSwitchOnGivesTheSixthBlockToWhoPlayedLeast() throws {
        let seconds = (1...11).map { "\"\($0)\":\((6...10).contains($0) ? 0 : 1200)" }.joined(separator: ",")
        try Data(("{\"version\":1,\"useHistory\":false,\"clearedAt\":null,\"matches\":"
            + "[{\"id\":\"2026-11-01T10:00:00.000Z\",\"seconds\":{\(seconds)}}]}").utf8)
            .write(to: HistoryStore(directory: directory).fileURL)
        try Data(#"{"version":1,"useHistory":true,"startingFive":[1,2,3,4,5]}"#.utf8)
            .write(to: SetupStore(directory: directory).fileURL)
        let rows = setup(11).rows
        #expect(rows.count == 11)
        for row in rows {
            let blocks = ["12", "13", "14", "15", "21"].contains(row.player.number) ? 6 : 5
            let value = PlanGrid.accessibilityValue(row)
            #expect(value.hasPrefix("\(blocks) blokken"), "#\(row.player.number): \(value)")
        }
    }

    @Test func tenPlayersInBlocksOfFiveMinutesPlayFourBlocksEach() throws {
        let setup = setup(10)
        for id in 1...5 { setup.toggleStart(id) }
        setup.setSchedule("five")
        let plan = try #require(setup.plan)
        #expect(plan.blocks == 8)
        #expect(formatSeconds(plan.blockSeconds) == "5:00")
        #expect(setup.rows.count == 10)
        for row in setup.rows {
            let value = PlanGrid.accessibilityValue(row)
            #expect(row.plays.count == 8)
            #expect(value.hasPrefix("4 blokken: ") && value.hasSuffix(" · 20:00"), "#\(row.player.number): \(value)")
        }
    }
}
