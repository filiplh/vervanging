import SwiftUI
import VervangingCore

/// What Opstelling edits in a sheet over it (#305). One sheet at a time, on the phone and on the Duo's inner screen alike,
/// so a fold or a turn keeps it open.
enum SetupEditor: Identifiable {
    /// Aanwezig: who is here today, and the "B" keys.
    case attendance
    /// Basisvijf wijzigen: who takes this starter's place.
    case replaceStarter(Player)
    /// Basisvijf wijzigen, from the bench: which starter makes room for this player.
    case bringIn(Player)

    var id: String {
        switch self {
        case .attendance: "attendance"
        case let .replaceStarter(player): "replace-\(player.id)"
        case let .bringIn(player): "bringIn-\(player.id)"
        }
    }
}

/// Aanwezig (#305, the owner's approved proposal): every player with a check box for present and a "B" key for the
/// basisvijf, over them how many are in each and Iedereen or Niemand. Each tap counts at once, so Klaar and swiping the
/// sheet down do the same. Klaar is pinned to the bottom, as in the proposal: on the Duo's outer screen the sheet's own
/// bar scrolls away with the list (seen in the simulator), and a button in it with it.
struct AttendanceSheet: View {
    let model: SetupModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    // At the accessibility sizes the note and the column labels would fill the sheet before the first player:
                    // the counts say how many are missing, and the note comes after the players.
                    if !typeSize.isAccessibilitySize { note }
                    tools
                    if !typeSize.isAccessibilitySize { AttendanceHeader() }
                    ForEach(model.players) { player in
                        AttendanceRow(player: player,
                                      isPresent: model.isPresent(player.id),
                                      inStart: model.isStarter(player.id),
                                      canToggleStart: model.canToggleStart(player.id),
                                      onTogglePresent: { model.togglePresent(player.id) },
                                      onToggleStart: { model.toggleStart(player.id) })
                    }
                    if typeSize.isAccessibilitySize { note }
                }
                // The rows set their own height (the 44 pt "B" key), so the list adds no room above or below them.
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                .listRowSeparator(.hidden)
                .listRowBackground(WisselColors.page)
            }
            .listStyle(.plain)
            .wisselPage()
            .accessibilityIdentifier("setup.attendance.list")
            .navigationTitle("Aanwezig")
            .navigationBarTitleDisplayMode(.inline)
            .scrollEdgeEffectHidden(true, for: .bottom)
            .safeAreaInset(edge: .bottom, spacing: 0) { done }
        }
    }

    /// The sheet's one action, in the look of Start: LED amber glass with black text in the label type, growing no further
    /// than Accessibility L.
    private var done: some View {
        Button { dismiss() } label: { Text("Klaar").wisselLabel(.headline).frame(maxWidth: .infinity) }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .tint(WisselColors.signal)
            .foregroundStyle(WisselColors.onSignal)
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("setup.attendance.done")
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .setupBar()
    }

    private var note: some View {
        Text(model.missing ?? String(localized: "Tik op een naam voor aanwezigheid of op B voor de basisvijf."))
            .font(.subheadline)
            .foregroundStyle(WisselColors.muted)
            .accessibilityIdentifier("setup.attendance.note")
    }

    /// The counts, and Iedereen or Niemand: Niemand once everyone is ticked.
    private var tools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                counts.fixedSize()
                Spacer(minLength: 8)
                everyone
            }
            VStack(alignment: .leading, spacing: 0) {
                counts
                everyone
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var counts: some View {
        Text("Aanwezig: \(model.present.count) · Basisvijf: \(model.start.count) van \(SetupModel.onCourt)")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(WisselColors.ink)
            .accessibilityIdentifier("setup.counts")
    }

    private var everyone: some View {
        Button { model.setAllPresent(!model.allPresent) } label: {
            Text(model.allPresent ? "Niemand" : "Iedereen")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(WisselColors.signalText)
                .frame(minWidth: AttendanceTable.target, minHeight: AttendanceTable.target)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .accessibilityHint(model.allPresent ? Text("Niemand aanwezig, ook niemand in de basisvijf.")
            : Text("Iedereen aanwezig."))
        .accessibilityIdentifier("setup.everyone")
    }
}

/// Basisvijf wijzigen (#305): the players who can take the spot, or, for a player from the bench, the starters who can make
/// room. A tap swaps the two in the basisvijf and closes the sheet; the attendance stays as it is.
struct ReplaceStarterSheet: View {
    let question: String
    let candidates: [Player]
    let onPick: (Player) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(question)
                        .font(.subheadline)
                        .foregroundStyle(WisselColors.muted)
                        .listRowSeparator(.hidden)
                        .accessibilityIdentifier("setup.replace.question")
                    ForEach(candidates) { player in
                        Button {
                            onPick(player)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                JerseyMark(number: player.number, size: 44)
                                Text(verbatim: player.name).font(WisselType.name())
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .foregroundStyle(WisselColors.ink)
                            .contentShape(.rect)
                        }
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                        .accessibilityLabel(Text(verbatim: "#\(player.number) \(player.name)"))
                        .accessibilityIdentifier("setup.replace.\(player.number)")
                    }
                }
                .listRowBackground(WisselColors.page)
            }
            .listStyle(.plain)
            .wisselPage()
            .accessibilityIdentifier("setup.replace.list")
            .navigationTitle("Basisvijf wijzigen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleren") { dismiss() }.accessibilityIdentifier("setup.replace.cancel")
                }
            }
        }
        // At the accessibility sizes the question alone fills half a screen.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }
}
