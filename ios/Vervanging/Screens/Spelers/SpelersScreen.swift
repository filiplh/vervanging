import SwiftUI
import VervangingCore

/// The Spelers screen: add, edit and remove players (first name and jersey number, up to 15; plan decision #14).
/// Each player's season total sits under the name (decision #26), and "Wis geschiedenis" below the list resets them.
/// Copy and behaviour follow the web app's roster screen (`rosterScreen` in `public/js/setup.js`), except that adding
/// and editing happen in sheets over the list: the toolbar + opens the add sheet (#241), Wijzig opens the edit sheet
/// (#149). The screen starts with the table, and the list keeps its scroll position under either sheet.
struct SpelersScreen: View {
    @State private var model: SpelersModel
    /// Whether the add sheet is open (the toolbar +, or Toevoegen on an empty roster).
    @State private var adding = false
    @State private var removing: Player?
    @State private var clearing = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var numberWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var minutesWidth: CGFloat = 76

    /// The column widths, shared by the header and the rows so the columns line up. They grow with the text.
    private var columns: PlayerColumns { PlayerColumns(number: numberWidth, minutes: minutesWidth) }

    /// The content type for the name and number fields: an empty one, not nil (#145). With nil, iOS still guesses
    /// from the field and offers the owner's own contact card (a home address on a field called Voornaam); an empty
    /// content type tells the system the field holds none of the AutoFill kinds, so the suggestion bar offers none.
    /// ⚠ Seen in the simulator only; to confirm on the owner's iPhone.
    static let noAutoFill = UITextContentType(rawValue: "")
    /// The text's height in Toevoegen: with the bordered style's own padding the button is a 44 pt tap target (#167).
    static let rowButtonLabelHeight: CGFloat = 30

    init(store: RosterStore, history: HistoryStore? = nil) {
        _model = State(initialValue: SpelersModel(store: store, history: history))
    }

