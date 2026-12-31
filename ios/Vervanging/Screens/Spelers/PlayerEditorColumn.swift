import SwiftUI
import VervangingCore

/// The form beside the list on the iPhone Duo's inner screen (#304, the owner's approved proposal), where the phone has
/// its two sheets: Spelers toevoegen for as long as nobody is edited, Speler wijzigen after a tap on a pencil. A preview
/// on the board shows the jersey with the number and the name as they are typed. The checks, the messages and what is
/// typed are the model's, the same as in the sheets, so a fold or a turn halfway keeps the entry.
///
/// The fields, the buttons and their identifiers are the sheets' (`spelers.name`, `spelers.sheet.name`, …). The form's
/// own button is ink with the page's colour as its text: amber stays for the one action to Match. ⚠ That is the pair ink
/// on page the other way round, so it has the same contrast; it is not listed on its own in `WisselColors.textPairs`.
struct PlayerEditorColumn: View {
    @Bindable var model: SpelersModel
    let focus: FocusState<PlayerField?>.Binding
    @Binding var focusNewName: Bool
    /// Asks to remove the player being edited (the screen's own question).
    let onRemove: (Player) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title) private var jersey: CGFloat = 66

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let player = model.editing { edit(player) } else { add }
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .padding(.vertical, 12)
        }
        .accessibilityIdentifier("spelers.editor")
        // As the list beside it: the bar with Naar Match has the page behind it.
        .scrollEdgeEffectHidden(true, for: .bottom)
        .scrollDismissesKeyboard(.interactively)
        .background(WisselColors.page)
        .overlay(alignment: .leading) {
            Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(width: 0.5).accessibilityHidden(true)
        }
        .foregroundStyle(WisselColors.ink)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                if model.editing == nil && focus.wrappedValue == .number {
                    Button("Toevoegen", action: submit).accessibilityIdentifier("spelers.keyboardSubmit")
                }
                Spacer()
                // Beside the list there is no sheet to close, so Klaar only takes the keyboard down, for both forms.
                Button("Klaar") { focus.wrappedValue = nil }
                    .accessibilityIdentifier(model.editing == nil ? "spelers.keyboardDone" : "spelers.sheet.keyboardDone")
            }
        }
    }

    // MARK: - Spelers toevoegen

    @ViewBuilder private var add: some View {
        heading("Spelers toevoegen")
        if model.isFull {
            Text("Maximaal \(Roster.maxPlayers) spelers. Verwijder eerst een speler om er een toe te voegen.")
                .foregroundStyle(WisselColors.muted)
                .accessibilityIdentifier("spelers.full")
        } else {
            preview(name: model.addName, number: model.addNumber, line: Text("Nieuwe speler"))
            labelled("Voornaam", .name) {
                PlayerNameField(name: $model.addName, identifier: "spelers.name")
            }
            .task {
                // Both forms use the same focus values. Wait until the old field has left the hierarchy.
                guard focusNewName else { return }
                await Task.yield()
                guard !Task.isCancelled else { return }
                focusNewName = false
                focus.wrappedValue = .name
            }
            labelled("Rugnummer", .number) {
                PlayerNumberField(number: $model.addNumber, identifier: "spelers.number")
            }
            // A refused entry; a failed save shows over the list, which is always in view here.
            if !model.message.isEmpty { WarningText(text: model.message, identifier: "spelers.entryMessage") }
            mainButton("Toevoegen", identifier: "spelers.submit", action: submit)
        }
    }

    private func submit() {
        // Quick entry, as in the sheet: the next player's name. On a full roster the fields are gone.
        if model.submitTyped() { focus.wrappedValue = model.isFull ? nil : .name }
    }

    // MARK: - Speler wijzigen

    @ViewBuilder private func edit(_ player: Player) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack { heading("Speler wijzigen"); Spacer(minLength: 8); cancelButton }
            VStack(alignment: .leading, spacing: 4) { heading("Speler wijzigen"); cancelButton }
        }
        preview(name: model.editName, number: model.editNumber,
                line: Text("\(SpelersModel.formatDuration(model.seasonSeconds(player))) dit seizoen"))
        labelled("Voornaam", .name) {
            PlayerNameField(name: $model.editName, identifier: "spelers.sheet.name")
        }
        labelled("Rugnummer", .number) {
            PlayerNumberField(number: $model.editNumber, identifier: "spelers.sheet.number")
        }
        if !model.editMessage.isEmpty { WarningText(text: model.editMessage, identifier: "spelers.sheet.message") }
        mainButton("Bewaren", identifier: "spelers.sheet.save") {
            if model.saveTyped() { focus.wrappedValue = nil }
        }
        Button(role: .destructive) { onRemove(player) } label: {
            Label("Speler verwijderen", systemImage: "trash")
                .frame(maxWidth: .infinity, minHeight: PlayerColumns.button)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Verwijder \("#\(player.number) \(player.name)")"))
        .accessibilityIdentifier("spelers.sheet.remove")
    }

    private var cancelButton: some View {
        Button {
            focus.wrappedValue = nil
            model.cancelEditing()
        } label: {
            Text("Annuleren").frame(minHeight: PlayerColumns.button).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(WisselColors.signalText)
        .accessibilityIdentifier("spelers.sheet.cancel")
    }

    // MARK: - Parts

    private func heading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.title3.weight(.bold))
            .frame(minHeight: PlayerColumns.button)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("spelers.sheet.title")
    }

    /// The jersey and the name as typed, on the board; a dash and "Voornaam" while a field is empty.
    private func preview(name: String, number: String, line: Text) -> some View {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let number = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = RosterStore.isJerseyNumber(number)
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        // At the accessibility sizes the name goes under the jersey, so it keeps the width of the board.
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        return stack {
            JerseyMark(number: valid ? number : "–", size: jersey).foregroundStyle(WisselColors.signal)
            VStack(alignment: .leading, spacing: 4) {
                Group {
                    if name.isEmpty {
                        Text("Voornaam").lineLimit(1).minimumScaleFactor(0.7)
                    } else {
                        Text(verbatim: name)
                    }
                }
                .font(.title3.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
                line.font(.footnote)
            }
            .foregroundStyle(WisselColors.boardText)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(WisselColors.board, in: shape)
        .overlay(shape.strokeBorder(WisselColors.boardText.opacity(0.16), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "#\(valid ? number : "–") \(name)"))
        .accessibilityIdentifier("spelers.preview")
    }

    /// A field under its label, in a box on the page; the box's line is thicker, in ink, while the field has the
    /// keyboard.
    private func labelled(_ title: LocalizedStringKey, _ field: PlayerField, @ViewBuilder content: () -> some View) -> some View {
        let focused = focus.wrappedValue == field
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            content()
                .focused(focus, equals: field)
                .onSubmit { focus.wrappedValue = .number }
                .padding(.horizontal, 14)
                .frame(minHeight: 48)
                .overlay(shape.strokeBorder(focused ? WisselColors.ink : WisselColors.muted, lineWidth: focused ? 2 : 1))
                .contentShape(shape)
                .onTapGesture { focus.wrappedValue = field }
        }
    }

    private func mainButton(_ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(WisselColors.page)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(WisselColors.ink, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
