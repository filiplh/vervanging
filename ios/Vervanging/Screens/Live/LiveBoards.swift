import SwiftUI
import VervangingCore

// The top of the live screen in the Wisselbord look (#174; plan decisions #49, #51; `docs/spikes/2026-redesign.md`
// › The Wisselbord look): the time board (when the coming wissel falls on the official clock, the block, and the blocks
// as an LED strip) and under it the substitution board (▼ Eruit and ▲ Erin in big jersey numbers with the names).
//
// Both are opaque content on the near-black `WisselColors.board`, never glass (decision #37), and their text sits only
// on the fills `WisselColors.textPairs` allows. The time is the scoreboard time of the coming wissel, not a countdown
// (ADR-001): it changes only when the coach taps, and nothing on the boards glows, ticks or moves on its own.

/// How the boards' numbers change after a tap (#174): with a numeric-text transition (the digits roll), or with Reduce
/// Motion on, swapped at once with no animation at all.
struct BoardMotion: Equatable {
    let reduceMotion: Bool

    var transition: ContentTransition { reduceMotion ? .identity : .numericText() }
    var animation: Animation? { reduceMotion ? nil : .snappy }

    /// What the debug probe reports, for `LiveUITests`: "swap" when the numbers change with no transition and no
    /// animation, "roll" otherwise.
    var probeValue: String { transition == .identity && animation == nil ? "swap" : "roll" }

    /// Reduce Motion as the system says, or forced on in debug builds with `VERVANGING_REDUCE_MOTION=1`, so a UI test
    /// can check the swap without changing the simulator's settings.
    static func current(systemReduceMotion: Bool) -> BoardMotion {
        #if DEBUG
        if ProcessInfo.processInfo.environment["VERVANGING_REDUCE_MOTION"] == "1" { return BoardMotion(reduceMotion: true) }
        #endif
        return BoardMotion(reduceMotion: systemReduceMotion)
    }
}

/// How big the boards are drawn. The phone has room for big numbers over the names. The Duo's inner screen
/// (#179) has the boards in a column beside the stat sheet: the same boards, with the LED strip and the heading, but with
/// smaller numbers on fewer rows, so the whole match fits the inner screen turned with In the zone open.
/// ⚠ The sizes for `.wide` were chosen by the agent and seen only in the debug canvas (plan assumption A6).
enum BoardSize: Equatable {
    case phone, wide

    /// The time's size on the time board, in points at the default text size.
    var time: CGFloat { self == .phone ? 64 : 44 }
    /// "Einde kwart" and "Laatste blok" on the time board.
    var word: CGFloat { self == .phone ? 44 : 34 }
    /// The ▼ / ▲ jersey numbers on the substitution board.
    var jersey: CGFloat { self == .phone ? 44 : 30 }
    /// The boards' inner margin.
    var padding: CGFloat { self == .phone ? 16 : 12 }
    /// The space between the parts of a board.
    var spacing: CGFloat { self == .phone ? 12 : 8 }
}

/// What the time board's big slot holds (#239): the coming wissel's time on the official clock, "Einde kwart" in the
/// last block of a quarter, "Laatste blok" in the last block of the match, and after the end "Einde match".
enum BoardSlot: Equatable {
    case time(clockSeconds: Int)
    case endQuarter
    case lastBlock
    case ended

    init(_ subTime: SubTime, ended: Bool) {
        if ended {
            self = .ended
            return
        }
        switch subTime {
        case let .sub(clockSeconds): self = .time(clockSeconds: clockSeconds)
        case .endQuarter: self = .endQuarter
        case .endMatch: self = .lastBlock
        }
    }
}

/// The time board: "Wissel op" over the time in amber, the block as "Blok 2 van 12", and the LED strip. In the last
/// block of a quarter the slot under "Wissel op" shows "Einde kwart" (amber: a time on the clock), in the last block of
/// the match "Laatste blok" and after the end "Einde match" (white: not a time). ⚠ The look of the words was chosen by
/// the agent; the spike drew only the time.
///
/// The board keeps one shape in every state (#239): the label row always reads "Wissel op", and the slot under it has
/// the height of one line of the time, whatever it holds; the words are drawn in it on one line, shrunk to fit the width
/// rather than taking a size of their own. Whether the block sits beside the time or under it is decided on a time
/// ("0:00") and on the widest block ("Blok 12 van 12"), never on what the slot holds now, so the board does not change
/// its arrangement from one block to the next either.
///
/// VoiceOver and the UI tests read the board's first part as one text, today's sentence ("Wissel op 6:40", "Einde
/// kwart", "Laatste blok", after the end "Einde match") with the identifier `live.subTime`. The block is read once,
/// from the navigation bar's title, so the board's copy of it and the strip are hidden from VoiceOver (a second text
/// "Blok 2 van 12" would also make the tests' look-up ambiguous).
struct TimeBoard: View {
    let slot: BoardSlot
    /// The sentence VoiceOver reads for the slot: "Wissel op 6:40", "Einde kwart", "Laatste blok" or "Einde match".
    let subTimeText: String
    let block: Int
    let blocks: Int
    let blocksPerQuarter: Int
    let motion: BoardMotion
    /// On the inner screen turned (`.wide`, #179) "Wissel op" sits beside the time instead of over it, and the time is
    /// smaller, so the board takes about half the height; the LED strip stays.
    var size = BoardSize.phone

