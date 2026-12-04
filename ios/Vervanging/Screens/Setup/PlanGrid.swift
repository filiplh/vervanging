import SwiftUI

/// The plan as a dot-matrix board (decision #7, in the Wisselbord look of plan decision #49, #176): one row per player
/// (the basisvijf first, a line under them), one column of dots per block with the quarters set apart, a lit dot for
/// each block played and the planned minutes at the end of the row. Tapping a row picks the player for a swap
/// (`planGrid` in `public/js/setup.js`).
///
/// The board is opaque content on the page, not glass (plan decision #37): near black in light and dark mode, with a
/// hairline edge so it reads on black. Text on it is ``WisselColors/boardText``; the lit dots are LED amber, as the
/// blocks are the app's measure of time (ADR-001). ⚠ Amber for a played block follows the spike's proof; decision
/// #49 keeps amber for time, and reading a played block as time is the agent's call.
///
/// A played block shows as a large lit dot and a block on the bench as a small dim one, so the two differ by size as
/// well as by light. On the phone each row is a tap target of 44 pt: its own frame is 36 pt (the UI tests read that as
/// "on one line") and its target reaches 4 pt into the gap above and below it.
///
/// On the Duo's inner screen (#179) the setup gives the grid a smaller `pitch` when that is what it takes to show the
/// whole plan without scrolling: the gaps shrink first, then the rows (``metrics(pitch:)``, ``pitch(fitting:rows:)``).
/// ⚠ Below 44 pt a row is still a target as wide as the plan, but less tall than the touch-target guideline asks; the
/// agent's trade for a plan in view at once, seen only in the debug canvas (plan assumption A6).
///
/// At the accessibility text sizes each row puts the name and the minutes on one line above its dots, so neither is cut
/// away by fixed columns (#200).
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

    @Environment(\.dynamicTypeSize) private var typeSize
    private let nameWidth: CGFloat = 92
    /// Room for "16:40" on one line, growing with the text (40 pt at the default size).
    @ScaledMetric(relativeTo: .footnote) private var minWidth: CGFloat = 40
    /// A lit dot's size, growing with the text; capped so twelve dots still fit side by side.
    @ScaledMetric(relativeTo: .footnote) private var dotSize: CGFloat = 13

    /// A row's own height and the gap between rows at full size: together one 44 pt tap target per row.
    static let fullPitch = AttendanceTable.lineHeight + 2 * AttendanceTable.targetOutset
    /// The least pitch the inner screen may give a row: a row of 24 pt still holds the jersey number, the name and a lit
    /// dot on one line at the default text size, with a 2 pt gap for the line between rows.
    static let leastPitch: CGFloat = 26
    private static let leastGap: CGFloat = 2

    /// A row's own height and the gap under it at this pitch: the gap shrinks from 8 pt to 2 pt first, then the row
    /// from 36 pt; never below ``leastPitch``.
    static func metrics(pitch: CGFloat) -> (row: CGFloat, gap: CGFloat) {
        let pitch = min(fullPitch, max(leastPitch, pitch))
        let gap = min(fullPitch - AttendanceTable.lineHeight, max(leastGap, pitch - AttendanceTable.lineHeight))
        return (pitch - gap, gap)
    }

    /// The height `rows` rows take at this pitch: every row, and the gaps between them (none after the last).
    static func rowsHeight(pitch: CGFloat, rows: Int) -> CGFloat {
        guard rows > 0 else { return 0 }
        let (row, gap) = metrics(pitch: pitch)
        return CGFloat(rows) * row + CGFloat(rows - 1) * gap
    }

    /// The largest pitch, from ``leastPitch`` to the full 44 pt in half points, at which `rows` rows fit in `height`.
    /// When even the least pitch does not fit, the least pitch: the plan then scrolls.
    static func pitch(fitting height: CGFloat, rows: Int) -> CGFloat {
        var pitch = fullPitch
        while pitch > leastPitch, rowsHeight(pitch: pitch, rows: rows) > height { pitch -= 0.5 }
        return pitch
    }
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
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Plan: spelers per blok, met de geplande minuten"))
        .accessibilityIdentifier("setup.grid")
        .padding(Self.inset)
        .background(WisselColors.board, in: .rect(cornerRadius: Self.corner))
        .overlay {
            RoundedRectangle(cornerRadius: Self.corner)
                .strokeBorder(WisselColors.muted.opacity(0.45), lineWidth: 0.5)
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
        .padding(.horizontal, 6)
        .padding(.bottom, 6)
    }

    /// The block numbers, in the label type but without its tracking, which would run "10 11 12" together. Where a
    /// column is narrower than its number (the accessibility sizes, or the Duo's inner screen upright, #179) they
    /// shrink to fit it instead of running into each other; on the phone at the usual sizes every number fits whole.
    private var blockNumbers: some View {
        blockCells { b in
            Text(verbatim: "\(b + 1)").tracking(0).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(stacked ? 0.4 : 0.6)
                .accessibilityIdentifier("setup.block.\(b + 1)")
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
        let dots = blockCells { b in dot(lit: row.plays[b]) }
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
                        dots
                    }
                    .padding(.vertical, 4)
                } else {
                    HStack(spacing: 0) {
                        name.frame(width: nameWidth, alignment: .leading)
                        dots
                        minutes.frame(width: minWidth, alignment: .trailing)
                    }
                }
            }
            .foregroundStyle(WisselColors.boardText)
            .padding(.horizontal, 6)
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
        .accessibilityIdentifier("setup.row.\(row.player.number)")
    }

    /// One block's dot: large and lit when the player plays it, small and dim on the bench. Never wider than its
    /// block's column less a point on each side, so neighbouring dots stay apart where the columns are narrow (the Duo's
    /// inner screen upright, #179); on the phone every column is wider than a dot.
    private func dot(lit: Bool) -> some View {
        let size = min(dotSize, 22)
        let side = lit ? size : size * 0.5
        return Circle()
            .fill(lit ? WisselColors.signal : WisselColors.boardText.opacity(0.24))
            .aspectRatio(1, contentMode: .fit)
            .frame(maxWidth: side, maxHeight: side)
            .padding(.horizontal, 1)
            .frame(height: size)
    }

    /// The blocks, with a gap before each new quarter.
    private func blockCells(@ViewBuilder _ cell: @escaping (Int) -> some View) -> some View {
        HStack(spacing: 0) {
            ForEach(0..<blocks, id: \.self) { b in
                cell(b)
                    .frame(maxWidth: .infinity)
                    .padding(.leading, b > 0 && b % blocksPerQuarter == 0 ? 6 : 0)
            }
        }
    }

    /// What VoiceOver reads for a row, and what the UI tests check: the blocks the player plays and the minutes,
    /// "5 blokken: 1, 2, 5, 6, 9 · 16:40". ⚠ New copy: the web app reads "speelt" or "bank" per cell instead.
    static func accessibilityValue(_ row: PlanRow) -> String {
        let played = row.plays.indices.filter { row.plays[$0] }.map { String($0 + 1) }
        return String(localized: "\(played.count) blokken: \(played.joined(separator: ", ")) · \(formatSeconds(row.seconds))")
    }
}
