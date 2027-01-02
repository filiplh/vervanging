import Foundation
import VervangingCore

/// A match detail over the live screen (#306): the plan of this match, every player's minutes, or one player of the
/// match. Not the Spelers tab, which is the whole team and where names and numbers change.
enum LiveDetail: Hashable, Identifiable, Sendable {
    case plan
    case minutes
    /// A player of this match, by id.
    case player(Int)

    var id: Self { self }
}

/// One of the five places on the board (#306): who is there now, and who is there after the coming wissel, with the
/// coach's In the zone counted in. `next` is nil when no wissel comes: in the last block and after the end.
struct LineupPlace: Equatable, Identifiable, Sendable {
    /// The place, from 0 at the left.
    var id: Int
    var now: Player
    var next: Player?

    /// Whether the player here now goes off at the coming wissel.
    var changes: Bool { next.map { $0.id != now.id } ?? false }
}

/// What one block is for one player (#306): played, being played now, planned, or on the bench.
enum BlockMark: Equatable, Sendable {
    case played, now, planned, bench
}

/// A player's planned match total without and with the coach's In the zone or Extra minuten (#306).
struct MinutesForecast: Equatable, Identifiable, Sendable {
    var player: Player
    var before: Int
    var after: Int
    var id: Int { player.id }
    var changes: Bool { before != after }
}

/// What a player's match detail says (#306).
struct PlayerDetail: Equatable, Sendable {
    /// Where the player is in this block.
    enum Place: Equatable, Sendable { case court, bench, out }

    var player: Player
    var place: Place
    /// What the coming wissel does to them, as a sentence; nil when it does nothing.
    var coming: String?
    /// The minutes so far, as everywhere on the live screen: only the blocks already played count.
    var played: Int
    /// The minutes for the whole match by the plan as it is now, with the coach's In the zone counted in.
    var planned: Int
    /// The minutes they got through Extra minuten.
    var extra: Int
    var marks: [BlockMark]
    /// The numbers of the blocks they play or have played.
    var blocks: [Int]
}

// What the boards and the match details read. All of it comes from the engine's state, or from the state the engine
// gives for the coming wissel (`preview`); nothing here changes the match.
extension LiveModel {
    /// The five places with who is there now and after the coming wissel. Who comes on is paired with who goes off by
    /// jersey number, lowest with lowest.
    var lineup: [LineupPlace] {
        let now = places.compactMap { player($0) }
        guard state.nextChange != nil else {
            return now.enumerated().map { LineupPlace(id: $0.offset, now: $0.element) }
        }
        let next = Self.places(places, after: courtAfterTheWissel, by: players.map(\.id))
        return now.enumerated().map { place, player in
            LineupPlace(id: place, now: player, next: next.indices.contains(place) ? self.player(next[place]) : nil)
        }
    }

    /// Who goes off and who comes on at the coming wissel with the coach's In the zone counted in, by jersey number:
    /// both empty when the same five stay on, or when no wissel comes.
    var comingChange: (off: [Player], on: [Player]) {
        let changing = lineup.filter(\.changes)
        return (sorted(changing.map(\.now.id)), sorted(changing.compactMap(\.next?.id)))
    }

    /// Who is on court after the coming wissel: the engine's preview of the coach's choice, or the plan's next block.
    private var courtAfterTheWissel: [Int] {
        if let preview { return preview.onCourt }
        guard let change = state.nextChange else { return state.onCourt }
        return state.onCourt.filter { !change.off.contains($0) } + change.on
    }

    /// Who stands where once `court` is on: a player already on keeps their place, and the free places go to who comes
    /// on, by jersey number.
    static func places(_ places: [Int], after court: [Int], by order: [Int]) -> [Int] {
        let byNumber = order.filter { court.contains($0) }
        guard places.count == court.count else { return byNumber }
        var coming = byNumber.filter { !places.contains($0) }[...]
        // By the jersey number of who leaves, so the same two always change places, whichever way the change goes.
        let leaving = order.filter { places.contains($0) && !court.contains($0) }
        let taker = Dictionary(leaving.compactMap { player in coming.popFirst().map { (player, $0) } },
                               uniquingKeysWith: { a, _ in a })
        return places.map { taker[$0] ?? $0 }
    }

    /// The places in a match opened from storage: the basisvijf by jersey number, then every change of the plan up to
    /// this block, and who came on for a player uit in it.
    static func places(in state: MatchState, by order: [Int]) -> [Int] {
        var places = order.filter { state.grid[0].contains($0) }
        for court in state.grid.prefix(state.block).dropFirst() { places = self.places(places, after: court, by: order) }
        return places.map { place in state.replaced.first { $0.starter == place }?.replacement ?? place }
    }

