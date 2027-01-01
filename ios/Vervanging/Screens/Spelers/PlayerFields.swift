import SwiftUI

/// The field of a player form that has the keyboard.
enum PlayerField: Hashable { case name, number }

/// Voornaam, with the settings every player form shares (the add sheet, the edit sheet and the form beside the list).
struct PlayerNameField: View {
    @Binding var name: String
    let identifier: String

    var body: some View {
        // The placeholder in muted, the text in ink: both pairs on the page (`WisselColors.textPairs`).
        TextField("Voornaam", text: $name, prompt: Text("Voornaam").foregroundStyle(WisselColors.muted))
            // Autocorrect off, so a name such as Fien or Lien stays as typed (as in the web app, #61).
            // ⚠ Spellcheck is left at the system default, which UIKit documents as on only while autocorrect is on;
            // SwiftUI has no spellcheck modifier and a UI test cannot read the setting.
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.words)
            .textContentType(SpelersScreen.noAutoFill)
            .submitLabel(.next)
            .onChange(of: name) { _, new in
                if new.count > SpelersModel.maxName { name = String(new.prefix(SpelersModel.maxName)) }
            }
            .accessibilityIdentifier(identifier)
    }
}

/// Rugnummer, shared like ``PlayerNameField``.
struct PlayerNumberField: View {
    @Binding var number: String
    let identifier: String

    var body: some View {
        TextField("Rugnummer", text: $number, prompt: Text("Rugnummer").foregroundStyle(WisselColors.muted))
            .keyboardType(.numberPad)
            .textContentType(SpelersScreen.noAutoFill)
            .onChange(of: number) { _, new in
                if new.count > SpelersModel.maxNumber { number = String(new.prefix(SpelersModel.maxNumber)) }
            }
            .accessibilityIdentifier(identifier)
    }
}
