import SwiftUI
import VervangingCore

/// The sheet the toolbar + (and the empty roster's Toevoegen) opens over the Spelers list (#241): Voornaam, Rugnummer
/// and Toevoegen, in the edit sheet's look (``EditPlayerSheet``). It stays open while the coach adds a whole squad:
/// after each Toevoegen the fields clear and the focus goes back to Voornaam. Klaar closes it, as does swiping it down.
/// On a full roster the form gives way to the web app's message, as the form on the list did before.
///
/// The fields and their accessibility identifiers are the ones the form at the top of the list had (`spelers.name`,
/// `spelers.number`, `spelers.submit`, `spelers.message`, `spelers.full`, `spelers.keyboardSubmit`,
/// `spelers.keyboardDone`), so VoiceOver and the UI tests read the same.
struct AddPlayerSheet: View {
    let model: SpelersModel
    @State private var name = ""
    @State private var number = ""
    @FocusState private var focus: Field?
    /// Set once the sheet has finished sliding in (``PresentationCompletion``).
    @State private var presented = false
    @Environment(\.dismiss) private var dismiss

    private enum Field { case name, number }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if model.isFull {
                        Text("Maximaal \(Roster.maxPlayers) spelers. Verwijder eerst een speler om er een toe te voegen.")
                            .foregroundStyle(WisselColors.muted)
                            .accessibilityIdentifier("spelers.full")
                    } else {
                        fields
                    }
                } footer: {
                    // Why the entry was refused, else that the last save failed. Ink on the page with a warning
                    // symbol, as in the edit sheet (#177).
                    if !footerMessage.isEmpty {
                        WarningText(text: footerMessage, identifier: "spelers.message")
                    }
                }
                .listRowBackground(WisselColors.page)
                .foregroundStyle(WisselColors.ink)
            }
            // The edit sheet's page behind the form, so its text is on a fill `WisselColors.textPairs` allows (#177).
            .scrollContentBackground(.hidden)
            .background(WisselColors.page)
            // As in the edit sheet (#145): dragging the form down hides the keyboard.
            .scrollDismissesKeyboard(.interactively)
            // ⚠ "Spelers toevoegen" is new copy, to confirm with the owner (decision #52).
            .navigationTitle("Spelers toevoegen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("spelers.addSheet.done")
                }
                ToolbarItemGroup(placement: .keyboard) {
                    // On the number field, the last one to fill, the player can be added from here too (the same
                    // action as the form's button), so entering a squad stays quick.
                    if focus == .number {
                        Button("Toevoegen", action: submit)
                            .accessibilityIdentifier("spelers.keyboardSubmit")
                    }
                    Spacer()
                    // Klaar means one thing in this sheet: done adding. Above the keyboard it closes the sheet like
                    // the Klaar in the bar, rather than only hiding the keyboard as in the edit sheet, so the two
                    // buttons with the same word never do different things side by side.
                    // ⚠ The agent's call, to confirm with the owner.
                    Button("Klaar") { dismiss() }
                        .accessibilityIdentifier("spelers.keyboardDone")
                }
            }
        }
        // ⚠ As the edit sheet: medium first, so the list and the players just added stay in view above it; large when
        // the coach drags it up or the keyboard needs the room. Sized by the system to each screen.
        .presentationDetents([.medium, .large])
        // The coach tapped + to add, so the name field is ready with the keyboard up. Asked once the sheet has
        // finished sliding in, as UIKit reports it: a focus given while it is still appearing brings the keyboard up
        // without the toolbar above it (no Klaar, no Toevoegen on the number pad; seen in the simulator). A fixed
        // delay was the first try; the review of #248 asked for the presentation's own end instead.
        .background(PresentationCompletion { presented = true })
        .onChange(of: presented) { _, done in
            if done && focus == nil && !model.isFull { focus = .name }
        }
    }

    /// The refusal, or else the failed save, for the line under the form.
    private var footerMessage: String { model.message.isEmpty ? model.saveFailure : model.message }

    @ViewBuilder
    private var fields: some View {
        // The placeholders in muted, the text in ink: both pairs on the page (`WisselColors.textPairs`).
        TextField("Voornaam", text: $name, prompt: Text("Voornaam").foregroundStyle(WisselColors.muted))
            // Autocorrect off, so a name such as Fien or Lien stays as typed (as in the web app, #61).
            // ⚠ Spellcheck is left at the system default, which UIKit documents as on only while autocorrect is on;
            // SwiftUI has no spellcheck modifier and a UI test cannot read the setting.
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.words)
            .textContentType(SpelersScreen.noAutoFill)
            .submitLabel(.next)
            .focused($focus, equals: .name)
            .onSubmit { focus = .number }
            .onChange(of: name) { _, new in
                if new.count > SpelersModel.maxName { name = String(new.prefix(SpelersModel.maxName)) }
            }
            .accessibilityIdentifier("spelers.name")
        TextField("Rugnummer", text: $number, prompt: Text("Rugnummer").foregroundStyle(WisselColors.muted))
            .keyboardType(.numberPad)
            .textContentType(SpelersScreen.noAutoFill)
            .focused($focus, equals: .number)
            .onChange(of: number) { _, new in
                if new.count > SpelersModel.maxNumber { number = String(new.prefix(SpelersModel.maxNumber)) }
            }
            .accessibilityIdentifier("spelers.number")
        // Not glass: glass is for the bars, not for content (#167). The form's primary action, so LED amber with black
        // text, the pair `WisselColors.textPairs` allows on the signal fill (plan decision #49).
        Button(action: submit) {
            Text("Toevoegen")
                .foregroundStyle(WisselColors.onSignal)
                .frame(minHeight: SpelersScreen.rowButtonLabelHeight)
        }
        .buttonStyle(.borderedProminent)
        .tint(WisselColors.signal)
        .accessibilityIdentifier("spelers.submit")
    }

    private func submit() {
        if model.submit(name: name, number: number) {
            name = ""
            number = ""
            // Quick entry: the next player's name. On a full roster the fields are gone and the focus with them.
            focus = model.isFull ? nil : .name
        }
    }
}
