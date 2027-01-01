import SwiftUI
import VervangingCore

/// The basisvijf on Opstelling (#305, the owner's approved proposal): five jerseys on the near-black board, by number, each
/// with the player's name; a spot still open is a dashed jersey with a plus and "Vrij". Tapping a jersey asks who comes
/// in for that player, tapping an open spot opens Aanwezig. The heading says how many of the five are picked until all
/// are.
///
/// Opaque content on the page, like the plan under it (plan decision #37). Its text is white and the count LED amber, as
/// on the season summary (#304): the pairs `WisselColors.textPairs` allows on the board. ⚠ Amber for the count follows
/// the proposal.
///
/// A name is never cut (round 1 of #322). Side by side it takes a line per word ("Marie-" over "Louise"), a size smaller
/// where that is what it takes; where five names still do not fit, and from XXL, the spots stand under each other.
struct StartingFiveBoard: View {
    /// The starters so far, by number.
    let starters: [Player]
    /// Whether someone on the bench can take a starter's place.
    let canReplace: Bool
    /// Whether Aanwezig can be opened to fill an open spot (the roster has enough players).
    let canFill: Bool
    let onReplace: (Player) -> Void
    let onFill: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private var isComplete: Bool { starters.count >= SetupModel.onCourt }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            heading
            if AttendanceTable.stacks(typeSize) {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    sideBySide(.footnote)
                    sideBySide(.caption2)
                    stacked
                }
            }
        }
        .foregroundStyle(WisselColors.boardText)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WisselColors.board, in: shape)
        // The board's edge, as on the season summary, so it stands off a black page.
        .overlay(shape.strokeBorder(WisselColors.boardText.opacity(0.16), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.five")
    }

    private var shape: some InsettableShape { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    private func sideBySide(_ style: Font.TextStyle) -> some View {
        HStack(alignment: .top, spacing: 0) {
            spots(jersey: 46) { name, mark in
                VStack(spacing: 4) {
                    mark
                    VStack(spacing: 0) {
                        ForEach(Array(Self.words(name).enumerated()), id: \.offset) { _, word in
                            Text(verbatim: word).font(WisselType.name(style)).lineLimit(1).fixedSize()
                        }
                    }
                }
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            spots(jersey: 44) { name, mark in
                HStack(spacing: 12) {
                    mark
                    Text(verbatim: name)
                        .font(WisselType.name(.footnote))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// The five spots, the taken ones first: each a button around what `content` makes of its name and its jersey.
    private func spots(jersey: CGFloat, @ViewBuilder content: @escaping (String, AnyView) -> some View) -> some View {
        Group {
            ForEach(starters) { player in
                Button { onReplace(player) } label: {
                    spot(content(player.name, AnyView(JerseyMark(number: player.number, size: jersey))))
                }
                .disabled(!canReplace)
                .accessibilityLabel(Text(verbatim: "#\(player.number) \(player.name)"))
                .accessibilityHint(canReplace ? Text("Kies een andere speler voor deze plek.") : Text(verbatim: ""))
                .accessibilityIdentifier("setup.starter.\(player.number)")
            }
            ForEach(starters.count..<max(starters.count, SetupModel.onCourt), id: \.self) { index in
                Button(action: onFill) {
                    spot(content(String(localized: "Vrij"), AnyView(OpenSpotMark(size: jersey))))
                }
                .disabled(!canFill)
                .accessibilityLabel(Text("Vrije plek in de basisvijf"))
                .accessibilityIdentifier("setup.vacancy.\(index + 1)")
            }
        }
        .buttonStyle(SpotButtonStyle())
    }

    private func spot(_ content: some View) -> some View {
        content
            .padding(.horizontal, 1)
            .frame(maxWidth: .infinity, minHeight: AttendanceTable.target)
            .contentShape(.rect)
    }

    /// The name's parts a line may end after: at each space, and after each hyphen, which stays with its word.
    static func words(_ name: String) -> [String] {
        name.replacingOccurrences(of: "-", with: "- ").split(separator: " ").map(String.init)
    }

    private var heading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                title
                Spacer(minLength: 8)
                status
            }
            VStack(alignment: .leading, spacing: 2) {
                title
                status
            }
        }
    }

    private var title: some View {
        Text("Basisvijf").font(.headline).accessibilityAddTraits(.isHeader)
    }

    private var status: some View {
        Group {
            if !isComplete {
                Text("\(starters.count) van \(SetupModel.onCourt)").foregroundStyle(WisselColors.signal).fontWeight(.semibold)
            } else if canReplace {
                Text("Tik om te wijzigen")
            } else {
                Text("Iedereen speelt")
            }
        }
        .font(.subheadline)
        .accessibilityIdentifier("setup.five.status")
    }
}

/// A spot on the board: pressed it dims for a moment. While it cannot be tapped it looks the same, so the names of a
/// five without substitutes stay as readable as the others.
private struct SpotButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// An open spot: the jersey's outline, dashed, with a plus. The outline is ``JerseyMark``'s, the proposal's own drawing on
/// a 52-unit grid (its shape is private to that file).
private struct OpenSpotMark: View {
    let size: CGFloat

    var body: some View {
        ZStack {
            Outline().stroke(style: StrokeStyle(lineWidth: size * 1.75 / 52, lineJoin: .round,
                                                dash: [size * 4 / 52, size * 3 / 52]))
            Image(systemName: "plus")
                .font(.system(size: size * 0.34, weight: .semibold))
                .offset(y: size * 0.05)
        }
        .opacity(0.75)
        .frame(width: size, height: size)
    }

    private struct Outline: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: 17, y: 2))
            path.addLine(to: CGPoint(x: 9.5, y: 4.5))
            path.addQuadCurve(to: CGPoint(x: 3.5, y: 20), control: CGPoint(x: 10.5, y: 16.5))
            path.addLine(to: CGPoint(x: 5.5, y: 49))
            path.addQuadCurve(to: CGPoint(x: 46.5, y: 49), control: CGPoint(x: 26, y: 52))
            path.addLine(to: CGPoint(x: 48.5, y: 20))
            path.addQuadCurve(to: CGPoint(x: 42.5, y: 4.5), control: CGPoint(x: 41.5, y: 16.5))
            path.addLine(to: CGPoint(x: 35, y: 2))
            path.addQuadCurve(to: CGPoint(x: 17, y: 2), control: CGPoint(x: 26, y: 15))
            path.closeSubpath()
            return path.applying(CGAffineTransform(scaleX: rect.width / 52, y: rect.height / 52))
        }
    }
}