    var body: some View {
        list
            .toolbar {
                // The toolbar + of the Wisselbord look (#177, plan decision #49): glass, in the bar. It opens the add
                // sheet (#241), however far down the list is scrolled. On a full roster it leaves, and the subtitle
                // reads "15 van 15".
                if !model.isFull {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: openAddSheet) {
                            Label("Toevoegen", systemImage: "plus")
                        }
                        .accessibilityIdentifier("spelers.add")
                    }
                }
            }
    }

    private var list: some View {
        List {
            // A failed save stays here until a save works (review of #248), whatever was being changed; while the
            // add sheet is open, the sheet says it instead.
            if !model.saveFailure.isEmpty && !adding { messageSection }
            if !model.roster.players.isEmpty {
                playersSection
                historySection
            }
        }
        // A plain table on the page, as in the Wisselbord proof (#177): every row sets the page colour, and every text
        // is ink or muted on it, the pairs `WisselColors.textPairs` allows. The list's own background stays (the
        // system background, white and black like the page).
        .listStyle(.plain)
        .overlay {
            if model.roster.players.isEmpty { emptyState }
        }
        // A match can end, or the history be cleared, while this tab is not shown: read the totals again each time.
        .onAppear { model.reloadHistory() }
        .navigationTitle("Spelers")
        .navigationSubtitle("\(model.roster.players.count) van \(Roster.maxPlayers)")
        .alert(
            removing.map { Text("#\($0.number) \($0.name) verwijderen?") } ?? Text(verbatim: ""),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { player in
            Button("Verwijder", role: .destructive) { model.remove(player) }
            Button("Annuleren", role: .cancel) {}
        }
        .alert(Text("De geschiedenis van alle vorige matchen wissen?"), isPresented: $clearing) {
            Button("Wis geschiedenis", role: .destructive) { model.clearHistory() }
            Button("Annuleren", role: .cancel) {}
        }
        // The + opens the add sheet (#241). A refusal shown in it does not outlive it; a failed save does.
        .sheet(isPresented: Binding(get: { adding }, set: { open in
            if !open { model.message = "" }
            adding = open
        })) {
            AddPlayerSheet(model: model)
        }
        // Wijzig opens the player in a sheet (#149). Swiping it down cancels, as Annuleren does.
        .sheet(item: Binding(get: { model.editing }, set: { if $0 == nil { model.cancelEditing() } })) { player in
            EditPlayerSheet(model: model, player: player)
        }
    }

    /// Opens the add sheet with no refusal left from before (a failed save stays, see ``SpelersModel/saveFailure``).
    private func openAddSheet() {
        model.message = ""
        adding = true
    }

    /// An empty roster (#241): today's sentence and one button that opens the add sheet. The sheet never opens by
    /// itself. ⚠ The sentence is today's empty-list text, kept word for word (decision #52); the owner approves it on
    /// the PR.
    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("Nog geen spelers. Voeg je spelers toe met voornaam en rugnummer.")
                .multilineTextAlignment(.center)
                .foregroundStyle(WisselColors.muted)
                .accessibilityIdentifier("spelers.empty")
            // LED amber with black text, as the add sheet's own Toevoegen (plan decision #49); not glass (#167).
            Button(action: openAddSheet) {
                Text("Toevoegen")
                    .foregroundStyle(WisselColors.onSignal)
                    .frame(minHeight: Self.rowButtonLabelHeight)
            }
            .buttonStyle(.borderedProminent)
            // Large: the one action on an empty screen, and a 44 pt tap target with room to spare (#167).
            .controlSize(.large)
            .tint(WisselColors.signal)
            .accessibilityIdentifier("spelers.emptyAdd")
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 480)
    }

    private var messageSection: some View {
        Section {
            // Ink on the page with a warning symbol: the page has no red pair in `WisselColors.textPairs`.
            WarningText(text: model.saveFailure, identifier: "spelers.message")
        }
        .listRowBackground(WisselColors.page)
        .foregroundStyle(WisselColors.ink)
    }

    private var playersSection: some View {
        Section {
            if !typeSize.isAccessibilitySize { PlayerColumnsHeader(columns: columns) }
            ForEach(model.sortedPlayers) { player in
                row(player)
            }
        } header: {
            Text(SpelersModel.seasonNote(model.season.matches))
                .textCase(nil)
                .foregroundStyle(WisselColors.muted)
                .accessibilityIdentifier("spelers.season")
        }
        .listRowBackground(WisselColors.page)
    }

    /// "Wis geschiedenis" (decision #10): asks first, then empties the team history, so every total is back to 0. The
    /// web app has it on the Match screen under the history switch; here it sits under the totals it resets.
    /// ⚠ Placement chosen by the agent.
    private var historySection: some View {
        Section {
            // Ink, not the system red: the page has no red pair in `WisselColors.textPairs`; the alert asks first.
            Button("Wis geschiedenis", role: .destructive) { clearing = true }
                .foregroundStyle(model.season.matches == 0 ? WisselColors.muted : WisselColors.ink)
                .disabled(model.season.matches == 0)
                .accessibilityIdentifier("spelers.clearHistory")
        } footer: {
            if !model.historyMessage.isEmpty {
                if model.historyFailed {
                    WarningText(text: model.historyMessage, identifier: "spelers.historyMessage")
                        .foregroundStyle(WisselColors.ink)
                } else {
                    Text(model.historyMessage)
                        .foregroundStyle(WisselColors.muted)
                        .accessibilityIdentifier("spelers.historyMessage")
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
        }
        .listRowBackground(WisselColors.page)
    }

    private func row(_ player: Player) -> some View {
        PlayerRow(
            player: player,
            seconds: model.seasonSeconds(player),
            top: topSeconds,
            columns: columns,
            onEdit: { model.startEditing(player) },
            onRemove: { removing = player }
        )
        .listRowBackground(
            // The row being edited keeps the page fill, so its ink text stays on a tested pair (WisselColors.textPairs),
            // and shows a 2 pt ink outline instead of a tint, like the picked plan row on the setup screen (#221).
            WisselColors.page.overlay {
                if player.id == model.editingId {
                    Rectangle().strokeBorder(WisselColors.ink, lineWidth: 2)
                }
            }
        )
    }

    /// The highest season total on the roster: the bar of that player fills the Seizoen column.
    private var topSeconds: Int { model.roster.players.map(model.seasonSeconds).max() ?? 0 }
}

#Preview {
    NavigationStack {
        SpelersScreen(store: RosterStore(directory: FileManager.default.temporaryDirectory))
    }
}