    var body: some View {
        VStack(alignment: .leading, spacing: size.spacing) {
            // The block beside the time while both fit on one line; under it at the larger text sizes, so neither is
            // cut.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .lastTextBaseline, spacing: 12) {
                    time
                    blockLabel.layoutPriority(1)
                }
                VStack(alignment: .leading, spacing: 6) {
                    time
                    blockLabel
                }
            }
            strip
        }
        .padding(size.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .boardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.timeBoard")
    }

    private var time: some View {
        let label = Text("Wissel op")
            .wisselLabel(.subheadline)
            .foregroundStyle(WisselColors.boardText)
        return Group {
            if size == .wide {
                HStack(alignment: .firstTextBaseline, spacing: 8) { label.fixedSize(); bigSlot }
            } else {
                VStack(alignment: .leading, spacing: 0) { label; bigSlot }
            }
        }
        .animation(motion.animation, value: slot)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: subTimeText))
        .accessibilityAddTraits([.isHeader, .isStaticText])
        .accessibilityIdentifier("live.subTime")
    }

    /// The slot under "Wissel op": as tall as one line of the time and as wide as the board lets it be, sized by a time
    /// that is never shown, with what it holds drawn over it on the same baseline.
    private var bigSlot: some View {
        Text(verbatim: "0:00")
            .wisselBoardNumber(size: size.time)
            .lineLimit(1)
            .hidden()
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: Alignment(horizontal: .leading, vertical: .lastTextBaseline)) { slotContent }
    }

    @ViewBuilder
    private var slotContent: some View {
        switch slot {
        case let .time(clockSeconds):
            Text(verbatim: formatSeconds(clockSeconds))
                .wisselBoardNumber(size: size.time)
                .foregroundStyle(WisselColors.signal)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(motion.transition)
        case .endQuarter:
            word(Text("Einde kwart"), colour: WisselColors.signal)
        case .lastBlock:
            word(Text("Laatste blok"), colour: WisselColors.boardText)
        case .ended:
            word(Text("Einde match"), colour: WisselColors.boardText)
        }
    }

    private var strip: some View {
        LEDStrip(block: block, blocks: blocks, perQuarter: blocksPerQuarter)
    }

    /// "Einde kwart", "Laatste blok" or "Einde match" in the board's big type, on one line in the slot, shrunk to fit
    /// its width at the larger text sizes instead of wrapping (#239).
    private func word(_ text: Text, colour: Color) -> some View {
        text
            .wisselBoardNumber(size: size.word)
            .foregroundStyle(colour)
            .lineLimit(1)
            .minimumScaleFactor(0.3)
    }

    /// "Blok 2 van 12", in the room of the widest block of the match, so the board keeps its arrangement as the number
    /// grows.
    private var blockLabel: some View {
        ZStack(alignment: .topLeading) {
            Text("Blok \(blocks) van \(blocks)").hidden()
            Text("Blok \(block) van \(blocks)")
        }
        .wisselLabel(.headline)
        .foregroundStyle(WisselColors.boardText)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityHidden(true)
    }
}

/// The blocks as an LED strip: one segment per block, grouped per quarter; the blocks played dim, the current one lit
/// and a little taller, so it is told by its brightness and its height, not by its colour alone. Its height grows with
/// the text size. ⚠ Segment sizes and the dim level are judged values.
private struct LEDStrip: View {
    let block: Int
    let blocks: Int
    let perQuarter: Int

    @ScaledMetric(relativeTo: .body) private var lit: CGFloat = 8
    @ScaledMetric(relativeTo: .body) private var unlit: CGFloat = 5

    var body: some View {
        let quarters = stride(from: 1, through: blocks, by: max(1, perQuarter)).map { first in
            Array(first...min(blocks, first + max(1, perQuarter) - 1))
        }
        HStack(alignment: .center, spacing: 8) {
            ForEach(quarters, id: \.first) { quarter in
                HStack(spacing: 3) {
                    ForEach(quarter, id: \.self) { segment in
                        Capsule()
                            .fill(colour(segment))
                            .frame(height: segment == block ? lit : unlit)
                    }
                }
            }
        }
        .frame(height: lit)
        .accessibilityHidden(true)
    }

    private func colour(_ segment: Int) -> Color {
        if segment == block { return WisselColors.signal }
        if segment < block { return WisselColors.signal.opacity(0.35) }
        return WisselColors.boardText.opacity(0.16)
    }
}

