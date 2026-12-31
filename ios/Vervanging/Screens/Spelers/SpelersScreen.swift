import SwiftUI
import VervangingCore

/// The Spelers screen: add, edit and remove players (first name and jersey number, up to 15; plan decision #14), and
/// the way to Match (#304, the owner's approved proposal). At the top the season summary (``SeasonCard``), then the
/// players by number, each with a numbered jersey, the name and the season total (decision #26), and pinned to the
/// bottom the one action that leads to setup, the running match or the result (``MatchShortcutBar``).
///
/// On a phone and the Duo's outer screen adding and editing happen in sheets over the list: the toolbar + opens the add
/// sheet (#241), Wijzig the edit sheet (#149). On the Duo's inner screen the same forms stand beside the list
/// (``PlayerEditorColumn``). Copy and checks follow the web app's roster screen (`rosterScreen` in `public/js/setup.js`).
/// The list keeps its scroll position under either sheet.
struct SpelersScreen: View {
    /// Where the action at the bottom leads, and what it does.
    private let match: MatchShortcut
    private let onOpenMatch: () -> Void
    /// The room the app's tab bar needs under the action, 0 where the tabs sit elsewhere.
    private let tabBarRoom: CGFloat

    @State private var model: SpelersModel
    @State private var removing: Player?
    /// Whether Dit seizoen is open.
    @State private var showsSeason = false
    /// The wide layout, for the Duo's inner screen: chosen from the window's size (``WideLayout``).
    @State private var layout = WideLayout.Kind.phone
    /// The field that has the keyboard in the form beside the list (each sheet has its own).
    @FocusState private var editorFocus: PlayerField?
    @State private var focusNewName = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var jerseyWidth: CGFloat = 44
    @ScaledMetric(relativeTo: .body) private var minutesWidth: CGFloat = 76

    /// The column widths, shared by the header and the rows so the columns line up. They grow with the text.
    private var columns: PlayerColumns {
        PlayerColumns(number: jerseyWidth, minutes: minutesWidth, removes: !layout.isWide, stacked: typeSize >= .xxxLarge)
    }

    /// The content type for the name and number fields: an empty one, not nil (#145). With nil, iOS still guesses
    /// from the field and offers the owner's own contact card (a home address on a field called Voornaam); an empty
    /// content type tells the system the field holds none of the AutoFill kinds, so the suggestion bar offers none.
    /// ⚠ Seen in the simulator only; to confirm on the owner's iPhone.
    static let noAutoFill = UITextContentType(rawValue: "")
    /// The text's height in Toevoegen: with the bordered style's own padding the button is a 44 pt tap target (#167).
    static let rowButtonLabelHeight: CGFloat = 30

    init(store: RosterStore, history: HistoryStore? = nil, match: MatchShortcut = .setup,
         onOpenMatch: @escaping () -> Void = {}, tabBarRoom: CGFloat = 0) {
        _model = State(initialValue: SpelersModel(store: store, history: history))
        self.match = match
        self.onOpenMatch = onOpenMatch
        self.tabBarRoom = tabBarRoom
    }

