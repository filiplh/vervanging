import SwiftUI
import VervangingCore

/// The sheet Wijzig opens over the Spelers list (#149): the player's Voornaam and Rugnummer, Bewaren and Annuleren.
/// The list stays where it was behind it, so the coach can edit one player after another without scrolling back to
/// the top. Saving uses the model's checks; a refused value shows its message here, and the sheet stays open.
/// Swiping the sheet down is the same as Annuleren (the screen's binding cancels the edit). At the accessibility sizes
/// the title stands over the fields instead of in the bar (#180).
struct EditPlayerSheet: View {
    let model: SpelersModel
    let player: Player
    @State private var name: String
    @State private var number: String
    @FocusState private var focus: Field?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum Field { case name, number }

    init(model: SpelersModel, player: Player) {
        self.model = model
        self.player = player
        _name = State(initialValue: player.name)
        _number = State(initialValue: player.number)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Voornaam", text: $name, prompt: Text("Voornaam").foregroundStyle(WisselColors.muted))
                        // The same field settings as the add sheet (#61, #145).
                        .autocorrectionDisabled(true)
                        .textInputAutocapitalization(.words)
                        .textContentType(SpelersScreen.noAutoFill)
                        .submitLabel(.next)
                        .focused($focus, equals: .name)
                        .onSubmit { focus = .number }
                        .onChange(of: name) { _, new in
                            if new.count > SpelersModel.maxName { name = String(new.prefix(SpelersModel.maxName)) }
                        }
                        .accessibilityIdentifier("spelers.sheet.name")
                    TextField("Rugnummer", text: $number, prompt: Text("Rugnummer").foregroundStyle(WisselColors.muted))
                        .keyboardType(.numberPad)
                        .textContentType(SpelersScreen.noAutoFill)
                        .focused($focus, equals: .number)
                        .onChange(of: number) { _, new in
                            if new.count > SpelersModel.maxNumber {
                                number = String(new.prefix(SpelersModel.maxNumber))
                            }
                        }
                        .accessibilityIdentifier("spelers.sheet.number")
                } header: {
                    if typeSize.isAccessibilitySize { heading }
                } footer: {
                    if !model.editMessage.isEmpty {
                        // Ink on the page with a warning symbol, as in the add sheet (#177).
                        WarningText(text: model.editMessage, identifier: "spelers.sheet.message")
                    }
                }
                .listRowBackground(WisselColors.page)
                .foregroundStyle(WisselColors.ink)
            }
            // The page of the Wisselbord look behind the form, so its text is on a fill `WisselColors.textPairs`
            // allows (#177). The fields and the copy stay as they were.
            .scrollContentBackground(.hidden)
            .background(WisselColors.page)
            // As on the list (#145): dragging the form down hides the keyboard, and so does Klaar above it.
            .scrollDismissesKeyboard(.interactively)
            // ⚠ "Speler wijzigen" is new copy, to confirm with the owner.
            .navigationTitle("Speler wijzigen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // At the accessibility sizes the bar has no room for the title between Annuleren and Bewaren: it was cut
                // to "Speler w…" on the iPhone 17 Pro and "Speler…" on the Duo's outer screen at Accessibility L (#180).
                // There the bar shows no title and the form starts with it as a heading (`heading`), which VoiceOver
                // reads as the sheet's header. ⚠ Moving the title over the fields is the agent's choice.
                if typeSize.isAccessibilitySize {
                    ToolbarItem(placement: .principal) {
                        Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Annuleren") {
                        model.cancelEditing()
                        dismiss()
                    }
                    .accessibilityIdentifier("spelers.sheet.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bewaren", action: save)
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("spelers.sheet.save")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Klaar") { focus = nil }
                        .accessibilityIdentifier("spelers.sheet.keyboardDone")
                }
            }
        }
        // ⚠ Medium first, so the list stays in view above the sheet; large when the coach drags it up or the
        // keyboard needs the room. Sized by the system to each screen (iPhone 17 Pro, the Duo's two screens).
        .presentationDetents([.medium, .large])
    }

    /// "Speler wijzigen" over the fields, at the accessibility sizes only: whole, wrapping where it must, in ink on the
    /// page like the form.
    private var heading: some View {
        Text("Speler wijzigen")
            .font(.title3.weight(.semibold))
            .foregroundStyle(WisselColors.ink)
            .textCase(nil)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("spelers.sheet.title")
    }

    private func save() {
        if model.saveEditing(name: name, number: number) { dismiss() }
    }
}