/// Op de bank on the inner screen (#305): who is present and not in the basisvijf, under the board. A tap puts the player
/// in an open spot, or asks who makes room when all five are taken. Ink on the page in an outlined key, as on the page's
/// other rows; not glass (#167).
struct BenchGrid: View {
    let players: [Player]
    let onPick: (Player) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Op de bank").font(.headline).foregroundStyle(WisselColors.ink).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text(verbatim: String(players.count)).font(WisselType.number(.subheadline)).foregroundStyle(WisselColors.muted)
                    .accessibilityHidden(true)
            }
            let perRow = AttendanceTable.stacks(typeSize) ? 1 : 2
            ForEach(Array(stride(from: 0, to: players.count, by: perRow)), id: \.self) { first in
                HStack(spacing: 8) {
                    ForEach(players[first..<min(first + perRow, players.count)]) { key($0) }
                    if first + perRow > players.count { Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
                }
                // Both keys of a row as tall as the taller one.
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("setup.bench")
    }

    private func key(_ player: Player) -> some View {
        Button { onPick(player) } label: {
            HStack(spacing: 8) {
                Text(verbatim: player.number).font(WisselType.number(.title3)).fixedSize()
                Text(verbatim: player.name).font(WisselType.name(.subheadline))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(WisselColors.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: AttendanceTable.target, maxHeight: .infinity)
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(WisselColors.muted.opacity(0.45), lineWidth: 1))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "#\(player.number) \(player.name)"))
        .accessibilityHint(Text("Zet deze speler in de basisvijf."))
        .accessibilityIdentifier("setup.bench.\(player.number)")
    }
}