    var body: some View {
        columnsView
            .measuresWideLayout($layout)
            .onChange(of: layout.isWide) { _, isWide in
                editorFocus = nil
                model.layoutChanged(isWide: isWide)
            }
            // A match can end, or the history be cleared, while this tab is not shown: read the totals again each time.
            .onAppear { model.reloadHistory() }
            .navigationTitle("Spelers")
            // As on setup (#143): a large title stands over the left column only, so the wide layout has a small one.
            .navigationBarTitleDisplayMode(layout.isWide ? .inline : .automatic)
            .toolbar {
                // The toolbar + of the Wisselbord look (#177, plan decision #49): glass, in the bar, however far down the
                // list is scrolled. On a full roster it leaves. In the wide layout the add form is there already, so the
                // + shows only while a player is edited, to go back to adding.
                if !model.isFull, !layout.isWide || model.editing != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button(action: startAdding) {
                            Label("Toevoegen", systemImage: "plus")
                        }
                        .accessibilityIdentifier("spelers.add")
                    }
                }
            }
            .alert(
                removing.map { Text("#\($0.number) \($0.name) verwijderen?") } ?? Text(verbatim: ""),
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                presenting: removing
            ) { player in
                Button("Verwijder", role: .destructive) { model.remove(player) }
                Button("Annuleren", role: .cancel) {}
            }
            // The two sheets of the phone layout. When the window becomes wide they go, and what is typed stays for the
            // form beside the list: only the coach closing a sheet drops it, so the setters do nothing by then.
            .sheet(isPresented: Binding(get: { model.adding && !layout.isWide },
                                        set: { if !$0 && !layout.isWide { model.stopAdding() } })) {
                AddPlayerSheet(model: model)
            }
            // Wijzig opens the player in a sheet (#149). Swiping it down cancels, as Annuleren does.
            .sheet(item: Binding(get: { layout.isWide ? nil : model.editing },
                                 set: { if $0 == nil && !layout.isWide { model.cancelEditing() } })) { _ in
                EditPlayerSheet(model: model)
            }
            .sheet(isPresented: $showsSeason) { SeasonSheet(model: model) }
    }

    /// The + : the add sheet on the phone; in the wide layout the add form beside the list, in place of the edit form.
    private func startAdding() {
        if layout.isWide {
            // The edit field still owns focus until the add form has appeared.
            editorFocus = nil
            focusNewName = true
            model.cancelEditing()
        } else {
            model.startAdding()
        }
    }

    /// The list, and in the wide layout the form beside it, over the action to Match. One list in one place for both
    /// layouts, as on setup (#253), so it keeps its scroll position when the layout changes. The bar steps aside while
    /// the coach types beside the list, as setup's Start bar does (#150). ⚠ Column widths chosen by the agent, after the
    /// proposal.
    private var columnsView: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                list
                    .safeAreaInset(edge: .bottom, spacing: 0) { if !layout.isWide { matchBar } }
                    .frame(width: layout.isWide ? proxy.size.width * 0.52 : nil)
                if layout.isWide {
                    PlayerEditorColumn(model: model, focus: $editorFocus, focusNewName: $focusNewName,
                                       onRemove: { removing = $0 })
                }
            }
        }
        .background(WisselColors.page)
        .safeAreaInset(edge: .bottom, spacing: 0) { if layout.isWide && editorFocus == nil { matchBar } }
        // In the phone layout every keyboard belongs to a sheet over the list, so the list and its bar stay where they are
        // under it.
        .ignoresSafeArea(layout.isWide ? [] : .keyboard, edges: .bottom)
    }

    private var matchBar: some View {
        MatchShortcutBar(match: match, players: model.roster.players.count, trailing: layout == .landscape,
                         action: onOpenMatch)
            .padding(.bottom, tabBarRoom)
            // The page behind it, down to the screen's edge, with a hairline above, as the proposal draws it: a row half
            // behind the bar does not show through the glass.
            .background(WisselColors.page, ignoresSafeAreaEdges: .bottom)
            .overlay(alignment: .top) {
                Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(height: 0.5).accessibilityHidden(true)
            }
    }

    private var list: some View {
        List {
            // A failed save stays here until a save works (review of #248), whatever was being changed; while the
            // add sheet is open, the sheet says it instead.
            if !model.saveFailure.isEmpty && !model.adding { messageSection }
            summarySection
            if model.roster.players.isEmpty { emptySection } else { playersSection }
        }
        // A plain table on the page, as in the Wisselbord proof (#177): every row sets the page colour, and every text
        // is ink or muted on it, the pairs `WisselColors.textPairs` allows. The list's own background stays (the
        // system background, white and black like the page).
        .listStyle(.plain)
        // The bar has a page of its own behind it, so the list needs no edge effect there. ⚠ With the system's effect the
        // app once kept an animation running after a fold and now and then after the add sheet closed (XCTest then waits
        // out its 60 s limit), as #253 found on setup.
        .scrollEdgeEffectHidden(true, for: .bottom)
    }

    /// The season summary, under the note that a change on this screen does not touch the match being played (the match
    /// keeps its own players, #303).
    private var summarySection: some View {
        Section {
            if match.isRunning {
                Text("Wijzigingen gelden vanaf de volgende match.")
                    .font(.footnote)
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("spelers.runningNote")
            }
            // At the two largest sizes the summary alone would push Toevoegen under the Match bar.
            if !layout.isWide && model.roster.players.isEmpty && typeSize >= .accessibility4 {
                emptyAddButton.frame(maxWidth: .infinity)
            }
            SeasonCard(players: model.roster.players.count, matches: model.season.matches) {
                model.openSeason()
                showsSeason = true
            }
            .listRowInsets(.vertical, 6)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(WisselColors.page)
    }

    /// An empty roster (#241): the jersey mark (#304), the approved sentence and one button that opens the add sheet. The
    /// sheet never opens by itself. In the wide layout the add form stands beside it, so there is no button.
    private var emptySection: some View {
        Section {
            VStack(spacing: 16) {
                Image(AppTab.spelers.mark(selected: false))
                    .font(.system(size: typeSize.isAccessibilitySize ? 44 : 64))
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityHidden(true)
                // At the accessibility sizes the sentence fills the page, so the button comes first and stays in view.
                if typeSize.isAccessibilitySize {
                    if typeSize < .accessibility4 { emptyAddButton }
                    emptySentence
                } else {
                    emptySentence
                    emptyAddButton
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, typeSize.isAccessibilitySize ? 8 : 40)
            .frame(maxWidth: .infinity)
        }
        .listRowSeparator(.hidden)
        .listRowBackground(WisselColors.page)
    }

    private var emptySentence: some View {
        Text("Nog geen spelers. Voeg je spelers toe met voornaam en rugnummer.")
            .multilineTextAlignment(.center)
            .foregroundStyle(WisselColors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("spelers.empty")
    }

    @ViewBuilder private var emptyAddButton: some View {
        if !layout.isWide {
            // LED amber with black text, as the add sheet's own Toevoegen (plan decision #49); not glass (#167).
            Button(action: startAdding) {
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
            if !columns.stacked { PlayerColumnsHeader(columns: columns) }
            ForEach(model.sortedPlayers) { player in
                row(player)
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
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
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
