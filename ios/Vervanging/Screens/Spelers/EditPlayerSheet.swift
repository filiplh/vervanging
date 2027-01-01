import SwiftUI

/// The sheet Wijzig opens over the Spelers list (#149): the player's Voornaam and Rugnummer, Bewaren and Annuleren.
/// The list stays where it was behind it, so the coach can edit one player after another without scrolling back to
/// the top. Saving uses the model's checks; a refused value shows its message here, and the sheet stays open.
/// Swiping the sheet down is the same as Annuleren (the screen's binding cancels the edit). From XL up
/// the title stands over the fields instead of in the bar (#180). What is typed is kept in the model (#304), so it moves
/// to the form beside the list when the window becomes the Duo's inner screen (``PlayerEditorColumn``).
struct EditPlayerSheet: View {
    @Bindable var model: SpelersModel
    @FocusState private var focus: PlayerField?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    // On the 17 Pro and Duo outer display, the title fits between Annuleren and Bewaren through Large.
    // Starting at XL, give it the full width of the form (#180, #304).
    private var titleAboveFields: Bool { typeSize >= .xLarge }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if pinnedActions { actionBar }
                form
            }
            .background(WisselColors.page)
            // ⚠ "Speler wijzigen" is new copy, to confirm with the owner.
            .navigationTitle("Speler wijzigen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarVisibility(pinnedActions ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                // Hide the inline copy when the form supplies the heading.
                if titleAboveFields && !pinnedActions {
                    ToolbarItem(placement: .principal) {
                        Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
                    }
                }
                if !pinnedActions {
                    ToolbarItem(placement: .cancellationAction) { cancelButton }
                    ToolbarItem(placement: .confirmationAction) { saveButton }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Klaar") { focus = nil }
                        .accessibilityIdentifier("spelers.sheet.keyboardDone")
                }
            }
        }
        // Give the form the full sheet before the keyboard opens at accessibility sizes.
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
    }

    // On the Duo outer screen the system can scroll the navigation bar off the sheet when Rugnummer
    // gets the keyboard (#304). Keep one pair of actions outside the scrolling content at these sizes.
    private var pinnedActions: Bool { typeSize >= .accessibility3 }

    private var actionBar: some View {
        HStack {
            cancelButton.buttonStyle(.glass)
            Spacer(minLength: 8)
            saveButton
        }
        .controlSize(.large)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("spelers.sheet.actions")
    }

    private var cancelButton: some View {
        Button("Annuleren") {
            model.cancelEditing()
            dismiss()
        }
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("spelers.sheet.cancel")
    }

    private var saveButton: some View {
        Button("Bewaren", action: save)
            .buttonStyle(.glassProminent)
            .accessibilityShowsLargeContentViewer()
            .accessibilityIdentifier("spelers.sheet.save")
    }

    private var form: some View {
        Form {
            Section {
                PlayerNameField(name: $model.editName, identifier: "spelers.sheet.name")
                    .focused($focus, equals: .name)
                    .onSubmit { focus = .number }
                PlayerNumberField(number: $model.editNumber, identifier: "spelers.sheet.number")
                    .focused($focus, equals: .number)
            } header: {
                // On the shortest sheet the large heading can push the number under the keyboard.
                // Give that space to the fields while typing and restore the heading on dismissal.
                if titleAboveFields && (!pinnedActions || focus == nil) { heading }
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
    }

    /// "Speler wijzigen" over the fields, wrapping where it must, in ink on the page like the form.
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
        if model.saveTyped() {
            dismiss()
        } else if typeSize.isAccessibilitySize {
            // The warning needs the keyboard space even at sizes that still use the navigation bar.
            focus = nil
        }
    }
}
