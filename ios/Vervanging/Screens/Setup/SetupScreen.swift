import SwiftUI
import VervangingCore

/// The match setup on one screen (plan decisions #7, #10, #19, #20): who is present, the basisvijf, the schema, the
/// history switch, the opponent, the plan grid with swaps, and Start. Copy and behaviour follow the web app's setup
/// screen (`setupScreen` in `public/js/setup.js`). On the Duo's inner screen the plan sits beside the rest (#105), the
/// whole plan in view without scrolling (#179). Start sits in a bar pinned to the bottom, always in view (#150).
struct SetupScreen: View {
    let rosterStore: RosterStore
    let setupStore: SetupStore
    /// Opens the Spelers screen, for a roster of fewer than five players.
    var onShowSpelers: () -> Void = {}
    /// Takes the started match to the live screen (#102).
    var onStart: (StartedMatch) -> Void = { _ in }
    /// Back to the match that is running, when there is one: setup then leads back to it, and Start asks before it
    /// replaces that match (`hasRunningMatch` in `public/js/setup.js`).
    var runningMatch: (() -> Void)?
    /// Set on the copy the debug canvas shows (`DebugCanvas`, debug builds only).
    var inCanvas = false

    @State private var model: SetupModel?

    var body: some View {
        #if DEBUG
        if !inCanvas, DebugCanvas.showsSetup { canvasHost } else { screen }
        #else
        screen
        #endif
    }

    #if DEBUG
    /// Debug builds with `VERVANGING_CANVAS` and `VERVANGING_CANVAS_SETUP=1` set: the setup is shown in the debug canvas,
    /// at the inner screen's size, instead of here (#179), as the live screen is (#143).
    private var canvasHost: some View {
        Color.clear
            .toolbar(.hidden, for: .navigationBar)
            // Shown again when the simulator turns, so the canvas fits the screen. Keyed on the window's size.
            .onGeometryChange(for: CGSize.self) { proxy in
                CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                       height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
            } action: { _ in
                DebugCanvas.hide(.setup)
                DebugCanvas.show(NavigationStack {
                    SetupScreen(rosterStore: rosterStore, setupStore: setupStore, onShowSpelers: onShowSpelers,
                                onStart: onStart, runningMatch: runningMatch, inCanvas: true)
                }, for: .setup)
                DebugCanvas.shot(.setup)
            }
            .onDisappear { DebugCanvas.hide(.setup) }
    }
    #endif

    private var screen: some View {
        Group {
            if let model {
                SetupContent(model: model, onShowSpelers: onShowSpelers, onStart: onStart, runningMatch: runningMatch)
            } else {
                Color.clear
            }
        }
        .navigationTitle("Match")
        // The roster can change on the Spelers screen in between, and the team history when a match ends or is cleared
        // (#104): open setup again from the stored roster and history then, as the web app draws its setup again from
        // the store each time the Match screen opens. The history file sits beside the setup file.
        .onAppear {
            let roster = rosterStore.load()
            let matches = HistoryStore(directory: setupStore.fileURL.deletingLastPathComponent()).load().matches
            if model?.roster != roster || model?.history.matches != matches {
                model = SetupModel(roster: roster, store: setupStore, matches: matches)
            }
        }
        #if DEBUG
        .onChange(of: model?.start) { if inCanvas { DebugCanvas.shot(.setup) } }
        .onChange(of: model?.rows.map(\.id)) { if inCanvas { DebugCanvas.shot(.setup) } }
        #endif
    }
}

private struct SetupContent: View {
    @Bindable var model: SetupModel
    let onShowSpelers: () -> Void
    let onStart: (StartedMatch) -> Void
    let runningMatch: (() -> Void)?

    @State private var askingToReplace = false
    /// The wide layout, for the iPhone Duo's inner screen (#105): chosen from the window's size.
    @State private var layout = WideLayout.Kind.phone
    /// The wide layout's plan column (#179): the height between its bars, the height of what the column holds above the
    /// plan's last row besides the rows themselves, and the plan's row pitch, chosen from those two so the whole plan
    /// fits.
    @State private var planRoom: CGFloat = 0
    @State private var planOther: CGFloat = 0
    @State private var planPitch = PlanGrid.fullPitch
    /// Whether the keyboard is up for Tegenstander.
    @FocusState private var opponentFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The text's height in Terug naar de match and Naar Spelers: with the bordered style's own padding each button is
    /// a 44 pt tap target (#167).
    static let buttonLabelHeight: CGFloat = 30

