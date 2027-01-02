import SwiftUI

/// The plan as a board of LED strips (decision #7, in the Wisselbord look of plan decision #49, #176, #240): one row
/// per player (the basisvijf first, a line under them), each with the same strip of one segment per block as the live
/// time board (#174), the quarters set apart, a lit segment for each block played and the planned minutes at the end of
/// the row. Tapping a row picks the player for a swap (`planGrid` in `public/js/setup.js`).
///
/// The board is opaque content on the page, not glass (plan decision #37): near black in light and dark mode, with a
/// hairline edge so it reads on black. Text on it is ``WisselColors/boardText``; the lit segments are LED amber, as the
/// blocks are the app's measure of time (ADR-001). ⚠ Amber for a played block follows the spike's proof; decision
/// #49 keeps amber for time, and reading a played block as time is the agent's call.
///
/// Every block's segment has the same width (``segmentSlots(width:blocks:perQuarter:scale:)``), with the time board's
/// gaps: 3 pt between blocks, 8 pt between quarters, so blocks played one after the other read as one stint. A played
/// block is a lit amber segment the strip's full height, a block on the bench a thin dim one, so the two differ by fill
/// and thickness as well as by colour. ⚠ The heights and the dim level are the agent's judged values, as on the time
/// board. On the phone each row is a tap target of 44 pt: its own frame is 36 pt (the UI tests read that as "on one
/// line") and its target reaches 4 pt into the gap above and below it.
///
/// On the Duo's inner screen (#179) the setup gives the grid a smaller `pitch` when that is what it takes to show the
/// whole plan without scrolling: the gaps shrink first, then the rows (``metrics(pitch:)``, ``pitch(fitting:rows:)``).
/// ⚠ Below 44 pt a row is still a target as wide as the plan, but less tall than the touch-target guideline asks; the
/// agent's trade for a plan in view at once, seen only in the debug canvas (plan assumption A6).
///
/// At the accessibility text sizes each row puts the name and the minutes on one line above its strip, so neither is
/// cut away by fixed columns (#200).
///
/// During a match the same board shows the plan as it is now, with the block being played outlined over all its rows
/// (#306); there a row opens its player's match detail.
struct PlanGrid: View {
    let rows: [PlanRow]
    let blocks: Int
    let blocksPerQuarter: Int
    let starters: Int
    let selected: Int?
    let onTap: (Int) -> Void
    /// The distance from one row to the next: the row's own height plus the gap under it, which is also the row's tap
    /// target. 44 pt on the phone.
    var pitch: CGFloat = PlanGrid.fullPitch
    /// The block being played (1-based), outlined (#306); nil on setup, where no block is.
    var currentBlock: Int?
    /// The name column's width, wider where the plan has the room (the match's plan on the inner screen, #306).
    var nameWidth: CGFloat = 92
    /// What the identifiers of the grid, its block numbers and its rows start with.
    var identifier = "setup"

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.displayScale) private var displayScale
    /// Room for "16:40" on one line, growing with the text (40 pt at the default size).
    @ScaledMetric(relativeTo: .footnote) private var minWidth: CGFloat = 40
    /// A lit segment's height and a bench segment's, growing with the text (the time board's strip grows the same way);
    /// capped, so a row at the accessibility sizes keeps a strip, not a wall of bars.
    @ScaledMetric(relativeTo: .footnote) private var litHeight: CGFloat = 8
    @ScaledMetric(relativeTo: .footnote) private var benchHeight: CGFloat = 3

    /// The gaps of the live time board's LED strip (`LEDStrip` in `LiveBoards.swift`, #174): between two blocks of a
    /// quarter, and between two quarters.
    nonisolated static let segmentGap: CGFloat = 3
    nonisolated static let quarterGap: CGFloat = 8

    /// A row's own height and the gap between rows at full size: together one 44 pt tap target per row.
    nonisolated static let fullPitch = AttendanceTable.lineHeight + 2 * AttendanceTable.targetOutset
    /// The least pitch the inner screen may give a row: a row of 24 pt still holds the jersey number, the name and a lit
    /// dot on one line at the default text size, with a 2 pt gap for the line between rows.
    nonisolated static let leastPitch: CGFloat = 26
    private nonisolated static let leastGap: CGFloat = 2

    /// A row's own height and the gap under it at this pitch: the gap shrinks from 8 pt to 2 pt first, then the row
    /// from 36 pt; never below ``leastPitch``.
    nonisolated static func metrics(pitch: CGFloat) -> (row: CGFloat, gap: CGFloat) {
        let pitch = min(fullPitch, max(leastPitch, pitch))
        let gap = min(fullPitch - AttendanceTable.lineHeight, max(leastGap, pitch - AttendanceTable.lineHeight))
        return (pitch - gap, gap)
    }

    /// The height `rows` rows take at this pitch: every row, and the gaps between them (none after the last).
    nonisolated static func rowsHeight(pitch: CGFloat, rows: Int) -> CGFloat {
        guard rows > 0 else { return 0 }
        let (row, gap) = metrics(pitch: pitch)
        return CGFloat(rows) * row + CGFloat(rows - 1) * gap
    }

    /// The largest pitch, from ``leastPitch`` to the full 44 pt in half points, at which `rows` rows fit in `height`.
    /// When even the least pitch does not fit, the least pitch: the plan then scrolls.
    nonisolated static func pitch(fitting height: CGFloat, rows: Int) -> CGFloat {
        var pitch = fullPitch
        while pitch > leastPitch, rowsHeight(pitch: pitch, rows: rows) > height { pitch -= 0.5 }
        return pitch
    }

    /// The room the gaps of a strip take: ``segmentGap`` between two blocks of a quarter, ``quarterGap`` between quarters.
    nonisolated static func gapsWidth(blocks: Int, perQuarter: Int) -> CGFloat {
        guard blocks > 0 else { return 0 }
        let quarters = (blocks + max(1, perQuarter) - 1) / max(1, perQuarter)
        return CGFloat(quarters - 1) * quarterGap + CGFloat(blocks - quarters) * segmentGap
    }

    /// Where each block's segment sits in a strip `width` points wide, left to right: its left edge and its width. Every
    /// segment is equally wide, a whole number of pixels at the screen's `scale`, with ``segmentGap`` between two blocks
    /// and ``quarterGap`` between two quarters; the few pixels left over are split before and after the strip, so it
    /// stays centred. The block numbers over the strips use the same slots, so each number stands over its segments.
    nonisolated static func segmentSlots(width: CGFloat, blocks: Int, perQuarter: Int, scale: CGFloat)
        -> [(x: CGFloat, width: CGFloat)] {
        guard blocks > 0 else { return [] }
        let perQuarter = max(1, perQuarter)
        let scale = max(1, scale)
        let gaps = gapsWidth(blocks: blocks, perQuarter: perQuarter)
        let segment = max(0, ((width - gaps) / CGFloat(blocks) * scale).rounded(.down) / scale)
        let used = CGFloat(blocks) * segment + gaps
        var x = max(0, ((width - used) / 2 * scale).rounded(.down) / scale)
        return (0..<blocks).map { b in
            if b > 0 { x += b % perQuarter == 0 ? quarterGap : segmentGap }
            defer { x += segment }
            return (x, segment)
        }
    }
    /// How much narrower than its segment a block number is laid out at the accessibility sizes, split over its two
    /// sides: with the 3 pt gap, at least 7 pt between two numbers (#180). ⚠ The value is the agent's choice.
    nonisolated static let accessibleNumberInset: CGFloat = 4
    /// The board's inner margin, and the corner of the board and of a picked row.
    private static let inset: CGFloat = 10
    private static let corner: CGFloat = 16

    /// The name and the minutes on their own line above the dots.
    private var stacked: Bool { typeSize.isAccessibilitySize }

    /// The row's height and gap at this grid's pitch.
    private var metrics: (row: CGFloat, gap: CGFloat) { Self.metrics(pitch: pitch) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index > 0 {
                    // The line under the basisvijf stands out; the others are hairlines.
                    let underStarters = index == starters
                    Rectangle()
                        .fill(WisselColors.boardText.opacity(underStarters ? 0.55 : 0.14))
                        .frame(height: underStarters ? 1.5 : 0.5)
                        .frame(height: stacked ? Self.metrics(pitch: Self.fullPitch).gap : metrics.gap)
                        // The line sits inside the rows' tap targets, so it must not take their taps.
                        .allowsHitTesting(false)
                }
                rowView(row)
            }
        }
        .overlay { if let currentBlock, !stacked { blockOutline(currentBlock) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Plan: spelers per blok, met de geplande minuten"))
        .accessibilityIdentifier("\(identifier).grid")
        .padding(Self.inset)
        .background(WisselColors.board, in: .rect(cornerRadius: Self.corner))
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner)
                .strokeBorder(WisselColors.muted.opacity(0.45), lineWidth: 0.5)
        }
    }

    /// The outline round the block being played, from its number down to the last row's segment: white, half in the gaps
    /// beside the block. At the accessibility sizes, where the names stand between the strips, each row outlines its own
    /// segment instead (``outlined(_:_:)``).
    private func blockOutline(_ block: Int) -> some View {
        GeometryReader { proxy in
            let strip = proxy.size.width - 2 * Self.rowInset - nameWidth - minWidth
            let slots = Self.segmentSlots(width: strip, blocks: blocks, perQuarter: blocksPerQuarter, scale: displayScale)
            if slots.indices.contains(block - 1) {
                let slot = slots[block - 1]
                RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(WisselColors.boardText, lineWidth: 1.5)
                    .frame(width: slot.width + 2 * Self.outlineReach)
                    .offset(x: Self.rowInset + nameWidth + slot.x - Self.outlineReach)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// How far the outline reaches into the gap on each side of its block.
    private static let outlineReach: CGFloat = 2.5
    /// The side margin inside the header and every row.
    private static let rowInset: CGFloat = 6

    /// At the accessibility sizes: the cell of the block being played with its own outline.
    @ViewBuilder
    private func outlined(_ block: Int, _ cell: some View) -> some View {
        if stacked, currentBlock == block + 1 {
            cell.padding(.vertical, 3).overlay {
                RoundedRectangle(cornerRadius: 4).strokeBorder(WisselColors.boardText, lineWidth: 1.5)
                    .padding(.horizontal, -Self.outlineReach)
            }
        } else {
            cell
        }
    }

    @ViewBuilder
    private var header: some View {
        Group {
            if stacked {
                VStack(spacing: 2) {
                    HStack {
                        Text("Speler")
                        Spacer(minLength: 8)
                        Text("Min")
                    }
                    blockNumbers
                }
            } else {
                HStack(spacing: 0) {
                    Text("Speler").frame(width: nameWidth, alignment: .leading)
                    blockNumbers
                    Text("Min").frame(width: minWidth, alignment: .trailing)
                }
            }
        }
        .wisselLabel(.caption2)
        .foregroundStyle(WisselColors.boardText)
        .padding(.horizontal, Self.rowInset)
        .padding(.bottom, 6)
    }

    /// The block numbers, in the label type but without its tracking, which would run "10 11 12" together, each centred
    /// over its block's segments. A number may take its segment's width and the gap to the next one, so two numbers never
    /// meet; where that is narrower than the number (the accessibility sizes, or the Duo's inner screen upright, #179)
    /// it shrinks to fit, down to 40 %, instead of running into its neighbour or being cut to "…".
    ///
    /// At the accessibility sizes a number takes its segment's width less ``accessibleNumberInset``, not the gap: taking
    /// the gap too, the numbers shrank only to the width of segment and gap, so on the inner screen upright at
    /// Accessibility L "10", "11" and "12" touched and read as "101112" (#180). Now at least the gap and the inset lie
    /// between two numbers, each still centred over its segments. At XXL and XXXL a
    /// number keeps to its segment (#306): there "10", "11" and "12" touched on the phone. Up to XL they are as before.
    private var blockNumbers: some View {
        blockCells(spill: stacked ? -Self.accessibleNumberInset : typeSize >= .xxLarge ? 0 : Self.segmentGap) { b in
            Text(verbatim: "\(b + 1)").tracking(0).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.4)
                .accessibilityIdentifier("\(identifier).block.\(b + 1)")
        }
    }

    private func rowView(_ row: PlanRow) -> some View {
        let isSelected = row.id == selected
        // One line: the rugnummer in full, the name cut with … where the room runs out (#152).
        let name = HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(verbatim: row.player.number)
                .font(WisselType.number(.subheadline))
                .fixedSize()
            Text(verbatim: row.player.name)
                .font(WisselType.name(.footnote))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        let minutes = Text(verbatim: formatSeconds(row.seconds))
            .font(WisselType.number(.footnote))
            .lineLimit(1)
        let strip = blockCells { b in outlined(b, segment(lit: row.plays[b])) }
        return Button {
            onTap(row.id)
        } label: {
            Group {
                if stacked {
                    VStack(spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            name
                            Spacer(minLength: 0)
                            minutes.fixedSize()
                        }
                        strip
                    }
                    .padding(.vertical, 4)
                } else {
                    HStack(spacing: 0) {
                        name.frame(width: nameWidth, alignment: .leading)
                        strip
                        minutes.frame(width: minWidth, alignment: .trailing)
                    }
                }
            }
            .foregroundStyle(WisselColors.boardText)
            .padding(.horizontal, Self.rowInset)
            // At full pitch (the phone) a row grows with its text as before; a smaller pitch holds it to its height. At
            // the accessibility sizes the stacked row takes the height it needs and the pitch does not apply.
            .frame(minHeight: stacked ? AttendanceTable.lineHeight : metrics.row,
                   maxHeight: stacked || pitch >= Self.fullPitch ? nil : metrics.row)
            // A picked row: an outline on the plain board, so its text stays on the board fill (an allowed pair) and the
            // pick shows by shape, not by a shade.
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(WisselColors.boardText, lineWidth: 2)
                }
            }
            .contentShape(.interaction, TallerTarget(outset: stacked ? AttendanceTable.targetOutset : metrics.gap / 2))
            .contentShape(.accessibility, Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "#\(row.player.number) \(row.player.name)"))
        .accessibilityValue(Text(Self.accessibilityValue(row)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("\(identifier).row.\(row.player.number)")
    }

    /// One block's segment, as wide as its slot: lit amber and the strip's full height when the player plays it, thin
    /// and dim on the bench, centred on the same line.
    private func segment(lit: Bool) -> some View {
        let full = min(litHeight, 16)
        return LEDSegment()
            .fill(lit ? WisselColors.signal : WisselColors.boardText.opacity(0.3))
            .frame(height: lit ? full : min(benchHeight, 6))
            .frame(height: full)
    }

    /// The blocks in their slots (``segmentSlots(width:blocks:perQuarter:scale:)``), the strip as wide as the room it
    /// gets. A cell is proposed its slot's width plus `spill`, centred on the slot.
    private func blockCells(spill: CGFloat = 0, @ViewBuilder _ cell: @escaping (Int) -> some View) -> some View {
        SegmentLayout(blocks: blocks, perQuarter: blocksPerQuarter, scale: displayScale, spill: spill) {
            ForEach(0..<blocks, id: \.self) { b in cell(b) }
        }
        .frame(maxWidth: .infinity)
    }

    /// What VoiceOver reads for a row, and what the UI tests check: the blocks the player plays and the minutes,
    /// "5 blokken: 1, 2, 5, 6, 9 · 16:40". ⚠ New copy: the web app reads "speelt" or "bank" per cell instead.
    static func accessibilityValue(_ row: PlanRow) -> String {
        let played = row.plays.indices.filter { row.plays[$0] }.map { String($0 + 1) }
        return String(localized: "\(played.count) blokken: \(played.joined(separator: ", ")) · \(formatSeconds(row.seconds))")
    }
}

