import SwiftUI
import VervangingCore

/// The Spelers screen: add, edit and remove players (first name and jersey number, up to 15; plan decision #14).
/// Each player's season total sits under the name (decision #26), and "Wis geschiedenis" below the list resets them.
/// Copy and behaviour follow the web app's roster screen (`rosterScreen` in `public/js/setup.js`), except that Wijzig
/// opens a sheet over the list instead of loading the player into the form (#149): the form at the top only adds, and
/// the list keeps its scroll position while a player is edited.
struct SpelersScreen: View {
    @State private var model: SpelersModel
    @State private var name = ""
    @State private var number = ""
    @State private var removing: Player?
    @State private var clearing = false
    @FocusState private var focus: Field?
    /// Set by the toolbar +, until the name field has the focus (see ``focusName()``).
    @State private var nameFocusAsked = false
    /// The name field's identity, new on each toolbar +: the field the list loads again on the way back to the top
    /// then takes the focus, where the field it had before did not (seen in the simulator).
    @State private var nameField = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var numberWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .body) private var minutesWidth: CGFloat = 76

    private enum Field { case name, number }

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
        ScrollViewReader { proxy in
            list
                .toolbar {
                    // The toolbar + of the Wisselbord look (#177, plan decision #49): glass, in the bar. It takes the
                    // coach to the add form at the top, however far down the list is scrolled, with the name field
                    // ready. ⚠ The form stays (quick entry, #145) and the + leads to it: the agent's reading of
                    // "adding stays the toolbar +", to confirm with the owner.
                    // On a full roster the form gives way to the message, and the + leaves with it.
                    if !model.isFull {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                withAnimation { proxy.scrollTo(Self.entryRow, anchor: .top) }
                                focusName()
                            } label: {
                                Label("Toevoegen", systemImage: "plus")
                            }
                            .accessibilityIdentifier("spelers.add")
                        }
                    }
                }
        }
    }

    /// Asks for the name field's focus (the toolbar +). The field takes it in its own task, when it appears or when
    /// asked: a field in a row the list had unloaded and loads again on the way back takes no focus given before it
    /// is there, and `focus` cannot tell (it reads `.name` either way; seen in the simulator). The ask ends when the
    /// keyboard is up for the name field, or after 2 s.
    private func focusName() {
        nameField += 1
        nameFocusAsked = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            nameFocusAsked = false
        }
    }

    /// The add form's first row, the place the toolbar + scrolls to.
    private static let entryRow = "spelers.entry"

    private var list: some View {
        List {
            entrySection
            playersSection
            if !model.roster.players.isEmpty { historySection }
        }
        // A plain table on the page, as in the Wisselbord proof (#177): every row sets the page colour, and every text
        // is ink or muted on it, the pairs `WisselColors.textPairs` allows. The list's own background stays (the
        // system background, white and black like the page): hiding it for the page colour stopped a drag that
        // starts under the navigation bar from hiding the keyboard (#145's test).
        .listStyle(.plain)
        // The number pad has no return key and quick entry keeps the keyboard up after Toevoegen, so the keyboard
        // gets a way down (#145): dragging the list down hides it, and so does Klaar above the keyboard.
        .scrollDismissesKeyboard(.interactively)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            if focus == .name { nameFocusAsked = false }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                // On the number field, the last one to fill, the player can be added from here too (the same action
                // as the form's button), so entering a roster stays quick.
                if focus == .number {
                    Button("Toevoegen", action: submit)
                        .accessibilityIdentifier("spelers.keyboardSubmit")
                }
                Spacer()
                // ⚠ "Klaar" is new copy, to confirm with the owner.
                Button("Klaar") { focus = nil }
                    .accessibilityIdentifier("spelers.keyboardDone")
            }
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
        // Wijzig opens the player in a sheet (#149). Swiping it down cancels, as Annuleren does.
        .sheet(item: Binding(get: { model.editing }, set: { if $0 == nil { model.cancelEditing() } })) { player in
            EditPlayerSheet(model: model, player: player)
        }
    }

    @ViewBuilder
    private var entrySection: some View {
        Section {
            if model.isFull {
                Text("Maximaal \(Roster.maxPlayers) spelers. Verwijder eerst een speler om er een toe te voegen.")
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("spelers.full")
            } else {
                // The placeholders in muted, the text in ink: both pairs on the page (`WisselColors.textPairs`).
                TextField("Voornaam", text: $name, prompt: Text("Voornaam").foregroundStyle(WisselColors.muted))
                    // Autocorrect off, so a name such as Fien or Lien stays as typed (as in the web app, #61).
                    // ⚠ Spellcheck is left at the system default, which UIKit documents as on only while autocorrect
                    // is on; SwiftUI has no spellcheck modifier and a UI test cannot read the setting.
                    .autocorrectionDisabled(true)
                    .textInputAutocapitalization(.words)
                    .textContentType(Self.noAutoFill)
                    .submitLabel(.next)
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .number }
                    .onChange(of: name) { _, new in
                        if new.count > SpelersModel.maxName { name = String(new.prefix(SpelersModel.maxName)) }
                    }
                    .accessibilityIdentifier("spelers.name")
                    .id(nameField)
                    .task(id: nameFocusAsked) {
                        guard nameFocusAsked else { return }
                        try? await Task.sleep(for: .milliseconds(300))
                        guard nameFocusAsked, !Task.isCancelled else { return }
                        focus = nil
                        focus = .name
                    }
                TextField("Rugnummer", text: $number, prompt: Text("Rugnummer").foregroundStyle(WisselColors.muted))
                    .keyboardType(.numberPad)
                    .textContentType(Self.noAutoFill)
                    .focused($focus, equals: .number)
                    .onChange(of: number) { _, new in
                        if new.count > SpelersModel.maxNumber { number = String(new.prefix(SpelersModel.maxNumber)) }
                    }
                    .accessibilityIdentifier("spelers.number")
                // Not glass: glass is for the bars, not for content (#167). The form's primary action, so LED amber
                // with black text, the pair `WisselColors.textPairs` allows on the signal fill (plan decision #49).
                Button(action: submit) {
                    Text("Toevoegen")
                        .foregroundStyle(WisselColors.onSignal)
                        .frame(minHeight: Self.rowButtonLabelHeight)
                }
                .buttonStyle(.borderedProminent)
                .tint(WisselColors.signal)
                .accessibilityIdentifier("spelers.submit")
            }
            if !model.message.isEmpty {
                // Ink on the page with a warning symbol: the page has no red pair in `WisselColors.textPairs`.
                WarningText(text: model.message, identifier: "spelers.message")
            }
        }
        .listRowBackground(WisselColors.page)
        .foregroundStyle(WisselColors.ink)
        .id(Self.entryRow)
    }

    @ViewBuilder
    private var playersSection: some View {
        Section {
            if model.roster.players.isEmpty {
                Text("Nog geen spelers. Voeg je spelers toe met voornaam en rugnummer.")
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("spelers.empty")
            } else {
                if !typeSize.isAccessibilitySize { PlayerColumnsHeader(columns: columns) }
                ForEach(model.sortedPlayers) { player in
                    row(player)
                }
            }
        } header: {
            if !model.roster.players.isEmpty {
                Text(SpelersModel.seasonNote(model.season.matches))
                    .textCase(nil)
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("spelers.season")
            }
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
            onEdit: {
                // The add form keeps what was typed in it; the keyboard goes down so the sheet has the screen.
                focus = nil
                model.startEditing(player)
            },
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

    private func submit() {
        if model.submit(name: name, number: number) {
            clearFields()
            focus = .name
        }
    }

    private func clearFields() {
        name = ""
        number = ""
    }
}

#Preview {
    NavigationStack {
        SpelersScreen(store: RosterStore(directory: FileManager.default.temporaryDirectory))
    }
}