/// The substitution board, as the referee holds it up: "Bij de volgende wissel", then ▼ Eruit on the left with the
/// jersey numbers in red and ▲ Erin on the right in green, each number over its player's name. In and out are told by
/// the arrow, the word and the side, never by colour alone. On the inner screen (`.wide`, #179) each number sits beside
/// its name, a little smaller, so the board takes about half the height; the heading stays, shrunk to one line where the
/// column is narrow.
///
/// The rows are kept by their place in the column, not by player, so a number that changes after a Wissel or an undo
/// rolls to the new one (or, with Reduce Motion, is swapped). Each row is one element for VoiceOver and the UI tests,
/// "#11 Hanne", with the identifier `live.off.<number>` or `live.on.<number>`; the name stays on one line, cut with …
/// where the column runs out (#152).
///
/// The board keeps one height through the match (#239): each column holds the room of `rows` rows, by default the most
/// subs a change may have (`Planner.maxSubs`), also when fewer players change, in the last block (nobody changes, so
/// both columns say "Niemand") and after the end. Only a change with more subs than that, which the sub rule allows
/// when players uit must leave, makes it taller. ⚠ Keeping the empty rows' room is the agent's reading of the issue's
/// "the substitution board's frame is the same in every state".
struct SubstitutionBoard: View {
    let off: [Player]
    let on: [Player]
    let motion: BoardMotion
    var size = BoardSize.phone
    var rows = Planner.maxSubs

    var body: some View {
        VStack(alignment: .leading, spacing: size.spacing) {
            Text("Bij de volgende wissel")
                .wisselLabel(.subheadline)
                .foregroundStyle(WisselColors.boardText)
                // The phone keeps the heading as it was (it may wrap at the largest sizes).
                .lineLimit(size == .wide ? 1 : nil)
                .minimumScaleFactor(size == .wide ? 0.7 : 1)
                .accessibilityAddTraits(.isHeader)
            HStack(alignment: .top, spacing: size == .wide ? 10 : 16) {
                column(.off)
                Rectangle()
                    .fill(WisselColors.boardText.opacity(0.2))
                    .frame(width: 1)
                    .accessibilityHidden(true)
                column(.on)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(size.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .boardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.changeBoard")
    }

    private enum Side { case off, on }

    /// The space between a column's heading and its rows, and between the rows.
    private var rowSpacing: CGFloat { size == .wide ? 2 : 8 }

    private func column(_ side: Side) -> some View {
        let players = side == .off ? off : on
        let colour = side == .off ? WisselColors.eruit : WisselColors.erin
        return VStack(alignment: .leading, spacing: rowSpacing) {
            HStack(spacing: 5) {
                Image(systemName: side == .off ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill")
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(side == .off ? "Eruit" : "Erin")
            }
            .wisselLabel(.subheadline)
            .foregroundStyle(colour)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            // The rows over the room of `rows` rows that are never shown, so the column keeps its height (#239).
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: rowSpacing) {
                    ForEach(0..<rows, id: \.self) { _ in face(number: "00", name: "Niemand", colour: colour) }
                }
                .hidden()
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: rowSpacing) {
                    if players.isEmpty {
                        Text("Niemand")
                            .font(WisselType.name(.body))
                            .foregroundStyle(WisselColors.boardText)
                    } else {
                        ForEach(Array(players.enumerated()), id: \.offset) { _, player in
                            row(player, colour: colour, id: side == .off ? "live.off" : "live.on")
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(motion.animation, value: players.map(\.id))
    }

    private func row(_ player: Player, colour: Color, id: String) -> some View {
        face(number: player.number, name: player.name, colour: colour)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: LiveModel.label(player)))
            .accessibilityIdentifier("\(id).\(player.number)")
    }

    /// A row as it is drawn: the jersey number over the name, or beside it on the inner screen turned.
    @ViewBuilder
    private func face(number: String, name: String, colour: Color) -> some View {
        let number = Text(verbatim: number)
            .foregroundStyle(colour)
            .contentTransition(motion.transition)
        let name = Text(verbatim: name)
            .font(WisselType.name(.body))
            .foregroundStyle(WisselColors.boardText)
            .lineLimit(1)
            .truncationMode(.tail)
        Group {
            if size == .wide {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    number.wisselBoardNumber(size: size.jersey).lineLimit(1).fixedSize()
                    name
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    number.wisselBoardNumber(size: size.jersey).lineLimit(1).fixedSize()
                    name
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    /// The board's surface: the near-black ``WisselColors/board`` with a hairline edge, so it reads on the black page in
    /// dark mode too.
    func boardSurface() -> some View {
        background(WisselColors.board, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(WisselColors.boardText.opacity(0.14), lineWidth: 1)
                    .accessibilityHidden(true)
            }
    }
}

#if DEBUG
/// Lets the UI tests read how the boards' numbers change (#174): an invisible element whose value is "roll" (the
/// numeric-text transition) or "swap" (Reduce Motion: no transition, no animation). Debug builds only.
struct BoardMotionProbe: View {
    let motion: BoardMotion

    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("debug.boardMotion")
            .accessibilityValue(Text(verbatim: motion.probeValue))
    }
}
#endif
