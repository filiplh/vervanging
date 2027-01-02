import SwiftUI
import VervangingCore

// The top of the live screen in the Wisselbord look (#174; plan decisions #49, #51; `docs/spikes/2026-redesign.md`
// › The Wisselbord look): the time board (when the coming wissel falls on the official clock, the quarter, the block, and
// the blocks as an LED strip) and under it the lineup board (Op het veld and Na de wissel, five numbered jerseys each, with
// ▼ Eruit and ▲ Erin on who changes, #306).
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
/// a smaller time and smaller jerseys, so the whole match fits the inner screen turned with In the zone open. `compact` is
/// the phone's lineup board where the full one would reach under the Wissel bar, as on the Duo's outer screen (#260).
/// ⚠ The sizes for `.wide` were chosen by the agent and seen only in the debug canvas (plan assumption A6).
enum BoardSize: Equatable {
    case phone, compact, wide

    /// The time's size on the time board, in points at the default text size.
    var time: CGFloat { self == .wide ? 44 : 64 }
    /// "Einde kwart" and "Laatste blok" on the time board.
    var word: CGFloat { self == .wide ? 34 : 44 }
    /// The jerseys on the lineup board.
    var jersey: CGFloat { self == .phone ? 46 : self == .compact ? 38 : 34 }
    /// The boards' inner margin.
    var padding: CGFloat { self == .wide ? 10 : 16 }
    /// The space between the parts of a board.
    var spacing: CGFloat { self == .wide ? 6 : self == .compact ? 8 : 12 }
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

/// The time board: "Wissel op" over the time in amber, the quarter over the block ("Kwart 1", "Blok 2 van 12", #306: the
/// title with them scrolls out of view on the Duo's outer screen), and the LED strip. In the last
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
/// kwart", "Laatste blok", after the end "Einde match") with the identifier `live.subTime`. The block is read from the
/// navigation bar's title, so the board's copy of it and of the quarter is hidden from VoiceOver (a second text
/// "Blok 2 van 12" would also make the tests' look-up ambiguous). The LED strip is one element of its own (#180), "Blokken" with the value
/// "blok 2 van 12, kwart 1" (`live.ledStrip`).
struct TimeBoard: View {
    let slot: BoardSlot
    /// The sentence VoiceOver reads for the slot: "Wissel op 6:40", "Einde kwart", "Laatste blok" or "Einde match".
    let subTimeText: String
    /// "kwart 1".
    let quarterText: String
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

    /// "Kwart 1" over "Blok 2 van 12", the block in the room of the widest block of the match, so the board keeps its
    /// arrangement as the number grows.
    private var blockLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: quarterText).wisselLabel(.subheadline)
            ZStack(alignment: .topLeading) {
                Text("Blok \(blocks) van \(blocks)").hidden()
                Text("Blok \(block) van \(blocks)")
            }
            .wisselLabel(.headline)
        }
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
        // One element for VoiceOver (#180): "Blokken", then what the strip shows, "blok 2 van 12, kwart 1". In lower
        // case, so it never reads the same as the title "Blok 2 van 12", which the UI tests look up by its text.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Blokken"))
        .accessibilityValue(Text(Self.spoken(block: block, blocks: blocks, perQuarter: perQuarter)))
        .accessibilityIdentifier("live.ledStrip")
    }

    /// What VoiceOver reads after "Blokken": the lit block, the number of blocks and the lit block's quarter.
    static func spoken(block: Int, blocks: Int, perQuarter: Int) -> String {
        let quarter = (max(1, block) - 1) / max(1, perQuarter) + 1
        return String(localized: "blok \(block) van \(blocks), kwart \(quarter)")
    }

    private func colour(_ segment: Int) -> Color {
        if segment == block { return WisselColors.signal }
        if segment < block { return WisselColors.signal.opacity(0.35) }
        return WisselColors.boardText.opacity(0.16)
    }
}

/// The lineup board (#306, the owner's approved proposal): under "Bij de volgende wissel" and the way to the plan, Op het
/// veld with the five on court now and Na de wissel with the five after it, each a numbered jersey over the player's name.
/// A place keeps its player from one lineup to the next and from block to block, so only who changes changes. Who goes
/// off is red with a ▼, who comes on green with a ▲, and the heading of each lineup lists their numbers after "▼ Eruit"
/// and "▲ Erin": told by the arrow, the word and the number, never by colour alone. With In the zone chosen, Na de wissel
/// is the five the coach's choice gives.
///
/// Where nobody changes, and in the last block, a sentence takes the place of Na de wissel, so the board never suggests a
/// wissel that does not come. After the end a sentence takes the place of both.
///
/// The board keeps one height through the match (#239): five places in both lineups, which keep their room, unseen, where a
/// sentence takes their place. The places are kept by their position, not by player, so a number that changes after a
/// Wissel or an undo rolls to the new one (or, with Reduce Motion, is swapped).
///
/// A name stays on one line, cut with … where the place runs out, and its number is always whole (the owner's choice in
/// #152); VoiceOver reads the whole name, and a tap on the jersey opens the player's match detail, with the whole name.
/// The numbers after "▼ Eruit" and "▲ Erin" are read with the name too (`live.off.<number>`, `live.on.<number>`); the
/// jerseys are `live.court.<number>` and `live.next.<number>`.
///
/// At the accessibility text sizes, where a name under a jersey was cut to a letter or two, the places stand under each
/// other, each jersey beside its name. ⚠ That arrangement is the agent's choice.
struct LineupBoard: View {
    /// Where the match is, for what Na de wissel says when nobody changes.
    enum Stage: Equatable { case playing, lastBlock, ended }