    // MARK: - The plan

    /// The plan of this match as it is now, with the coach's In the zone counted in.
    private var plannedGrid: [[Int]] { preview?.grid ?? state.grid }

    /// The plan's rows, by jersey number: the blocks each player has played or plays by the plan, and the minutes that
    /// makes for the whole match.
    var planRows: [PlanRow] {
        players.map { player in
            let plays = plannedGrid.map { $0.contains(player.id) }
            return PlanRow(player: player, plays: plays, seconds: plays.filter { $0 }.count * state.blockSeconds)
        }
    }

    /// What each block is for this player: played up to the block before this one (after the end, every block), now, and
    /// planned after it.
    func marks(_ player: Player) -> [BlockMark] {
        let played = state.ended ? state.blocks : state.block - 1
        return plannedGrid.enumerated().map { index, court in
            guard court.contains(player.id) else { return .bench }
            return index < played ? .played : index == played ? .now : .planned
        }
    }

    /// Whose planned minutes the coach's choice is about: who stays on, who stays on the bench, and everyone else whose
    /// match total it changes, by jersey number. Empty without a choice.
    var forecast: [MinutesForecast] {
        guard let zone, let preview else { return [] }
        func seconds(_ grid: [[Int]], _ player: Player) -> Int {
            grid.filter { $0.contains(player.id) }.count * state.blockSeconds
        }
        let all = players.map { player in
            MinutesForecast(player: player, before: seconds(state.grid, player), after: seconds(preview.grid, player))
        }
        return [zone.keep, zone.bench].compactMap { id in all.first { $0.id == id } }
            + all.filter { $0.changes && $0.id != zone.keep && $0.id != zone.bench }
    }

    /// The planned minutes the coach's choice changes, by number: "Speeltijd: #4 16:40 → 20:00 · #12 16:40 → 13:20", or
    /// that it changes none. Nil without a choice.
    var forecastText: String? {
        guard !forecast.isEmpty else { return nil }
        let changed = forecast.filter(\.changes)
        guard !changed.isEmpty else { return Self.sameMinutes }
        // No-break spaces, so a line never ends between a player's old and new minutes.
        let list = changed.map { "#\($0.player.number)\u{A0}\(formatSeconds($0.before))\u{A0}→\u{A0}\(formatSeconds($0.after))" }
        return String(localized: "Speeltijd: \(list.joined(separator: " · "))")
    }

    /// ``forecastText`` as VoiceOver reads it, with the names.
    var forecastSpoken: String? {
        guard !forecast.isEmpty else { return nil }
        let changed = forecast.filter(\.changes)
        guard !changed.isEmpty else { return Self.sameMinutes }
        return String(localized: "Speeltijd: \(changed.map(Self.spoken).joined(separator: ", "))")
    }

    /// "#4 Lotte van 16:40 naar 20:00", or "#4 Lotte blijft op 16:40".
    static func spoken(_ line: MinutesForecast) -> String {
        line.changes
            ? String(localized: "\(label(line.player)) van \(formatSeconds(line.before)) naar \(formatSeconds(line.after))")
            : String(localized: "\(label(line.player)) blijft op \(formatSeconds(line.after))")
    }

    private static var sameMinutes: String { String(localized: "Iedereen houdt de geplande speeltijd.") }

    // MARK: - One player

    /// What a player's match detail shows; nil for a player who is not in this match.
    func playerDetail(_ id: Int) -> PlayerDetail? {
        guard let player = player(id), let row = minutes.first(where: { $0.id == id }) else { return nil }
        let marks = marks(player)
        let blocks = marks.indices.filter { marks[$0] != .bench }.map { $0 + 1 }
        return PlayerDetail(player: player, place: row.out ? .out : row.onCourt ? .court : .bench, coming: coming(player),
                            played: row.seconds, planned: blocks.count * state.blockSeconds,
                            extra: state.extraSeconds[id] ?? 0, marks: marks, blocks: blocks)
    }

    /// What the coming wissel does to this player, with the coach's In the zone counted in.
    private func coming(_ player: Player) -> String? {
        if zone?.keep == player.id { return String(localized: "Blijft op het veld.") }
        if zone?.bench == player.id { return String(localized: "Blijft op de bank.") }
        let change = comingChange
        if change.off.contains(player) { return String(localized: "Gaat eruit bij de volgende wissel.") }
        if change.on.contains(player) { return String(localized: "Komt erin bij de volgende wissel.") }
        return nil
    }

    /// Whether the player's detail offers In the zone: they are due off at the coming wissel and can stay on.
    func canStayOn(_ player: Player) -> Bool { isRunning && zoneCandidates.contains(player) }
}
