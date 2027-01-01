import SwiftUI
import VervangingCore

/// The season summary over the roster (#304, the owner's approved proposal): the number of players out of 15 and the
/// number of matches this season, on the near-black board in light and dark mode alike. Tapping it opens Dit seizoen
/// (``SeasonSheet``). The count is LED amber, as the proposal draws it; every other text is white, the pairs
/// `WisselColors.textPairs` allows on the board.
struct SeasonCard: View {
    let players: Int
    let matches: Int
    let action: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            Group {
                if typeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        count
                        HStack { season(.leading); Spacer(minLength: 8); chevron }
                    }
                } else {
                    HStack(spacing: 12) {
                        count
                        Spacer(minLength: 8)
                        season(.trailing)
                        chevron
                    }
                }
            }
            .foregroundStyle(WisselColors.boardText)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(WisselColors.board, in: shape)
            // The board's edge, as on the live screen's boards, so it stands off a black page.
            .overlay(shape.strokeBorder(WisselColors.boardText.opacity(0.16), lineWidth: 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("\(players) van \(Roster.maxPlayers) spelers"))
        .accessibilityValue(Text("\(SpelersModel.matchesText(matches)) dit seizoen"))
        .accessibilityIdentifier("spelers.season")
    }

    private var shape: some InsettableShape { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    private var count: some View {
        HStack(spacing: 10) {
            Text(verbatim: String(players))
                .wisselBoardNumber(size: 46)
                .foregroundStyle(WisselColors.signal)
            VStack(alignment: .leading, spacing: 0) {
                Text("van \(Roster.maxPlayers)")
                Text("spelers")
            }
            .font(.subheadline.weight(.semibold))
        }
        // Whole at every text size; beside it "Nog geen matchen" wraps where the card is narrow.
        .fixedSize(horizontal: true, vertical: false)
    }

    private func season(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            // "Nog geen matchen" may take two lines; a count stays on one, a little smaller where the card is narrow.
            Text(verbatim: SpelersModel.matchesText(matches)).font(.body.weight(.semibold)).lineLimit(matches == 0 ? 2 : 1)
            Text("Dit seizoen").font(.footnote).lineLimit(1)
        }
        .minimumScaleFactor(0.6)
        .multilineTextAlignment(alignment == .leading ? .leading : .trailing)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
    }
}

/// Dit seizoen (#304): what the season totals on the roster are, and "Wis geschiedenis" (decision #10), which asks first
/// and then empties the team history, so every total is back to 0. Both sat on the list itself before.
struct SeasonSheet: View {
    let model: SpelersModel
    @State private var clearing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(SpelersModel.seasonNote(model.season.matches))
                        .foregroundStyle(WisselColors.ink)
                        .accessibilityIdentifier("spelers.seasonNote")
                }
                .listRowBackground(WisselColors.page)
                Section {
                    // Ink, not the system red: the page has no red pair for an action in `WisselColors.textPairs`; the
                    // alert asks first.
                    Button("Wis geschiedenis", systemImage: "trash", role: .destructive) { clearing = true }
                        .foregroundStyle(model.season.matches == 0 ? WisselColors.muted : WisselColors.ink)
                        .disabled(model.season.matches == 0)
                        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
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
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(WisselColors.page)
            .navigationTitle("Dit seizoen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klaar") { dismiss() }
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("spelers.seasonSheet.done")
                }
            }
            .alert(Text("De geschiedenis van alle vorige matchen wissen?"), isPresented: $clearing) {
                Button("Wis geschiedenis", role: .destructive) { model.clearHistory() }
                Button("Annuleren", role: .cancel) {}
            }
        }
        .presentationDetents([.medium, .large])
    }
}
