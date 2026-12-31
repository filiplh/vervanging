import SwiftUI
import VervangingCore

/// The Spelers table's column widths, shared by ``PlayerColumnsHeader`` and every ``PlayerRow`` so the columns line up.
/// The screen scales them with Dynamic Type.
struct PlayerColumns {
    let number: CGFloat
    let minutes: CGFloat
    /// The space between the columns.
    static let spacing: CGFloat = 8
    /// One row button (Wijzig, Verwijder): a 44 pt tap target (#167).
    static let button: CGFloat = 44
    /// Whether the rows offer Verwijder beside Wijzig: on the phone layout. Beside the list of the wide layout the edit
    /// form has it (#304), which leaves the narrower rows room for the name.
    var removes = true
    /// The row buttons together, the width the header leaves empty above them.
    var actions: CGFloat { removes ? 2 * Self.button : Self.button }
}

/// The column labels over the players (#177, plan decision #49): Nr, Naam and Seizoen, the only new copy on this
/// screen (decision #52). Muted labels on the page. Hidden from VoiceOver: each row's number, name and season time
/// carry their own labels. At the accessibility sizes the rows stack and this header is left out.
struct PlayerColumnsHeader: View {
    let columns: PlayerColumns

    var body: some View {
        HStack(spacing: PlayerColumns.spacing) {
            Text("Nr").frame(width: columns.number, alignment: .leading)
            Text("Naam").frame(maxWidth: .infinity, alignment: .leading)
            Text("Seizoen").frame(width: columns.minutes, alignment: .trailing)
            Color.clear.frame(width: columns.actions, height: 1)
        }
        .wisselLabel(.caption)
        .foregroundStyle(WisselColors.muted)
        .accessibilityHidden(true)
        .listRowSeparator(.hidden, edges: .top)
    }
}

/// One player in the Wisselbord look (#177, plan decision #49): the number on a jersey (#304, ``JerseyMark``), the name,
/// the season total with a bar, and Wijzig and Verwijder as visible buttons (not only a swipe, spike W5). Ink and
/// muted on the page, the bar in the amber text tint (it shows time). No glass: glass stays in the bars (decision #37).
///
/// The accessibility identifiers and labels are today's (`spelers.player.N`, `spelers.total.N` read as
/// "speeltijd 16:40 min", `spelers.edit.N`, `spelers.remove.N`), so every UI test and VoiceOver read the same; the two
/// buttons' labels also name the player since #180.
struct PlayerRow: View {
    let player: Player
    let seconds: Int
    /// The highest season total on the roster.
    let top: Int
    let columns: PlayerColumns
    let onEdit: () -> Void
    let onRemove: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var barHeight: CGFloat = 4

    var body: some View {
        if typeSize.isAccessibilitySize { stacked } else { inline }
    }

    /// The usual sizes: one line of columns, the name wrapping to at most three lines when long (#60).
    private var inline: some View {
        HStack(spacing: PlayerColumns.spacing) {
            numberAndName(nameLines: 3)
            VStack(alignment: .trailing, spacing: 4) {
                total
                bar.frame(width: columns.minutes)
            }
            .frame(width: columns.minutes, alignment: .trailing)
            actions
        }
    }

    /// The accessibility sizes: the number and the whole name on the first line, then the season total with its
    /// label and bar, and the buttons, so a long name and the minutes stay readable (#177).
    private var stacked: some View {
        VStack(alignment: .leading, spacing: 6) {
            numberAndName(nameLines: nil)
            HStack(spacing: PlayerColumns.spacing) {
                VStack(alignment: .leading, spacing: 4) {
                    // One above the other where they do not fit side by side: the largest sizes in the narrower list of
                    // the wide layout.
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) { totalLabel; total.fixedSize() }
                        VStack(alignment: .leading, spacing: 0) { totalLabel; total.minimumScaleFactor(0.6) }
                    }
                    bar.frame(width: columns.minutes)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
        }
    }

    private var totalLabel: some View {
        Text("Seizoen")
            .wisselLabel(.caption)
            .lineLimit(1)
            .foregroundStyle(WisselColors.muted)
            .accessibilityHidden(true)
    }

    private func numberAndName(nameLines: Int?) -> some View {
        HStack(spacing: PlayerColumns.spacing) {
            JerseyMark(number: player.number, size: columns.number)
            Text(verbatim: player.name)
                .font(WisselType.name())
                .lineLimit(nameLines)
                .fixedSize(horizontal: false, vertical: nameLines == nil)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(WisselColors.ink)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "#\(player.number) \(player.name)"))
        .accessibilityIdentifier("spelers.player.\(player.number)")
    }

    private var total: some View {
        let total = SpelersModel.formatDuration(seconds)
        return Text(verbatim: total)
            .font(WisselType.number(.title3))
            .foregroundStyle(WisselColors.ink)
            .lineLimit(1)
            .accessibilityLabel(Text("speeltijd \(total) min"))
            .accessibilityIdentifier("spelers.total.\(player.number)")
    }

    /// The season bar: as long as the column for the player with the most minutes, shorter in proportion for the
    /// rest, none for a player without minutes. Drawn only; the minutes beside it carry the number for VoiceOver.
    private var bar: some View {
        let fraction = Self.barFraction(seconds, top: top)
        return Capsule()
            .fill(WisselColors.signalText)
            .scaleEffect(x: fraction, y: 1, anchor: typeSize.isAccessibilitySize ? .leading : .trailing)
            .frame(height: barHeight)
            .accessibilityHidden(true)
    }

    /// The share of the column the bar fills: `seconds` over the roster's highest total, between 0 and 1, and 0 while
    /// nobody has played.
    static func barFraction(_ seconds: Int, top: Int) -> CGFloat {
        guard top > 0, seconds > 0 else { return 0 }
        return min(1, CGFloat(seconds) / CGFloat(top))
    }

    /// Wijzig and Verwijder as symbols with today's words as their labels, in ink on the page. Borderless, so each
    /// button in the row takes its own taps. Not glass (#167). VoiceOver reads the player with the word, "Wijzig #4
    /// Lotte" and "Verwijder #4 Lotte", as the web app does since #205, so no two buttons share a name (#180).
    private var actions: some View {
        let label = "#\(player.number) \(player.name)"
        return HStack(spacing: typeSize.isAccessibilitySize ? 8 : 0) {
            Button(action: onEdit) {
                Label("Wijzig", systemImage: "pencil")
                    .labelStyle(.iconOnly)
                    .frame(minWidth: PlayerColumns.button, minHeight: PlayerColumns.button)
                    .contentShape(.rect)
            }
            .accessibilityLabel(Text("Wijzig \(label)"))
            .accessibilityIdentifier("spelers.edit.\(player.number)")
            if columns.removes {
                Button(action: onRemove) {
                    Label("Verwijder", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: PlayerColumns.button, minHeight: PlayerColumns.button)
                        .contentShape(.rect)
                }
                .accessibilityLabel(Text("Verwijder \(label)"))
                .accessibilityIdentifier("spelers.remove.\(player.number)")
            }
        }
        .buttonStyle(.borderless)
        .foregroundStyle(WisselColors.ink)
    }
}

/// A warning on the page: a warning symbol and the text, in the colour around it (ink). The page has no red pair in
/// `WisselColors.textPairs`, so the symbol, not a colour, marks it (as the setup screen does, #176).
struct WarningText: View {
    let text: String
    let identifier: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
            Text(text)
                .accessibilityIdentifier(identifier)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }
}