/// One segment of a plan strip: a capsule, as on the time board, where the segment is wide (the phone), and a bar with
/// rounded corners where it is narrow (the Duo's inner screen upright), so a narrow lit segment does not come out round
/// and read as a dot again. ⚠ The corner rule is the agent's judged choice.
struct LEDSegment: Shape {
    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: Self.cornerRadius(rect.size), style: .continuous).path(in: rect)
    }

    /// Half the height (a capsule), but never more than a third of the width.
    static func cornerRadius(_ size: CGSize) -> CGFloat {
        max(0, min(size.height / 2, size.width / 3))
    }
}

/// Lays out one cell per block in the slots of ``PlanGrid/segmentSlots(width:blocks:perQuarter:scale:)``: as wide as it
/// is offered, as tall as its tallest cell. Each cell is offered its slot's width plus `spill` (less, when `spill` is
/// negative, never below zero) and centred on its slot,
/// so every segment comes out the same size, whatever the column (#240).
struct SegmentLayout: Layout {
    let blocks: Int
    let perQuarter: Int
    let scale: CGFloat
    var spill: CGFloat = 0

    /// The width asked for when the parent leaves it open: a slot of 12 pt per block.
    private var idealWidth: CGFloat {
        CGFloat(blocks) * 12 + PlanGrid.gapsWidth(blocks: blocks, perQuarter: perQuarter)
    }

    private func width(_ proposal: ProposedViewSize) -> CGFloat {
        guard let width = proposal.width, width.isFinite else { return idealWidth }
        return width
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = width(proposal)
        let slots = PlanGrid.segmentSlots(width: width, blocks: blocks, perQuarter: perQuarter, scale: scale)
        let height = zip(subviews, slots).map { subview, slot in
            subview.sizeThatFits(ProposedViewSize(width: max(0, slot.width + spill), height: proposal.height)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let slots = PlanGrid.segmentSlots(width: bounds.width, blocks: blocks, perQuarter: perQuarter, scale: scale)
        for (subview, slot) in zip(subviews, slots) {
            subview.place(at: CGPoint(x: bounds.minX + slot.x + slot.width / 2, y: bounds.midY), anchor: .center,
                          proposal: ProposedViewSize(width: max(0, slot.width + spill), height: bounds.height))
        }
    }
}
