import SwiftUI
import VervangingCore

/// Opstelling, the match setup on one screen (plan decisions #7, #10, #19, #20; #305, the owner's approved proposal): the
/// schema, the basisvijf on its board, the plan grid with swaps, the history switch, the opponent, and Start. Who is
/// present is edited in a sheet over it, Aanwezig, from the button in the bar. Rules and refusals follow the web app's
/// setup screen (`setupScreen` in `public/js/setup.js`). On the Duo's inner screen the plan sits beside the rest (#105),
/// the whole plan in view without scrolling (#179). Start sits in a bar pinned to the bottom, always in view (#150).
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
        // The screen shows Opstelling as its title (`SetupContent`); Match stays its name in the navigation stack, which
        // is what the live screen's back button says.
        .navigationTitle("Match")
        // The roster can change on the Spelers screen in between, and the team history when a match ends or is cleared
        // (#104): open setup again from the stored roster and history then, as the web app draws its setup again from
        // the store each time the Match screen opens. What the coach had prepared goes on over a change of the roster
        // (#305); a change of the history starts the next setup. The history file sits beside the setup file.
        .onAppear {
            let roster = rosterStore.load()
            let matches = HistoryStore(directory: setupStore.fileURL.deletingLastPathComponent()).load().matches
            if model?.roster != roster || model?.history.matches != matches {
                let draft = model?.history.matches == matches ? model : nil
                model = SetupModel(roster: roster, store: setupStore, matches: matches, draft: draft)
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
    /// The sheet over the screen: Aanwezig, or Basisvijf wijzigen (#305).
    @State private var editor: SetupEditor?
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
    /// The height Klaar over the keyboard takes, with a margin.
    private static let keyboardDoneRoom: CGFloat = 56
    /// The margins of text in the list: the boards take the list's whole width, and text starts just inside their edge.
    private static let textInsets = EdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)

    /// A roster too small for a match: the screen leads to Spelers, and Aanwezig and Start wait.
    private var tooFew: Bool { model.players.count < SetupModel.onCourt }
    /// Whether the plan stands beside the setup; with too few players there is no plan to show there.
    private var isWide: Bool { layout.isWide && !tooFew }

    var body: some View {
        columns
            .measuresWideLayout($layout)
            // VoiceOver reads a new message, such as "Lotte en Fien geruild." after a swap or why a swap was refused,
            // while its focus stays on the plan row that was tapped (#180).
            .onChange(of: model.message) { _, text in Announcer.post(text) }
            #if DEBUG
            .background(alignment: .topTrailing) { AnnouncementProbe() }
            #endif
            // The title stands in the bar beside Aanwezig, as in the proposal, in every layout: the schema and the basisvijf
            // start right under it, and in the wide layout the plan too (#143).
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .title) {
                    Text("Opstelling")
                        .font(.title.bold())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityAddTraits(.isHeader)
                }
                ToolbarItem(placement: .primaryAction) { attendanceButton }
                // The keyboard for Tegenstander gets a way down (#143, as on Spelers in #145): Klaar above the keyboard,
                // and dragging the setup down hides it (on each list, `scrollDismissesKeyboard`).
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    // ⚠ "Klaar" is new copy (also on Spelers, #145), to confirm with the owner.
                    Button("Klaar") { opponentFocused = false }
                        .accessibilityIdentifier("setup.keyboardDone")
                }
            }
            .sheet(item: $editor) { editor in
                switch editor {
                case .attendance:
                    AttendanceSheet(model: model)
                case let .replaceStarter(player):
                    ReplaceStarterSheet(question: String(localized: "Wie komt er in de basisvijf voor \(player.name)?"),
                                        candidates: model.bench) { model.replaceStarter(player.id, with: $0.id) }
                case let .bringIn(player):
                    ReplaceStarterSheet(question: String(localized: "Wie maakt er plaats voor \(player.name)?"),
                                        candidates: model.starters) { model.replaceStarter($0.id, with: player.id) }
                }
            }
            // Asked before anything is saved, so Annuleren keeps the running match and its setup untouched.
            .alert("De lopende match stoppen en een nieuwe beginnen?", isPresented: $askingToReplace) {
                // ⚠ New label: the web app's confirm has the browser's own OK button.
                Button("Nieuwe match", role: .destructive, action: startNow)
                Button("Annuleren", role: .cancel) {}
            }
    }

    private func openAttendance() { edit(.attendance) }

    /// Opens a sheet over the screen, with the keyboard for Tegenstander down.
    private func edit(_ next: SetupEditor) {
        opponentFocused = false
        editor = next
    }

    /// Aanwezig with how many are present, in the bar: it opens the sheet with everyone.
    private var attendanceButton: some View {
        Button(action: openAttendance) {
            HStack(spacing: 6) {
                Text("Aanwezig")
                Text(verbatim: String(model.present.count)).font(WisselType.number(.body))
            }
            .lineLimit(1)
        }
        .disabled(tooFew)
        .accessibilityLabel(Text("Aanwezig"))
        .accessibilityValue(Text("\(model.present.count) van \(model.players.count) spelers"))
        .accessibilityIdentifier("setup.attendance")
    }

    /// Everything besides the plan, over it on the phone: back to a running match, the schema and the basisvijf; on the
    /// inner screen also the bench. With too few players on the roster the schema leaves and the way to Spelers comes.
    private var lineupSection: some View {
        Section {
            if let runningMatch { backToMatch(runningMatch).listRowInsets(Self.textInsets) }
            if !tooFew { schedulePicker.listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0)) }
            // At the accessibility sizes the board fills the screen, so the way to Spelers comes before it.
            if tooFew, typeSize.isAccessibilitySize { toSpelers.listRowInsets(Self.textInsets) }
            StartingFiveBoard(starters: model.starters, canReplace: !tooFew && !model.bench.isEmpty, canFill: !tooFew,
                              onReplace: { player in edit(.replaceStarter(player)) }, onFill: openAttendance)
                // Room over and under it, or the section's rounded corners cut the board's.
                .listRowInsets(EdgeInsets(top: 10, leading: 0, bottom: 12, trailing: 0))
            if tooFew, !typeSize.isAccessibilitySize { toSpelers.listRowInsets(Self.textInsets) }
            if isWide, !model.bench.isEmpty {
                BenchGrid(players: model.bench, onPick: bringIn)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 20, trailing: 0))
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(WisselColors.page)
    }

    /// A tap on the bench: into an open spot of the basisvijf, or, when all five are taken, asking who makes room.
    private func bringIn(_ player: Player) {
        if model.canToggleStart(player.id) { model.toggleStart(player.id) } else { edit(.bringIn(player)) }
    }

    /// The phone layout is one list: the schema and the basisvijf, the plan right under them, then the history switch and
    /// the opponent, with Start in a bar under it. The wide layout puts all but the plan in a narrower list on the left
    /// and the plan beside it, so the whole plan grid and Start are in view without scrolling on the Duo's inner screen
    /// (decision #41). Each column keeps its content inside its own margins, so a clear gap sets the two apart (#143).
    /// ⚠ Column widths and gap chosen by the agent.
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
                    lineupSection
                    if !tooFew {
                        if !isWide { planSection }
                        historySection
                        opponentSection
                    }
                }
                .listSectionSpacing(.compact)
                .contentMargins(.top, 8, for: .scrollContent)
                .wisselPage()
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.leading, isWide ? 16 : loneMargin(proxy.size.width), for: .scrollContent)
                .contentMargins(.trailing, isWide ? 12 : loneMargin(proxy.size.width), for: .scrollContent)
                .frame(width: isWide ? min(332, max(296, proxy.size.width * 0.4)) : nil)
                // The bar has the page behind it, as on Spelers (#304), so the list needs no edge effect there.
                .scrollEdgeEffectHidden(true, for: .bottom)
                // In the wide layout Start sits under the plan column instead (#150).
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isWide { startBar }
                }
                if isWide { planColumn }
            }
        }
    }

    /// The side margins when the setup stands alone on the inner screen (too few players, so no plan beside it): it keeps
    /// the width of a phone, in the middle, as in the proposal. Elsewhere the system's own margins.
    private func loneMargin(_ width: CGFloat) -> CGFloat? {
        layout.isWide ? max(16, (width - 500) / 2) : nil
    }

    /// The plan column of the wide layout (#179): "Plan", a message, and the dot-matrix plan with its rows as tall as
    /// the room allows, up to the phone's 44 pt, so all of them fit between the navigation bar and the Start bar; the
    /// hint on swapping sits under the plan. Only where even the least row pitch does not fit (the accessibility text
    /// sizes, or more players than the room holds) does the column scroll. ⚠ Arrangement chosen by the agent.
    private var planColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    planHeading
                    if let missing = model.missing { missingPlan(missing) }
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
        // The bar has the page behind it: with 15 players turned the hint under the plan sits behind the bar until
        // scrolled to, and must not show through the glass.
        .scrollEdgeEffectHidden(true, for: .bottom)
        .scrollDismissesKeyboard(.interactively)
        .background(WisselColors.page)
        .accessibilityIdentifier("setup.planColumn")
        // Under the plan column only, so the plan stays right above Start (#150).
        .safeAreaInset(edge: .bottom, spacing: 0) { startBar }
    }

    /// The space above and below the plan column's content.
    private static let planColumnPadding: CGFloat = 12

    /// The rows the plan column's grid shows: none while there is no plan.
    private var planRows: Int { model.plan == nil ? 0 : model.rows.count }

    /// Picks the plan's row pitch for the room the column has, less what it holds besides the rows. That other part
    /// does not change with the pitch, so the next measurement gives the same pitch and the layout settles at once.
    private func fitPlan() {
        guard isWide, !typeSize.isAccessibilitySize, planRoom > 0, planRows > 0 else {
            if planPitch != PlanGrid.fullPitch { planPitch = PlanGrid.fullPitch }
            return
        }
        let pitch = PlanGrid.pitch(fitting: planRoom - 2 * Self.planColumnPadding - planOther, rows: planRows)
        if pitch != planPitch { planPitch = pitch }
    }

    /// "Terug naar de match", while a match is running (P1-2 in docs/spikes/2026-ui-review.md).
    private func backToMatch(_ action: @escaping () -> Void) -> some View {
        // The other page buttons' look: white on the system blue, as before, is under 4.5:1 in both modes.
        pageButton("Terug naar de match", fillsWidth: true, action: action)
            .accessibilityIdentifier("setup.backToMatch")
    }

    /// Fewer than five players on the roster: what is missing, and the way to Spelers. At the accessibility sizes the button
    /// comes first, so it is in view without scrolling, as on an empty Spelers (#304).
    private var toSpelers: some View {
        VStack(alignment: .leading, spacing: 12) {
            if typeSize.isAccessibilitySize { toSpelersButton }
            Text("Voeg eerst minstens \(SetupModel.onCourt) spelers toe bij Spelers.")
                .foregroundStyle(WisselColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("setup.tooFew")
            if !typeSize.isAccessibilitySize { toSpelersButton }
        }
    }

    private var toSpelersButton: some View {
        pageButton("Naar Spelers", action: onShowSpelers).accessibilityIdentifier("setup.toSpelers")
    }

    /// A button in the page that leads on: outlined ink, as amber is for the one action at the bottom; not glass (#167).
    private func pageButton(_ title: LocalizedStringKey, fillsWidth: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .fontWeight(fillsWidth ? .semibold : .regular)
                .foregroundStyle(WisselColors.ink)
                .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: Self.buttonLabelHeight)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 22))
    }

    // MARK: - Schema and history

    /// Gelijke minuten or Blokken van 5 minuten, side by side; under each other where half the width cuts the second: at
    /// the accessibility text sizes, and in the inner screen's narrow column upright.
    @ViewBuilder
    private var schedulePicker: some View {
        let picker = Picker("Schema", selection: Binding(get: { model.schedule }, set: { model.setSchedule($0) })) {
            Text("Gelijke minuten").tag("equal")
            Text("Blokken van 5 minuten").tag("five")
        }
        .labelsHidden()
        .foregroundStyle(WisselColors.ink)
        if typeSize.isAccessibilitySize || layout == .portrait { picker.pickerStyle(.inline) } else { picker.pickerStyle(.segmented) }
    }

    private var historySection: some View {
        Section {
            Toggle("Houd rekening met vorige matchen",
                   isOn: Binding(get: { model.history.useHistory }, set: { model.setUseHistory($0) }))
                .foregroundStyle(WisselColors.ink)
                .accessibilityIdentifier("setup.useHistory")
                .listRowInsets(Self.textInsets)
        } header: {
            Text("Vorige matchen").foregroundStyle(WisselColors.ink).listRowInsets(.horizontal, 4)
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
            .listRowInsets(.horizontal, 4)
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
                .listRowInsets(Self.textInsets)
        }
        .listRowBackground(WisselColors.page)
    }

    // MARK: - Plan

    /// "Plan" and its blocks: "12 × 3:20".
    private var planHeading: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Plan")
                .font(.headline)
                .foregroundStyle(WisselColors.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let plan = model.plan {
                Text(verbatim: "\(plan.blocks) × \(formatSeconds(plan.blockSeconds))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(WisselColors.muted)
                    .accessibilityLabel(Text("\(plan.blocks) blokken van \(formatSeconds(plan.blockSeconds))"))
                    .accessibilityIdentifier("setup.blocks")
            }
        }
    }

    /// Instead of the plan: what is still missing for one, and the way to Aanwezig.
    private func missingPlan(_ missing: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(missing)
                .foregroundStyle(WisselColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("setup.note")
            pageButton("Kies spelers", action: openAttendance).accessibilityIdentifier("setup.choosePlayers")
        }
    }

    /// The phone's plan: a section of the one list, right under the basisvijf.
    private var planSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                planHeading
                if let missing = model.missing {
                    missingPlan(missing)
                } else if model.plan != nil, model.message.isEmpty {
                    // A message takes the hint's place, as in the proposal, so the rows under it hardly move with a pick.
                    swapHint.fixedSize(horizontal: false, vertical: true)
                }
                setupMessage
            }
            .listRowInsets(Self.textInsets)
            if let plan = model.plan {
                PlanGrid(rows: model.rows, blocks: plan.blocks, blocksPerQuarter: plan.blocksPerQuarter,
                         starters: plan.start.count, selected: model.selected, onTap: model.tapRow)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 12, trailing: 0))
            }
        }
        .listRowSeparator(.hidden)
        .listRowBackground(WisselColors.page)
    }

    /// How to swap two rows of the plan; with exactly five players there is nothing to swap.
    private var swapHint: some View {
        Text(model.everyonePlays ? "Alle vijf spelers spelen de hele match."
            : "Tik twee spelers aan om hun rijen te ruilen: twee van de basisvijf, of twee die er niet in staan.")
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
        if opponentFocused {
            // Room for Klaar over the keyboard: on the Duo's outer screen it floats over the page, so the list brings
            // Tegenstander above it, not only above the keyboard (round 1 of #322). In the wide layout Klaar floats over
            // the plan column, beside the list with Tegenstander.
            if !isWide { Color.clear.frame(height: Self.keyboardDoneRoom).accessibilityHidden(true) }
        } else {
            HStack {
                // The shuffle symbol only at the usual text sizes: at the accessibility sizes it would cut the label.
                Button(action: model.anotherPlan) {
                    Label("Ander plan", systemImage: "shuffle")
                        .labelStyle(AnotherPlanLabelStyle(showsIcon: !typeSize.isAccessibilitySize))
                }
                .buttonStyle(.glass)
                // With exactly five players every plan is the same one.
                .disabled(model.plan == nil || model.everyonePlays)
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
            .setupBar()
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

extension View {
    /// The Wisselbord page behind a setup list: white in light mode, black in dark mode, instead of the grouped grey.
    /// Its rows may be as low as 44 pt, so the table's rows are the height of their targets, as in the spike's proof.
    func wisselPage() -> some View {
        scrollContentBackground(.hidden)
            .background(WisselColors.page)
            .environment(\.defaultMinListRowHeight, AttendanceTable.target)
    }

    /// A bar pinned under a setup list: the page behind it, down to the screen's edge, with a hairline above, as under
    /// Spelers' action (#304), so a row half behind the bar does not show through the glass.
    func setupBar() -> some View {
        background(WisselColors.page, ignoresSafeAreaEdges: .bottom)
            .overlay(alignment: .top) {
                Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(height: 0.5).accessibilityHidden(true)
            }
    }
}

#Preview {
    NavigationStack {
        SetupScreen(rosterStore: RosterStore(directory: FileManager.default.temporaryDirectory),
                    setupStore: SetupStore(directory: FileManager.default.temporaryDirectory))
    }
}