    var body: some View {
        if model.players.count < SetupModel.onCourt {
            tooFewPlayers
        } else {
            columns
            .measuresWideLayout($layout)
            // VoiceOver reads a new message, such as "Lotte en Fien geruild." after a swap or why a swap was refused,
            // while its focus stays on the plan row that was tapped (#180).
            .onChange(of: model.message) { _, text in Announcer.post(text) }
            #if DEBUG
            .background(alignment: .topTrailing) { AnnouncementProbe() }
            #endif
            // A large title stands over the left column only and would leave an empty band above the plan, so the wide
            // layout has a small title and both columns start right under it (#143).
            .navigationBarTitleDisplayMode(layout.isWide ? .inline : .automatic)
            // The keyboard for Tegenstander gets a way down (#143, as on Spelers in #145): Klaar above the keyboard, and
            // dragging the setup down hides it (on each list, `scrollDismissesKeyboard`).
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    // ⚠ "Klaar" is new copy (also on Spelers, #145), to confirm with the owner.
                    Button("Klaar") { opponentFocused = false }
                        .accessibilityIdentifier("setup.keyboardDone")
                }
            }
            // Asked before anything is saved, so Annuleren keeps the running match and its setup untouched.
            .alert("De lopende match stoppen en een nieuwe beginnen?", isPresented: $askingToReplace) {
                // ⚠ New label: the web app's confirm has the browser's own OK button.
                Button("Nieuwe match", role: .destructive, action: startNow)
                Button("Annuleren", role: .cancel) {}
            }
        }
    }

    /// Everything before the plan: back to a running match, who is present, the schema, the history and the opponent.
    @ViewBuilder
    private var setupSections: some View {
        if let runningMatch {
            Section { backToMatch(runningMatch) }
                .listRowBackground(WisselColors.page)
        }
        attendanceSection
        scheduleSection
        historySection
        opponentSection
    }

    /// The phone layout is one list: the setup, then the plan, with Start in a bar under it. The wide layout puts the
    /// setup in a narrower list on the left and the plan beside it, so the whole plan grid and Start are in view without
    /// scrolling on the Duo's inner screen (decision #41). Each column keeps its content inside its own margins, so a
    /// clear gap sets the two apart (#143). ⚠ Column widths and gap chosen by the agent.
    ///
    /// Both layouts share this one structure, so the setup list is the same list in each and survives a switch between
    /// them (#253). A switch comes while the system still animates the screen's turn (seen in the simulator, where the
    /// tests turn a phone); were the list rebuilt then, the old one would go with that animation unfinished on its
    /// bottom edge effect, the animation would never report its end, and the app would never count as idle again for
    /// XCTest. ⚠ An unfold of a real Duo was not tried; it may switch the layout the same way.
    private var columns: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                List {
                    setupSections
                    if !layout.isWide { planSection }
                }
                .wisselPage()
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.leading, layout.isWide ? 16 : nil, for: .scrollContent)
                .contentMargins(.trailing, layout.isWide ? 12 : nil, for: .scrollContent)
                .frame(width: layout.isWide ? min(332, max(296, proxy.size.width * 0.4)) : nil)
                // In the wide layout Start sits under the plan column instead (#150).
                .safeAreaBar(edge: .bottom) {
                    if !layout.isWide { startBar }
                }
                if layout.isWide { planColumn }
            }
        }
    }

    /// The plan column of the wide layout (#179): "Plan", a message, and the dot-matrix plan with its rows as tall as
    /// the room allows, up to the phone's 44 pt, so all of them fit between the navigation bar and the Start bar; the
    /// hint on swapping sits under the plan. Only where even the least row pitch does not fit (the accessibility text
    /// sizes, or more players than the room holds) does the column scroll. ⚠ Arrangement chosen by the agent.
    private var planColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Plan")
                        .font(.headline)
                        .foregroundStyle(WisselColors.muted)
                        .accessibilityAddTraits(.isHeader)
                    if let missing = model.missing {
                        Text(missing)
                            .foregroundStyle(WisselColors.muted)
                            .accessibilityIdentifier("setup.note")
                    }
                    setupMessage
                    if let plan = model.plan {
                        PlanGrid(rows: model.rows, blocks: plan.blocks, blocksPerQuarter: plan.blocksPerQuarter,
                                 starters: plan.start.count, selected: model.selected, onTap: model.tapRow,
                                 pitch: planPitch)
                    }
                }
                // Measured with the pitch and the rows this layout drew, so the rows' share comes off exactly; a pitch
                // set since then does not count twice.
                .onGeometryChange(for: CGFloat.self) { [pitch = planPitch, rows = planRows] proxy in
                    proxy.size.height - PlanGrid.rowsHeight(pitch: pitch, rows: rows)
                } action: { other in
                    planOther = other
                    fitPlan()
                }
                if model.plan != nil {
                    swapHint.fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .padding(.vertical, Self.planColumnPadding)
        }
        // The room between the bars: the whole visible height less the insets the bars take (the container size
        // already leaves them out, seen in the simulator on iOS 27.2).
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.visibleRect.height - geometry.contentInsets.top - geometry.contentInsets.bottom
        } action: { _, room in
            planRoom = room
            fitPlan()
        }
        .onChange(of: planRows) { fitPlan() }
        // The system's hard edge under the Start bar, as under the Wissel bar on the live screen (#175): with 15
        // players turned the hint under the plan sits behind the bar until scrolled to, and must not show through the
        // glass.
        .scrollEdgeEffectStyle(.hard, for: .bottom)
        .scrollDismissesKeyboard(.interactively)
        .background(WisselColors.page)
        .accessibilityIdentifier("setup.planColumn")
        // Under the plan column only, so the plan stays right above Start (#150).
        .safeAreaBar(edge: .bottom) { startBar }
    }

    /// The space above and below the plan column's content.
    private static let planColumnPadding: CGFloat = 12

    /// The rows the plan column's grid shows: none while there is no plan.
    private var planRows: Int { model.plan == nil ? 0 : model.rows.count }

    /// Picks the plan's row pitch for the room the column has, less what it holds besides the rows. That other part
    /// does not change with the pitch, so the next measurement gives the same pitch and the layout settles at once.
    private func fitPlan() {
        guard layout.isWide, !typeSize.isAccessibilitySize, planRoom > 0, planRows > 0 else {
            if planPitch != PlanGrid.fullPitch { planPitch = PlanGrid.fullPitch }
            return
        }
        let pitch = PlanGrid.pitch(fitting: planRoom - 2 * Self.planColumnPadding - planOther, rows: planRows)
        if pitch != planPitch { planPitch = pitch }
    }

    /// "Terug naar de match", while a match is running (P1-2 in docs/spikes/2026-ui-review.md).
    private func backToMatch(_ action: @escaping () -> Void) -> some View {
        // Not glass: glass is for the bars, not for screen content (#167).
        Button(action: action) { Text("Terug naar de match").frame(minHeight: Self.buttonLabelHeight) }
            .buttonStyle(.borderedProminent)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("setup.backToMatch")
    }

    private var tooFewPlayers: some View {
        VStack(spacing: 16) {
            if let runningMatch { backToMatch(runningMatch) }
            Text("Voeg eerst minstens \(SetupModel.onCourt) spelers toe bij Spelers.")
                .multilineTextAlignment(.center)
                .foregroundStyle(WisselColors.muted)
                .accessibilityIdentifier("setup.tooFew")
            Button(action: onShowSpelers) { Text("Naar Spelers").frame(minHeight: Self.buttonLabelHeight) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("setup.toSpelers")
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WisselColors.page)
    }

    // MARK: - Aanwezig en basisvijf

    /// The players as a table (#176): the column labels, then one row per player. The rows set their own height (the
    /// 44 pt "B" key), so the list adds no padding above or below them.
    private var attendanceSection: some View {
        Section {
            AttendanceHeader()
                .listRowInsets(Self.tableInsets)
                .listRowSeparator(.hidden)
            ForEach(model.players) { player in
                AttendanceRow(player: player,
                              isPresent: model.isPresent(player.id),
                              inStart: model.isStarter(player.id),
                              canToggleStart: model.canToggleStart(player.id),
                              onTogglePresent: { model.togglePresent(player.id) },
                              onToggleStart: { model.toggleStart(player.id) })
                    .listRowInsets(Self.tableInsets)
                    .listRowSeparator(.hidden)
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Aanwezig en basisvijf")
                    .foregroundStyle(WisselColors.muted)
                Text("Aanwezig: \(model.present.count) · Basisvijf: \(model.start.count) van \(SetupModel.onCourt)")
                    .font(.footnote)
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("setup.counts")
            }
        }
        .listRowBackground(WisselColors.page)
    }

    /// The table's row margins: none above and below, and the list's usual 16 pt at the sides, which also keeps the
    /// wide layout's gap between the two columns (#143).
    private static let tableInsets = EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)

    // MARK: - Schema and history

    private var scheduleSection: some View {
        Section {
            Picker("Schema", selection: Binding(get: { model.schedule }, set: { model.setSchedule($0) })) {
                Text("Gelijke minuten").tag("equal")
                Text("Blokken van 5 minuten").tag("five")
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .foregroundStyle(WisselColors.ink)
        } header: {
            Text("Schema").foregroundStyle(WisselColors.muted)
        }
        .listRowBackground(WisselColors.page)
    }

    private var historySection: some View {
        Section {
            Toggle("Houd rekening met vorige matchen",
                   isOn: Binding(get: { model.history.useHistory }, set: { model.setUseHistory($0) }))
                .foregroundStyle(WisselColors.ink)
                .accessibilityIdentifier("setup.useHistory")
        } header: {
            Text("Vorige matchen").foregroundStyle(WisselColors.muted)
        } footer: {
            Group {
                let count = model.history.matches.count
                if count == 0 {
                    Text("Nog geen matchen bewaard.")
                } else if count == 1 {
                    Text("1 match bewaard. Aan: de extra blokken gaan naar wie in vorige matchen het minst speelde.")
                } else {
                    Text("\(count) matchen bewaard. Aan: de extra blokken gaan naar wie in vorige matchen het minst speelde.")
                }
            }
            .foregroundStyle(WisselColors.muted)
            .accessibilityIdentifier("setup.historyNote")
        }
        .listRowBackground(WisselColors.page)
    }

    private var opponentSection: some View {
        Section {
            // The placeholder in muted, the text in ink: both pairs on the page (`WisselColors.textPairs`).
            TextField("Tegenstander (niet verplicht)", text: $model.opponent,
                      prompt: Text("Tegenstander (niet verplicht)").foregroundStyle(WisselColors.muted))
                .foregroundStyle(WisselColors.ink)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.words)
                .focused($opponentFocused)
                .onChange(of: model.opponent) { _, new in
                    if new.count > 40 { model.opponent = String(new.prefix(40)) }
                }
                .accessibilityIdentifier("setup.opponent")
        }
        .listRowBackground(WisselColors.page)
    }

    // MARK: - Plan

    /// The phone's plan: a section of the one list.
    private var planSection: some View {
        Section {
            if let missing = model.missing {
                Text(missing)
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityIdentifier("setup.note")
            } else if model.plan != nil {
                swapHint
            }
            setupMessage
            if let plan = model.plan {
                // The board is the row itself: it sits on the page with the list's margins, and the grid inside it
                // keeps the 10 pt it had from the card's edge before (#143).
                PlanGrid(rows: model.rows, blocks: plan.blocks, blocksPerQuarter: plan.blocksPerQuarter,
                         starters: plan.start.count, selected: model.selected, onTap: model.tapRow)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        } header: {
            Text("Plan").foregroundStyle(WisselColors.muted)
        }
        .listRowBackground(WisselColors.page)
    }

    /// How to swap two rows of the plan.
    private var swapHint: some View {
        Text("Tik twee spelers aan om hun rijen te ruilen: twee van de basisvijf, of twee die er niet in staan.")
            .font(.footnote)
            .foregroundStyle(WisselColors.muted)
            .accessibilityIdentifier("setup.note")
    }

    /// The last message, if any. A failed save is page red with a warning symbol (#225), so it never relies on colour
    /// alone; any other message is ink on the page.
    @ViewBuilder
    private var setupMessage: some View {
        if !model.message.isEmpty {
            let failed = model.message == SetupModel.saveFailed
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if failed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .accessibilityHidden(true)
                }
                Text(model.message)
                    .accessibilityIdentifier("setup.message")
                    .accessibilityAddTraits(.updatesFrequently)
            }
            .foregroundStyle(failed ? WisselColors.pageRed : WisselColors.ink)
        }
    }

    /// Ander plan and Start in a bar pinned to the bottom (glass stays in the bars, plan decision #37), like the Wissel
    /// bar on the live screen, so Start is in view without scrolling past a long plan (#150). The list scrolls its last rows up above the bar. While the keyboard
    /// is up for Tegenstander the bar steps aside, so it never sits on Klaar's toolbar or hides the field. ⚠ Ander plan
    /// moving into the bar beside Start, and the bar leaving while typing, are the agent's choices. Its text grows no
    /// further than Accessibility L (the size #180 aims at), so at the largest sizes it stays a bar instead of covering
    /// the rows; a long press shows the label large, as on the system's own bars (#200). ⚠ The cap is the agent's
    /// choice.
    @ViewBuilder
    private var startBar: some View {
        if !opponentFocused {
            HStack {
                // The shuffle symbol only at the usual text sizes: at the accessibility sizes it would cut the label.
                Button(action: model.anotherPlan) {
                    Label("Ander plan", systemImage: "shuffle")
                        .labelStyle(AnotherPlanLabelStyle(showsIcon: !typeSize.isAccessibilitySize))
                }
                .buttonStyle(.glass)
                .disabled(model.plan == nil)
                .accessibilityShowsLargeContentViewer()
                .accessibilityIdentifier("setup.anotherPlan")
                Spacer()
                // The one amber action (plan decision #49): LED amber glass with black text, Start in the board's
                // label type.
                Button(action: start) { Text("Start").wisselLabel(.headline) }
                    .buttonStyle(.glassProminent)
                    .tint(WisselColors.signal)
                    .foregroundStyle(WisselColors.onSignal)
                    .disabled(!model.canStart)
                    .accessibilityShowsLargeContentViewer()
                    .accessibilityIdentifier("setup.start")
            }
            // One line; at the accessibility sizes two where one does not fit, as in the inner screen's narrow plan
            // column upright, where Ander plan was cut to "Ander pl…" at Accessibility L (#180). Where it fits, as on
            // the phone, it stays one line.
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
            .multilineTextAlignment(.center)
            .controlSize(.large)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("setup.actions")
        }
    }

    private func start() {
        if runningMatch != nil { askingToReplace = true } else { startNow() }
    }

    private func startNow() {
        guard let match = model.startMatch() else { return }
        onStart(match)
    }
}

/// Ander plan's label: the shuffle symbol and the title, or the title alone.
private struct AnotherPlanLabelStyle: LabelStyle {
    let showsIcon: Bool

    func makeBody(configuration: Configuration) -> some View {
        if showsIcon {
            Label(configuration)
        } else {
            configuration.title
        }
    }
}

private extension View {
    /// The Wisselbord page behind a setup list: white in light mode, black in dark mode, instead of the grouped grey.
    /// Its rows may be as low as 44 pt, so the table's rows are the height of their targets, as in the spike's proof.
    func wisselPage() -> some View {
        scrollContentBackground(.hidden)
            .background(WisselColors.page)
            .environment(\.defaultMinListRowHeight, AttendanceTable.target)
    }
}

#Preview {
    NavigationStack {
        SetupScreen(rosterStore: RosterStore(directory: FileManager.default.temporaryDirectory),
                    setupStore: SetupStore(directory: FileManager.default.temporaryDirectory))
    }
}