    let places: [LineupPlace]
    let off: [Player]
    let on: [Player]
    let stage: Stage
    let motion: BoardMotion
    var size = BoardSize.phone
    /// Opens a player's match detail.
    var onPlayer: (Player) -> Void = { _ in }
    /// Opens the plan.
    var onPlan: () -> Void = {}

    @Environment(\.dynamicTypeSize) private var typeSize

    private var stacked: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        VStack(alignment: .leading, spacing: size.spacing) {
            heading
            lineups
        }
        // After the end a sentence takes the place of both lineups, and their room stays (#307 is about the result).
        .opacity(stage == .ended ? 0 : 1)
        .accessibilityHidden(stage == .ended)
        .allowsHitTesting(stage != .ended)
        .overlay(alignment: .topLeading) {
            if stage == .ended { sentence(Text("De match is gespeeld.")) }
        }
        .padding(size.padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .boardSurface()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.changeBoard")
    }

    /// "Bij de volgende wissel" and the Plan control.
    private var heading: some View {
        HStack(alignment: .center, spacing: 8) {
            Text("Bij de volgende wissel")
                .wisselLabel(.subheadline)
                .foregroundStyle(WisselColors.boardText)
                // On one line, shrunk, up to the accessibility sizes; there it wraps, so it is not cut (#180).
                .lineLimit(stacked ? nil : 1)
                .minimumScaleFactor(stacked ? 1 : 0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            planButton
        }
    }

    /// The way to the plan: 44 pt tall to the finger, and as tall as its text to the eye, so it costs the board no row.
    private var planButton: some View {
        Button(action: onPlan) {
            HStack(spacing: 4) {
                Text("Plan").font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right").imageScale(.small).fontWeight(.semibold)
            }
            .foregroundStyle(WisselColors.boardText)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .overlay(Capsule().strokeBorder(WisselColors.boardText.opacity(0.5), lineWidth: 1))
            .fixedSize()
            .contentShape([.interaction, .accessibility], TallerTarget(outset: 9))
            // The outline reaches into the board's margin and the gap under it, so the heading's row is as tall as its text.
            .padding(.vertical, -4)
        }
        .buttonStyle(BoardButtonStyle())
        .accessibilityLabel(Text("Plan"))
        .accessibilityHint(Text("Toont wie elk blok speelt."))
        .accessibilityIdentifier("live.plan")
    }

    private var lineups: some View {
        VStack(alignment: .leading, spacing: size.spacing) {
            Lineup(title: Text("Op het veld"), side: .off, places: places, changing: off, motion: motion, size: size,
                   identifier: "live.court", onPlayer: onPlayer)
            Rectangle()
                .fill(WisselColors.boardText.opacity(0.2))
                .frame(height: 1)
                .accessibilityHidden(true)
            // The room of Na de wissel, kept when a sentence takes its place.
            Lineup(title: Text("Na de wissel"), side: .on, places: places, changing: on, motion: motion, size: size,
                   identifier: "live.next", onPlayer: onPlayer)
                .opacity(showsNext ? 1 : 0)
                .accessibilityHidden(!showsNext)
                .allowsHitTesting(showsNext)
                .overlay(alignment: .topLeading) {
                    if !showsNext {
                        sentence(stage == .playing ? Text("Dezelfde vijf blijven op het veld.")
                            : Text("Geen wissel meer in deze match."))
                    }
                }
        }
    }

    private var showsNext: Bool { stage == .playing && !on.isEmpty }

    private func sentence(_ text: Text) -> some View {
        text
            .font(WisselType.name(.body))
            .foregroundStyle(WisselColors.boardText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("live.noChange")
    }
}

/// One lineup on the board: its name, who changes in it, and its five places.
private struct Lineup: View {
    enum Side {
        case off, on

        var colour: Color { self == .off ? WisselColors.eruit : WisselColors.erin }
        var symbol: String { self == .off ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill" }
    }

    let title: Text
    let side: Side
    let places: [LineupPlace]
    /// Who goes off, or who comes on.
    let changing: [Player]
    let motion: BoardMotion
    let size: BoardSize
    /// What the jerseys' identifiers start with.
    let identifier: String
    let onPlayer: (Player) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var scaledJersey: CGFloat = 40

    private var stacked: Bool { typeSize.isAccessibilitySize }
    private var numberFont: Font { WisselType.number(size == .wide ? .headline : .title3) }

    var body: some View {
        VStack(alignment: .leading, spacing: stacked ? 8 : size == .wide ? 3 : size == .compact ? 4 : 6) {
            // A headline, not the label look: the UI tests take the height of "Op het veld" as one line of body text
            // (#152).
            let title = title.font(.headline).foregroundStyle(WisselColors.boardText).accessibilityAddTraits(.isHeader)
            if typeSize >= .xxLarge {
                VStack(alignment: .leading, spacing: 2) {
                    title
                    changes
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    title.fixedSize()
                    Spacer(minLength: 0)
                    changes
                }
            }
            if stacked {
                VStack(alignment: .leading, spacing: 4) { ForEach(places) { place($0) } }
            } else {
                HStack(alignment: .top, spacing: 0) { ForEach(places) { place($0) } }
            }
        }
    }

    /// "▼ Eruit 4 7" or "▲ Erin 12 13": the arrow, the word and the numbers, on one line of one height however many they
    /// are, and with nobody too.
    private var changes: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: side.symbol).imageScale(.small).accessibilityHidden(true)
                Text(side == .off ? "Eruit" : "Erin")
            }
            .wisselLabel(.subheadline)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(Array(changing.enumerated()), id: \.offset) { _, player in
                Text(verbatim: player.number)
                    .font(numberFont)
                    .contentTransition(motion.transition)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: LiveModel.label(player)))
                    .accessibilityIdentifier("\(side == .off ? "live.off" : "live.on").\(player.number)")
            }
            // A number's height, kept with nobody too.
            if changing.isEmpty { Text(verbatim: "0").font(numberFont).accessibilityHidden(true) }
        }
        .lineLimit(1)
        .foregroundStyle(side.colour)
        .opacity(changing.isEmpty ? 0 : 1)
        .accessibilityHidden(changing.isEmpty)
        .animation(motion.animation, value: changing.map(\.id))
    }

    /// One place of a lineup: the jersey with its number over (at the accessibility sizes, beside) the name, red with a ▼
    /// or green with a ▲ when the player changes.
    private func place(_ place: LineupPlace) -> some View {
        let player = side == .off ? place.now : place.next ?? place.now
        let changes = place.changes
        // Beside its name at the accessibility sizes the jersey grows with the text, up to the height of a name.
        let jerseySize = stacked ? min(64, scaledJersey) : size.jersey
        let jersey = JerseyMark(number: player.number, size: jerseySize)
            .contentTransition(motion.transition)
            .foregroundStyle(changes ? side.colour : WisselColors.boardText)
            .overlay(alignment: .topLeading) {
                // In the corner beside the shirt's shoulder, which the drawing leaves free.
                Image(systemName: side.symbol)
                    .font(.system(size: jerseySize * 0.24))
                    .foregroundStyle(side.colour)
                    .offset(x: -jerseySize * 0.1)
                    .opacity(changes ? 1 : 0)
            }
        let name = Text(verbatim: player.name)
            .font(WisselType.name(stacked ? .body : .footnote))
            .fontWeight(changes ? .semibold : .regular)
            .foregroundStyle(WisselColors.boardText)
            .lineLimit(1)
            .truncationMode(.tail)
        return Button { onPlayer(player) } label: {
            Group {
                if stacked {
                    HStack(spacing: 12) {
                        jersey.padding(.leading, jerseySize * 0.1)
                        name.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(spacing: 2) {
                        jersey
                        name.padding(.horizontal, 2)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(BoardButtonStyle())
        .animation(motion.animation, value: player.id)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: LiveModel.label(player)))
        .accessibilityValue(!changes ? Text(verbatim: "") : side == .off ? Text("Eruit") : Text("Erin"))
        .accessibilityHint(Text("Toont de match van deze speler."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("\(identifier).\(player.number)")
    }
}

/// The five after the coming wissel on a board of their own (#306): in the plan's match detail, for the coach's In the
/// zone before Wissel plays it.
struct LineupPreview: View {
    let places: [LineupPlace]
    let on: [Player]
    let onPlayer: (Player) -> Void

    var body: some View {
        Lineup(title: Text("Na de wissel"), side: .on, places: places, changing: on, motion: BoardMotion(reduceMotion: true),
               size: .compact, identifier: "live.preview", onPlayer: onPlayer)
            .padding(BoardSize.wide.padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .boardSurface()
            .accessibilityElement(children: .contain)
    }
}

/// A control on the near-black board: pressed it dims for a moment.
private struct BoardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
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
