import SwiftUI
import VervangingCore

/// The players as a table in the Wisselbord look (#176, plan decision #49), in the sheet Aanwezig (#305): the columns Nr
/// (on a jersey, as on Spelers), Naam, Aanwezig and Basis, a check box for present and a "B" key for the basisvijf. Both show their state by shape and fill, not by colour
/// alone: a filled box with a check against an empty box, a filled "B" key against an outlined one.
///
/// Each row's controls are tap targets of at least 44 pt. A present row's own frame stays one line high (the UI tests
/// read that as "the name is on one line", #152) and its tap target reaches 4 pt above and below it, over the whole
/// row; the "B" key is a 44 × 44 pt button.
///
/// From XXL the fixed columns would leave no room for the name, so the "B" key moves under the check box, as Basis did in
/// #200, and the header follows; at the accessibility sizes the header leaves, so the players come sooner. A name is
/// never cut: one that does not fit its line goes on to the next (round 1 of #322; before, #152 kept it on one line).
enum AttendanceTable {
    /// The present row's own height at the default text size.
    static let lineHeight: CGFloat = 36
    /// How far a row's tap target reaches above and below the row's own frame: 36 + 2 × 4 = 44 pt.
    static let targetOutset: CGFloat = 4
    /// The smallest side of a tap target.
    static let target: CGFloat = 44

    /// Whether a player's controls go under the name, and the basisvijf's spots under each other: from XXL, where a name
    /// such as Marie-Louise no longer fits beside them.
    static func stacks(_ size: DynamicTypeSize) -> Bool { size >= .xxLarge }
}

/// The column widths, shared by the header and the rows so the columns line up. They grow with the text.
/// ⚠ The widths are the agent's choice, sized for "AANWEZIG" and "BASIS" over their column.
private struct Columns: DynamicProperty {
    @ScaledMetric(relativeTo: .title2) var number: CGFloat = 40
    @ScaledMetric(relativeTo: .caption) var present: CGFloat = 76
    @ScaledMetric(relativeTo: .caption) var basis: CGFloat = 48
    static let spacing: CGFloat = 8
}

/// The column labels over the table.
struct AttendanceHeader: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    private let columns = Columns()

    var body: some View {
        Group {
            if AttendanceTable.stacks(typeSize) {
                VStack(alignment: .trailing, spacing: 2) {
                    HStack(spacing: Columns.spacing) {
                        Text("Nr")
                        Text("Naam")
                        Spacer(minLength: 0)
                        Text("Aanwezig")
                    }
                    Text("Basis")
                }
            } else {
                HStack(spacing: Columns.spacing) {
                    Text("Nr").frame(width: columns.number, alignment: .leading)
                    Text("Naam").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Aanwezig").frame(width: columns.present)
                    Text("Basis").frame(width: max(columns.basis, AttendanceTable.target))
                }
            }
        }
        .wisselLabel()
        .foregroundStyle(WisselColors.muted)
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, 6)
        .frame(minHeight: AttendanceTable.target, alignment: .bottom)
        .tableRule()
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("setup.tableHeader")
    }
}

/// One player in the table: the present button (number, name and check box) and the "B" key.
struct AttendanceRow: View {
    let player: Player
    let isPresent: Bool
    let inStart: Bool
    let canToggleStart: Bool
    let onTogglePresent: () -> Void
    let onToggleStart: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    private let columns = Columns()

    var body: some View {
        Group {
            if stacked {
                VStack(alignment: .trailing, spacing: 0) {
                    presentButton
                    basisButton
                }
            } else {
                HStack(spacing: Columns.spacing) {
                    presentButton
                    basisButton
                }
            }
        }
        .tableRule()
    }

    private var stacked: Bool { AttendanceTable.stacks(typeSize) }

    private var presentButton: some View {
        Button(action: onTogglePresent) {
            HStack(spacing: Columns.spacing) {
                // As tall as the row's own line at the default size; larger text leaves the room to the name.
                JerseyMark(number: player.number, size: min(columns.number - 4, 44))
                    .foregroundStyle(isPresent ? WisselColors.ink : WisselColors.muted)
                    .frame(width: stacked ? nil : columns.number, alignment: .leading)
                Text(verbatim: player.name)
                    .font(WisselType.name())
                    .foregroundStyle(isPresent ? WisselColors.ink : WisselColors.muted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isPresent ? "checkmark.square.fill" : "square")
                    .font(.title2)
                    .foregroundStyle(isPresent ? WisselColors.ink : WisselColors.muted)
                    // Beside the name: its symbol grows no further than AX1, or Josephine breaks at AX5.
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .frame(width: stacked ? nil : columns.present)
                    .frame(minWidth: stacked ? AttendanceTable.target : 0)
            }
            .frame(minHeight: AttendanceTable.lineHeight)
            .contentShape(.interaction, TallerTarget(outset: AttendanceTable.targetOutset))
            .contentShape(.accessibility, Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "#\(player.number) \(player.name)"))
        .accessibilityValue(isPresent ? Text("aanwezig") : Text("afwezig"))
        .accessibilityAddTraits(isPresent ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("setup.present.\(player.number)")
    }

    /// The "B" key: filled in the basisvijf, outlined when not (the letter is cut out of the fill, so no text sits on
    /// a colour of its own). Not glass: glass is for the bars, not for rows (#167). Dimmed while it cannot be tapped
    /// (an absent player, or a full basisvijf).
    private var basisButton: some View {
        Button(action: onToggleStart) {
            Image(systemName: inStart ? "b.square.fill" : "b.square")
                .font(.title2.weight(inStart ? .bold : .regular))
                .foregroundStyle(inStart ? WisselColors.ink : WisselColors.muted)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(minWidth: max(stacked ? 0 : columns.basis, AttendanceTable.target),
                       minHeight: AttendanceTable.target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(canToggleStart ? 1 : 0.6)
        .disabled(!canToggleStart)
        .accessibilityLabel(Text(verbatim: "Basis #\(player.number) \(player.name)"))
        .accessibilityAddTraits(inStart ? .isSelected : [])
        .accessibilityIdentifier("setup.basis.\(player.number)")
    }
}

extension View {
    /// The hairline under a table row. The row draws it itself, with the list's own separator hidden: that separator
    /// took the taps in the last point above it, which cut the row's 44 pt target short at the bottom (#176).
    fileprivate func tableRule() -> some View {
        overlay(alignment: .bottom) {
            Rectangle()
                .fill(WisselColors.muted.opacity(0.35))
                .frame(height: 0.5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// The view's own rectangle, reaching `outset` points further above and below: a tap target taller than the frame
/// the row lays out with. Shared by the table rows and the plan rows.
struct TallerTarget: Shape {
    var outset: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -outset))
    }
}
