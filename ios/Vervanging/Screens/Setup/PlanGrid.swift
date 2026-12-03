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
/// well as by light. Each row is a tap target of at least 44 pt: its own frame is 36 pt (the UI tests read that as
/// "on one line") and its target reaches 4 pt into the gap above and below it.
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

    @Environment(\.dynamicTypeSize) private var typeSize
    private let nameWidth: CGFloat = 92
    /// Room for "16:40" on one line, growing with the text (40 pt at the default size).
    @ScaledMetric(relativeTo: .footnote) private var minWidth: CGFloat = 40
    /// A lit dot's size, growing with the text; capped so twelve dots still fit side by side.
    @ScaledMetric(relativeTo: .footnote) private var dotSize: CGFloat = 13

    /// A row's own height, and the gap between rows; together one 44 pt tap target per row.
    private static let rowHeight = AttendanceTable.lineHeight
    private static let rowGap = 2 * AttendanceTable.targetOutset
    /// The board's inner margin, and the corner of the board and of a picked row.
    private static let inset: CGFloat = 10
    private static let corner: CGFloat = 16

    /// The name and the minutes on their own line above the dots.
    private var stacked: Bool { typeSize.isAccessibilitySize }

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
                        .frame(height: Self.rowGap)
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

    /// The block numbers, in the label type but without its tracking, which would run "10 11 12" together. At the
    /// accessibility sizes they shrink to fit their column instead of running into each other.
    private var blockNumbers: some View {
        blockCells { b in
            let number = Text(verbatim: "\(b + 1)").tracking(0).monospacedDigit().lineLimit(1)
            Group {
                if stacked { number.minimumScaleFactor(0.4) } else { number.fixedSize() }
            }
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
            .frame(minHeight: Self.rowHeight)
            // A picked row: an outline on the plain board, so its text stays on the board fill (an allowed pair) and the
            // pick shows by shape, not by a shade.
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(WisselColors.boardText, lineWidth: 2)
                }
            }
            .contentShape(.interaction, TallerTarget(outset: AttendanceTable.targetOutset))
            .contentShape(.accessibility, Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "#\(row.player.number) \(row.player.name)"))
        .accessibilityValue(Text(Self.accessibilityValue(row)))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("setup.row.\(row.player.number)")
    }

    /// One block's dot: large and lit when the player plays it, small and dim on the bench.
    private func dot(lit: Bool) -> some View {
        let size = min(dotSize, 22)
        return Circle()
            .fill(lit ? WisselColors.signal : WisselColors.boardText.opacity(0.24))
            .frame(width: lit ? size : size * 0.5, height: lit ? size : size * 0.5)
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
