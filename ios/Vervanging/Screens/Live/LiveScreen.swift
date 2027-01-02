import SwiftUI
import VervangingCore

/// The live screen (plan decisions #8, #9, #11, #12, #17, #18, #24, #25, #27): at the top the time board (when the block
/// ends on the official clock, the quarter, the block, the LED strip) and the lineup board (who is on court now and after
/// the next wissel, #306) in the Wisselbord look (#49, #174), with In the zone and Extra minuten under it; then every
/// player's minutes at a glance, one big amber Wissel button with Ongedaan maken beside it, and the full minutes table
/// below as a stat sheet, with Uit and Terug in a menu on each row (#175). Plan and Minuten, a jersey and a minutes row
/// open a match detail over the screen (``LiveDetailSheet``, #306), which leaves the match as it is. After the last block
/// it shows the minutes per player in the same stat sheet. One layout, no separate focus state for the wissel moment (decision #51).
/// All text is in the `WisselColors` tokens, only on the fills `WisselColors.textPairs` allows (here the page), and
/// glass stays in the bar (decision #37).
/// Copy and behaviour follow the web app's live screen (`liveScreen` in `public/js/live.js`). On the Duo's inner screen
/// the boards sit beside the stat sheet, so a match needs no scrolling (#105, #143, #179). No timer of any kind (ADR-001).
struct LiveScreen: View {
    let model: LiveModel
    /// Back to setup for a new match, from the end of the match.
    var onNewMatch: () -> Void = {}
    /// Set on the copy the debug canvas shows (`DebugCanvas`, debug builds only).
    var inCanvas = false

    /// The wide layout, for the iPhone Duo's inner screen (#105): chosen from the window's size. The match lives in the
    /// model, so switching layouts mid-match keeps it as it was.
    @State private var layout = WideLayout.Kind.phone
    /// The width the two columns of the wide layout share, with their gap.
    @State private var wideWidth: CGFloat = 0
    /// The text size: from the first accessibility size on, the Wissel bar stacks its buttons (#199).
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Compact on a turned phone, whose window is only about 400 pt high.
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    /// The line under the last action shown whole, after a tap on its cut slot (#239).
    @State private var showsWholeMessage = false
    /// The height of the line's two-line slot, and the height the whole line would need at its smallest size in the
    /// width it has: more than the slot means the line is cut, and its cue shows (#244).
    @State private var messageSlotHeight: CGFloat = 0
    @State private var wholeMessageHeight: CGFloat = 0
    /// What the phone layout needs to know whether the full lineup board fits above the Wissel bar at scroll 0 (#260).
    @State private var boardFit = BoardFit()
    /// The page's scroll position, so the phone layout can go back to its top edge after an action (#263).
    @State private var scrollPosition = ScrollPosition()
    /// Set when the phone layout brought the line under the last action into view, until the coach scrolls, the layout
    /// leaves the phone layout or another reveal takes over (#263).
    @State private var revealsTop = false
    /// Counts the page's programmatic reveals; a queued scroll to the top goes ahead only while it belongs to the latest
    /// one (#263).
    @State private var revealCount = 0
    /// The page's top inset now, and the largest it has been: less than the largest while the title in the page is
    /// hidden on the Duo's outer screen (#270). On the iPhone 17 Pro the title sits in the navigation bar and the inset
    /// does not change.
    @State private var topInset: CGFloat = 0
    @State private var fullTopInset: CGFloat = 0
    /// Reduce Motion: the boards' numbers then swap without rolling (#174).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var motion: BoardMotion { .current(systemReduceMotion: reduceMotion) }

    /// A turned phone at the accessibility text sizes (fix round 1 of #309). Between the navigation bar and the tabs a
    /// turned iPhone 17 Pro has about 241 pt; with the buttons stacked (#199) the Wissel bar took about 210 pt of it at
    /// Accessibility XXXL, which left 31 pt for rows of 77 pt (a player on court) and 164 pt (a player of the coming
    /// change), so no row could be read whole (measured in the simulator). Here the Wissel bar keeps its two buttons
    /// side by side, which the turned phone's width allows, and the minutes table keeps each row on one line, as at the
    /// usual sizes.
    /// Upright, and at the other text sizes, nothing changes.
    private var turnedAtLargeText: Bool { typeSize.isAccessibilitySize && verticalSizeClass == .compact }

    var body: some View {
        #if DEBUG
        // In the whole app's canvas (`RootCanvas`, #302) the screen lays out there, under the tabs (#303).
        if !inCanvas, DebugCanvas.spec != nil, !RootCanvas.isOn { canvasHost } else { screen }
        #else
        screen
        #endif
    }

    #if DEBUG
    /// Debug builds with `VERVANGING_CANVAS` set, without `VERVANGING_CANVAS_ROOT`: the screen is shown in the debug
    /// canvas, at the size it names, instead of here (#143).
    private var canvasHost: some View {
        Color.clear
            .toolbar(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            // Shown again when the simulator turns, so the canvas fits the screen; the match lives in the model. Keyed
            // on the window's size (size plus safe area), which only a turn changes.
            .onGeometryChange(for: CGSize.self) { proxy in
                CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                       height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
            } action: { _ in
                DebugCanvas.hide()
                DebugCanvas.show(NavigationStack { LiveScreen(model: model, onNewMatch: onNewMatch, inCanvas: true) })
            }
            .onDisappear { DebugCanvas.hide() }
            .onChange(of: model.actions) { DebugCanvas.shot() }
            .onChange(of: model.zone) { DebugCanvas.shot() }
    }
    #endif

    private var screen: some View {
        // The GeometryReader takes the room the screen has and never the size of what it holds, so the layout and the
        // wide layout's column widths come from the screen, not from columns sized for an earlier screen.
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    // Tight spacing, so three Eruit rows still sit above the Wissel bar at scroll 0 on a 15-player match
                    // (#77).
                    VStack(alignment: .leading, spacing: 8) {
                        // The same layout after the end, with the boards where they were (#239).
                        switch layout {
                        case .phone: playing
                        case .portrait: playingWide
                        case .landscape: playingWideTurned
                        }
                    }
                    .coordinateSpace(.named(Self.pageSpace))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                // On the inner screen a match fits without scrolling: the page then stays still instead of bouncing (#143).
                .scrollBounceBehavior(layout.isWide ? .basedOnSize : .automatic)
                // The system's hard edge under the Wissel bar: the amber glass is light, and text scrolling under it
                // showed through the button's black label (Vision read "WISSEL" as "WISSELR" at Accessibility L, #175).
                .scrollEdgeEffectStyle(.hard, for: .bottom)
                // After every action the line under it is brought into view, also when the coach had scrolled down the
                // minutes table (or tapped Uit there): it is the only answer to the tap (PR #130 review). Choosing In the
                // zone, or switching Extra minuten, brings the zone choice into view, as the web does for its toggle
                // (#74). Both scroll only as far as needed, so a line already in view does not move the page.
                .scrollPosition($scrollPosition)
                // On the Duo's outer screen the title in the page hides as the page scrolls down and comes back as it
                // nears its top, and the page's top inset follows it (measured in the simulator: 82 pt at scroll 0, 24 pt
                // scrolled down, back up step by step on the way to the top). After a reveal the page follows each step
                // to its new top edge, so the line is not left under the title; the coach's own scroll ends that (#263).
                .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { old, new in
                    topInset = new
                    fullTopInset = max(fullTopInset, old, new)
                    if revealsTop { scrollToTop() }
                }
                .onScrollPhaseChange { _, phase in
                    if phase == .interacting { revealsTop = false }
                }
                .onChange(of: layout) { _, kind in if kind != .phone { revealsTop = false } }
                .onChange(of: model.actions) {
                    revealMessage(proxy)
                    announceAction()
                }
                .onChange(of: model.zone) { _, zone in if zone != nil { reveal(Self.zoneID, proxy) } }
            }
            // The width the wide layout's columns share: the page's, less its side padding.
            .onChange(of: geometry.size.width, initial: true) { _, width in wideWidth = max(0, width - 32) }
            // The room between the navigation bar and the Wissel bar (the reader keeps to the safe area, which the bar
            // is part of), less the stack's top padding: the bottom of what the coach sees at scroll 0, in the stack's
            // own coordinates (#260).
            .onChange(of: geometry.size.height, initial: true) { _, height in boardFit.visible = height - 4 }
        }
        .measuresWideLayout($layout)
        .background(WisselColors.page)
        .safeAreaBar(edge: .bottom) { actions }
        // A firm tap under the finger once per wissel that went through, never for an ignored second tap, a refusal or
        // an undo (#174). ⚠ Not felt on a real iPhone: the simulator plays no haptics.
        .sensoryFeedback(.impact(weight: .heavy, intensity: 1), trigger: model.wissels)
        #if DEBUG
        .background(alignment: .topLeading) { BoardMotionProbe(motion: motion) }
        .background(alignment: .topTrailing) { AnnouncementProbe() }
        .background(alignment: .bottomLeading) { AccessibilitySettingsProbe() }
        #endif
        .navigationTitle(model.isRunning ? model.blockTitle : String(localized: "Einde match"))
        .navigationSubtitle(subtitle)
        .navigationBarTitleDisplayMode(.inline)
        // The navigation bar is filled with the page colour (#234). With the system's own top edge (`.hard` gave the
        // same look) the near-black boards passed under the bar as a grey frosted band in light mode, with the amber time
        // showing through: the title stayed at 6.6:1, but the subtitle ("kwart 1 · Tegen …") fell from 3.4:1 to 2.0:1
        // (measured on iPhone 17 Pro simulator screenshots). On the page colour the title and subtitle keep the contrast
        // they have at scroll 0, whatever scrolls under. The back button stays the system's Liquid Glass, so glass stays
        // in the bars (decision #37); the fill is the page's own token. On the Duo's outer screen the system shows the
        // title in the page and the back button in a side column, so nothing passes under a bar there (simulator).
        // ⚠ Choosing an opaque bar over the system's frosted edge is the agent's choice, for the owner to confirm.
        .toolbarBackground(WisselColors.page, for: .navigationBar)
        .toolbarBackgroundVisibility(.visible, for: .navigationBar)
        // The system tab bar stays hidden: the app's own tabs stand in for it (#302), on the phone right under the Wissel
        // bar, which keeps clear of them (`TabContent`), and on the Duo in the rail or the header (#303). ⚠ On the phone
        // the Wissel bar so sits one bar higher than before, and a turned iPhone 17 Pro keeps about 175 pt between the
        // navigation bar and the Wissel bar (simulator): whether that suits a coach's thumb is for the owner to confirm.
        .toolbar(.hidden, for: .tabBar)
        // The match details (#306), over every layout alike, so a fold or a turn keeps the one that is open.
        .sheet(item: Binding(get: { model.detail }, set: { if $0 == nil { model.closeDetail() } })) { detail in
            LiveDetailSheet(model: model, root: detail)
        }
        .onAppear { ScreenAwake.shared.set(model.keepsScreenAwake) }
        #if DEBUG
        .task { LiveDetailLaunch.open(in: model) }
        #endif
        .onChange(of: model.keepsScreenAwake) { _, on in ScreenAwake.shared.set(on) }
        .onDisappear { ScreenAwake.shared.set(false) }
    }

    private static let messageID = "live.message"
    /// The page's stack, where the lineup board's place is measured (#260).
    private static let pageSpace = "live.page"
    private static let zoneID = "live.zone"

    /// Scrolls the least needed to show the view with this id, once the action's new layout is in place. It takes over
    /// from a reveal of the line at the top of the phone layout that is still following the title (#263). With Reduce
    /// Motion on, this scroll and the one to the top edge jump at once instead of gliding (#180), as the boards' numbers
    /// swap instead of rolling (#174).
    private func reveal(_ id: String, _ proxy: ScrollViewProxy) {
        revealsTop = false
        revealCount &+= 1
        Task { @MainActor in
            withAnimation(motion.animation) { proxy.scrollTo(id, anchor: nil) }
        }
    }

    /// Brings the line under the last action into view. On the phone it is the first thing in the page, so the page goes
    /// to its top edge, which a page already there does not move (#239). Scrolling to the line's id, or once to the top
    /// edge, left it under the title on the iPhone Duo's outer screen: the scroll was aimed with the title hidden, and the
    /// title came back over the line, so a refusal after Uit in the minutes table was never seen (#263, simulator). In
    /// the wide layouts the line sits lower in its column, and its id is used as before.
    private func revealMessage(_ proxy: ScrollViewProxy) {
        guard layout == .phone else { return reveal(Self.messageID, proxy) }
        revealsTop = true
        revealCount &+= 1
        scrollToTop()
    }

    /// VoiceOver reads the line under the action (#180): the confirmation, or why the tap was refused; after the last
    /// Wissel, which writes no line, "Einde match".
    private func announceAction() {
        Announcer.post(model.message.isEmpty ? model.boardText : model.message)
    }

    /// The phone layout's page to its top edge, once the action's new layout is in place: only while this reveal is still
    /// the latest, still follows the title and the layout is still the phone's, so an older request never scrolls a page
    /// that has moved on (#263).
    private func scrollToTop() {
        let ticket = revealCount
        Task { @MainActor in
            guard !Task.isCancelled, revealsTop, ticket == revealCount, layout == .phone else { return }
            withAnimation(topScrollAnimation) { scrollPosition.scrollTo(edge: .top) }
        }
    }

    /// How the page goes to its top edge. With Reduce Motion it jumps (#180), except while the title in the page is
    /// hidden on the Duo's outer screen: the system brings that title back only during a scroll that moves, and after a
    /// jump the page sat at its top with the block's title and the quarter still hidden (#270, simulator). There it takes
    /// a scroll so short that it reads as a jump.
    private var topScrollAnimation: Animation? {
        guard motion.animation == nil, topInset < fullTopInset - 1 else { return motion.animation }
        return .linear(duration: Self.titleReturnDuration)
    }

    /// 0.08 s: about five frames. 0.15, 0.08 and 0.04 s each brought the title back on the Duo simulator (#270); the
    /// middle one leaves room for a busy phone that draws fewer frames. ⚠ Not seen on a real Duo.
    private static let titleReturnDuration: Double = 0.08

    /// "kwart 1 · Tegen Ajax" while playing; "Tegen Ajax" after the end.
    private var subtitle: Text {
        let opponent = model.setup.opponent
        if model.isRunning {
            return opponent.isEmpty ? Text(model.quarterText) : Text("\(model.quarterText) · Tegen \(opponent)")
        }
        return opponent.isEmpty ? Text(verbatim: "") : Text("Tegen \(opponent)")
    }

    // MARK: - While playing, and after the end

    /// The screen keeps its shape through the match (#239): the boards keep one size in every block, in the last block
    /// and after the end, and while the match runs In the zone and the line under the last action keep their room, so
    /// the minutes under them stay where they are from block to block. After the end the minutes at a glance go, and the
    /// stat sheet lists the minutes per player.
    @ViewBuilder
    private var playing: some View {
        // The line under the last action sits at the top of the page, over the boards, in its fixed slot (#239): there
        // it is in view at scroll 0 on every phone, so bringing it into view after a tap never scrolls the page and
        // nothing under it moves. Under In the zone, as on the web, it sat under the Wissel bar on the Duo's short outer
        // screen, and the first confirmation scrolled the page. It stays in the page, not in the Wissel bar, where a
        // long confirmation would cover the lineups (#77). ⚠ Its place over the boards is the agent's choice.
        message
        timeBoard()
        // The lineup board sits right under the time board, so on the Duo's short outer screen the coming change still
        // sits above the Wissel bar (#77). The minutes at a glance follow under the change. ⚠ Order chosen by the agent.
        phoneBoard
        if model.isRunning {
            zoneSlot
            MinutesOverview(rows: model.minutes, open: model.open)
            replacementNotes
        }
        MinutesTable(heading: tableHeading, rows: model.minutes, model: model)
    }

    /// "Minuten tot nu" while the match runs, "Minuten per speler" after the end.
    private var tableHeading: String {
        model.isRunning ? String(localized: "Minuten tot nu") : String(localized: "Minuten per speler")
    }

    /// The time board: "Wissel op 6:40" (or "Einde kwart", "Laatste blok", "Einde match"), the block and the LED strip
    /// (#174, #239).
    private func timeBoard(_ size: BoardSize = .phone) -> some View {
        TimeBoard(slot: BoardSlot(model.state.subTime, ended: model.state.ended), subTimeText: model.boardText,
                  quarterText: model.quarterText, block: model.state.block, blocks: model.state.blocks,
                  blocksPerQuarter: model.state.blocksPerQuarter, motion: motion, size: size)
    }

    /// In the zone at the coming wissel; in the last block, where nobody changes, the room of the closed choice, empty,
    /// so what is under it does not move up (#239). ⚠ The empty room is the agent's choice.
    @ViewBuilder
    private var zoneSlot: some View {
        if let change = model.nextChange, !model.zoneCandidates.isEmpty {
            zoneChoice(change)
        } else {
            zoneChoice((off: [], on: []))
                .hidden()
                .disabled(true)
                .accessibilityHidden(true)
        }
    }

    // The wide layout for the Duo's inner screen in the Wisselbord look (decision #41, #49, #179): the boards on the left,
    // the stat sheet on the right, both from the top, so the whole match fits between the bars without scrolling. The
    // minutes at a glance are left out: the whole stat sheet is in view beside the boards, with the same minutes and the
    // same amber bars for who is on court. ⚠ Arrangement, column shares and leaving out the minutes at a glance are the
    // agent's choices, seen only in the debug canvas (plan assumption A6).

    /// The inner screen upright: on the left the time board as on the phone, the lineup board, who came on for a player
    /// uit, In the zone and the last action; on the right the stat sheet with each player's blocks and Uit and Terug,
    /// each a 44 pt target, one row per player.
    private var playingWide: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                timeBoard()
                lineupBoard(size: .wide)
                if model.isRunning {
                    replacementNotes
                    zoneSlot
                }
                message
            }
            .frame(width: wideColumn(0.5, gap: 24), alignment: .leading)
            MinutesTable(heading: tableHeading, rows: model.minutes, model: model, style: .beside)
                .frame(width: wideColumn(0.5, gap: 24), alignment: .leading)
        }
    }

    /// The inner screen turned, which is only about 520 pt tall between the bars: on the left both boards at their wide
    /// size (``BoardSize/wide``), who came on for a player uit and In the zone; on the right the stat sheet in two halves
    /// side by side, so 15 players take eight rows of 44 pt targets, and the last action under it, right above the Wissel
    /// bar.
    private var playingWideTurned: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                timeBoard(.wide)
                lineupBoard(size: .wide)
                if model.isRunning {
                    replacementNotes
                    zoneSlot
                }
            }
            .frame(width: wideColumn(0.42, gap: 20), alignment: .leading)
            VStack(alignment: .leading, spacing: 8) {
                MinutesTable(heading: tableHeading, rows: model.minutes, model: model, style: .halves)
                message
            }
            .frame(width: wideColumn(0.58, gap: 20), alignment: .leading)
        }
    }

    /// This share of the wide layout's width, less the gap between its two columns; nil until it is measured.
    private func wideColumn(_ share: CGFloat, gap: CGFloat) -> CGFloat? {
        wideWidth > 0 ? max(0, wideWidth - gap) * share : nil
    }

    /// Who came on for each player uit in this block.
    private var replacementNotes: some View {
        ForEach(model.replacements, id: \.starter.id) { pair in
            Text("\(LiveModel.label(pair.replacement)) kwam erin voor \(LiveModel.label(pair.starter)) (uit). Het blok telt voor \(LiveModel.label(pair.starter)).")
                .font(.callout)
                .foregroundStyle(WisselColors.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
                .accessibilityIdentifier("live.replaced.\(pair.starter.number)")
        }
    }

    /// In the zone at the coming wissel (decisions #8, #9, #25; the zone note in live.js): which player due off stays
    /// on, which player due on stays on the bench (the engine's proposal first), and Extra minuten, with what the choice does
    /// to everyone's planned minutes (#306). The web puts an In the zone and an Op de bank button beside each name; here
    /// they are two menus under the change, so the lineups stay above the Wissel bar (#77). ⚠ Control choice by the agent.
    private func zoneChoice(_ change: (off: [Player], on: [Player])) -> some View {
        // Beside the stat sheet the sentences are a size smaller and the rows closer, so the whole choice stays above the
        // Wissel bar on the inner screen turned (#143, #306).
        let sentence: Font.TextStyle = layout.isWide ? .footnote : .callout
        return VStack(alignment: .leading, spacing: layout.isWide ? 4 : 6) {
            zoneRow {
                let keep = model.zone.flatMap { zone in model.players.first { $0.id == zone.keep } }
                ZoneMenu(title: Text("In the zone"),
                         chosen: keep.map { Text(verbatim: LiveModel.label($0)) } ?? Text("Niemand")) {
                    Picker(selection: Binding(get: { model.zone?.keep }, set: { id in
                        model.chooseZone(model.players.first { $0.id == id })
                    })) {
                        Text("Niemand").tag(Int?.none)
                        ForEach(model.zoneCandidates) { player in
                            Text(verbatim: LiveModel.label(player)).tag(Int?.some(player.id))
                        }
                    } label: {
                        Text("In the zone")
                    }
                }
                .accessibilityIdentifier("live.zone.keep")
            } label: {
                Text("In the zone").font(.subheadline.weight(.semibold)).fixedSize()
            }
            if let zone = model.zone {
                zoneRow {
                    let bench = model.players.first { $0.id == zone.bench }
                    ZoneMenu(title: Text("Op de bank"),
                             chosen: Text(verbatim: bench.map(LiveModel.label) ?? "")) {
                        Picker(selection: Binding(get: { zone.bench }, set: { id in
                            if let player = change.on.first(where: { $0.id == id }) { model.chooseBench(player) }
                        })) {
                            ForEach(change.on) { player in
                                Text(verbatim: LiveModel.label(player)).tag(player.id)
                            }
                        } label: {
                            Text("Op de bank")
                        }
                    }
                    .accessibilityIdentifier("live.zone.bench")
                } label: {
                    Text("Op de bank").font(.subheadline.weight(.semibold)).fixedSize()
                }
                Toggle(isOn: Binding(get: { zone.extra }, set: { model.setExtra($0) })) {
                    Text("Extra minuten (niet teruggeven)").font(.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("live.zone.extra")
                if let note = model.zoneNote {
                    Text(note)
                        .font(.system(sentence))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("live.zone.note")
                }
                if let forecast = model.forecastText {
                    Text(verbatim: forecast)
                        .font(.system(sentence, weight: .semibold).monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(Text(verbatim: model.forecastSpoken ?? forecast))
                        .accessibilityIdentifier("live.zone.minutes")
                }
            }
        }
        // Ink on the page, inside a hairline: no fill of its own under the text, since `WisselColors.textPairs` pairs
        // text with the page only (#175). The switch keeps the system's own colours: no text sits on its track.
        .foregroundStyle(WisselColors.ink)
        .padding(.horizontal, 12)
        .padding(.vertical, layout.isWide ? 6 : 8)
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(WisselColors.muted.opacity(0.45), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .id(Self.zoneID)
    }

    /// One of the zone's two choices: its label on the left and the menu on the right. At the accessibility text sizes,
    /// where the two do not fit one line, the menu goes under its label, so the choice is not cut to "Niem…" (#180, the
    /// inner screen's column at Accessibility L); where they fit, and at the usual sizes, as before.
    @ViewBuilder
    private func zoneRow<Choice: View, Title: View>(@ViewBuilder content: () -> Choice,
                                                    @ViewBuilder label: () -> Title) -> some View {
        let choice = content(), title = label()
        if typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    title
                    Spacer(minLength: 8)
                    choice.fixedSize()
                }
                VStack(alignment: .leading, spacing: 2) {
                    title
                    choice
                }
            }
        } else {
            LabeledContent { choice } label: { title }
        }
    }

    /// The lineup board on the phone (#260). Where the full board would reach under the Wissel bar at scroll 0, as on the
    /// iPhone Duo's short outer screen, and the compact one, with smaller jerseys, fits above it, the board is the
    /// compact one, so the coach sees both lineups without scrolling. Elsewhere, as on the iPhone 17 Pro, it is the full
    /// one. Both heights come from copies of the board, never shown: the board keeps one height through the match (#239),
    /// so they do not change from block to block, and neither does the choice. ⚠ The smaller jerseys on the Duo's outer
    /// screen are the agent's choice, for the owner to confirm.
    private var phoneBoard: some View {
        lineupBoard(size: boardFit.compact ? .compact : .phone)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.pageSpace)).minY } action: {
                boardFit.top = $0
            }
            .background(alignment: .top) {
                ZStack(alignment: .top) {
                    measuredBoard(.phone) { boardFit.full = $0 }
                    measuredBoard(.compact) { boardFit.small = $0 }
                }
                .hidden()
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
    }

    /// A copy of the phone's lineup board at its own height, which it reports.
    private func measuredBoard(_ size: BoardSize, height: @escaping (CGFloat) -> Void) -> some View {
        lineupBoard(size: size)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height($0) }
    }

    /// Where the phone's lineup board starts in the page and how tall it is either way, and the bottom of what the coach
    /// sees at scroll 0, all in the page's stack (#260).
    struct BoardFit: Equatable {
        var top: CGFloat = 0
        var full: CGFloat = 0
        var small: CGFloat = 0
        var visible: CGFloat = 0

        /// The compact board only where the full one's lineups would reach under the Wissel bar and the compact one's fit
        /// above it; until everything is measured, the full board. The lineups end the board's inner margin above its
        /// bottom edge, which may pass under the bar.
        var compact: Bool {
            guard full > 0, small > 0, visible > 0 else { return false }
            let margin = BoardSize.phone.padding
            return top + full - margin > visible && top + small - margin <= visible
        }
    }

    /// The lineup board: Op het veld and Na de wissel, with who goes off and who comes on (#306).
    private func lineupBoard(size: BoardSize) -> some View {
        let change = model.comingChange
        return LineupBoard(places: model.lineup, off: change.off, on: change.on,
                           stage: !model.isRunning ? .ended : model.isLastBlock ? .lastBlock : .playing,
                           motion: motion, size: size,
                           onPlayer: { model.open(.player($0.id)) }, onPlan: { model.open(.plan) })
    }

    // MARK: - The Wissel bar

    /// The confirmation of the last action, or why it failed. Ink on the page in both cases (`WisselColors.textPairs` has
    /// no red for the page, #175): a refusal or a failed save carries a warning symbol, so it reads as one without a
    /// colour of its own, as on setup (#176).
    ///
    /// It sits in a slot of exactly two lines, also before the first action and when empty, so nothing around it moves
    /// when a confirmation comes, goes or is longer (#239), and the scroll after an action always has a place to go to.
    /// A line longer than the slot is shrunk a little and then cut with …; VoiceOver reads it whole, and a tap on it
    /// shows it whole. ⚠ Two lines, not the issue's one: "Wissel gedaan: blok 3. Erin: #5 Zoë, #12 Anna." fills one line
    /// of the iPhone 17 Pro, and a third name or a longer name wraps to two. The cut and the tap are the agent's choice.
    ///
    /// A cut line ends in a small chevron, in the line's own ink, so the coach sees that a tap shows the rest (#244); it
    /// sits inside the slot, at the end of the second line, and shows only when the line is really cut. VoiceOver then
    /// meets the line as a button, still reading it whole. ⚠ Not tried with VoiceOver itself (the UI tests read the
    /// accessibility tree): that a double tap opens the whole line there. ⚠ The glyph (`chevron.down.circle`) is the
    /// agent's choice, for the owner to confirm.
    private var message: some View {
        Text(verbatim: "–\n–")
            .font(.callout)
            .hidden()
            .accessibilityHidden(true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { messageSlotHeight = $0 }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .topLeading) { messageLine }
            .id(Self.messageID)
    }

    /// The smallest size the line shrinks to before it is cut.
    private static let messageMinimumScale: CGFloat = 0.8

    /// Whether the line is cut: the whole line, laid out at its smallest size in the width the slot gives it (without the
    /// cue), needs more than the slot's two lines. Measured, never guessed from the number of characters.
    private var messageIsCut: Bool {
        !model.message.isEmpty && messageSlotHeight > 0 && wholeMessageHeight > messageSlotHeight + 0.5
    }

    @ViewBuilder
    private var messageLine: some View {
        if !model.message.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if !model.confirmed {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .accessibilityHidden(true)
                }
                HStack(alignment: .lastTextBaseline, spacing: 4) {
                    Text(model.message)
                        .lineLimit(2)
                        .minimumScaleFactor(Self.messageMinimumScale)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityLabel(Text(model.message))
                        .accessibilityIdentifier("live.message")
                        // A double tap with VoiceOver lands on the line, whose tap shows it whole. No action of its own:
                        // with one, a line that fits was a button to the UI tests too.
                        .accessibilityAddTraits(messageIsCut ? [.updatesFrequently, .isButton] : .updatesFrequently)
                    if messageIsCut {
                        Image(systemName: "chevron.down.circle")
                            .imageScale(.small)
                            .accessibilityHidden(true)
                    }
                }
                // Measured in the width the line and its cue share, so whether the cue shows never changes the measure
                // (review of #259): a line that fits the whole width loses the cue, even straight after a cut line.
                .background(alignment: .topLeading) { wholeMessageProbe }
            }
            .font(.callout)
            .foregroundStyle(WisselColors.ink)
            .contentShape(Rectangle())
            .onTapGesture { showsWholeMessage = true }
            .popover(isPresented: $showsWholeMessage) { WholeMessage(text: model.message) }
        }
    }

    /// The whole line, unseen, laid out to measure whether the slot cuts it. The slot first shrinks the line to 80%, so
    /// it is cut only when it needs more than two lines at that size; the same text at full size in a width of the line's
    /// width ÷ 0.8 wraps the same way, and is compared with the slot's two lines at full size. It takes the width the line
    /// and the cue share, the same whether the cue shows or not: a line cut there is cut beside the cue too, and a line
    /// that fits there shows no cue, so it has the whole width.
    private var wholeMessageProbe: some View {
        GeometryReader { proxy in
            Text(model.message)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: proxy.size.width / Self.messageMinimumScale, alignment: .leading)
                .hidden()
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { wholeMessageHeight = $0 }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Ongedaan maken and Wissel (or Nieuwe match after the end), always the same height. At the accessibility text
    /// sizes (#199) the two buttons sit one above the other, each the page's width, and their labels wrap and grow with
    /// the text instead of being cut: Ongedaan maken on top, Wissel under the thumb. ⚠ Arrangement chosen by the agent.
    ///
    /// On a turned phone at those sizes (``turnedAtLargeText``) the two sit side by side instead: each label whole on one
    /// line where both fit; else Wissel (or Einde match, Nieuwe match) on one line and Ongedaan maken wrapped in the room
    /// beside it; else both wrapped in their halves. Never cut, and at the full text size. ⚠ Arrangement chosen by the
    /// agent.
    private var actions: some View {
        VStack(spacing: 8) {
            if turnedAtLargeText {
                ViewThatFits(in: .horizontal) {
                    // Both buttons as high as the higher label needs.
                    HStack(spacing: 12) {
                        undoButton(oneLine: true)
                        mainButton(oneLine: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    // Measured as fitting whenever the main label fits on one line: Ongedaan maken takes what is left.
                    HStack(spacing: 12) {
                        undoButton().frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                        mainButton(oneLine: true)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        undoButton()
                        mainButton()
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            } else if typeSize.isAccessibilitySize {
                undoButton()
                mainButton()
            } else {
                HStack(spacing: 12) {
                    undoButton().frame(width: 120)
                    mainButton()
                }
                .frame(height: 58)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.actions")
    }

    private func undoButton(oneLine: Bool = false) -> some View {
        Button(action: model.undo) {
            barLabel(Text("Ongedaan maken").font(.callout.weight(.medium)), lines: 2, scale: 0.8, oneLine: oneLine)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.roundedRectangle(radius: 20))
        .disabled(!model.canUndo)
        .accessibilityIdentifier("live.undo")
    }

    /// The one amber action (plan decision #49, the lead's note on #175): LED amber glass with black text, in the board's
    /// label type, like Start on setup (#176). Nieuwe match takes its place after the end, the end screen's one primary
    /// action, so it is amber too. ⚠ Nieuwe match in amber is the agent's choice; the spike drew only Wissel and Start.
    ///
    /// It is one button that changes its words, action and identifier at the end, not two, so the button VoiceOver's
    /// focus is on when the coach taps Einde match is still there afterwards, now reading "Nieuwe match" (#180), instead
    /// of being replaced and the focus going elsewhere (the web app's gap in #203). ⚠ Not tried with VoiceOver itself.
    private func mainButton(oneLine: Bool = false) -> some View {
        // As drawn. The double-tap guard covers both actions: a second tap that comes before the button reads "Nieuwe
        // match" is still a tap on Einde match, which `tapWissel` ignores; one that comes after the redraw (within a
        // frame of the end, #282) is a tap on Nieuwe match, which `newMatchTapCounts` ignores within the same 600 ms of
        // the Einde match tap. Either way the end screen stays.
        let running = model.isRunning
        return Button {
            if running { model.tapWissel() } else if model.newMatchTapCounts() { onNewMatch() }
        } label: {
            barLabel(Text(running ? model.wisselLabel : String(localized: "Nieuwe match"))
                .wisselLabel(running ? .title2 : .title3), fill: true, oneLine: oneLine)
        }
        .amberAction()
        .accessibilityIdentifier(running ? "live.wissel" : "live.newMatch")
    }

    /// A bar button's label. At the usual text sizes it fills the bar's fixed height (and its width when `fill` is set),
    /// in at most `lines` lines, shrunk down to `scale` before it is cut. At the accessibility text sizes it takes the
    /// page's width and as many lines as the text needs, at full size (#199); with `oneLine`, its one line at its own
    /// width, which the turned phone's bar picks only where it fits (``actions``).
    @ViewBuilder
    private func barLabel(_ text: some View, lines: Int? = nil, scale: CGFloat = 1, fill: Bool = false,
                          oneLine: Bool = false) -> some View {
        if typeSize.isAccessibilitySize, oneLine {
            text
                .lineLimit(1)
                .fixedSize()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if typeSize.isAccessibilitySize {
            text
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        } else if fill {
            text.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            text
                .multilineTextAlignment(.center)
                .lineLimit(lines)
                .minimumScaleFactor(scale)
                .frame(maxHeight: .infinity)
        }
    }
}

extension Button {
    /// The bar's prominent glass action in amber: ``WisselColors/signal`` behind ``WisselColors/onSignal`` text, the one
    /// pair `WisselColors.textPairs` allows on that fill. The button is never disabled, so no dimmed state shows.
    @MainActor fileprivate func amberAction() -> some View {
        buttonStyle(.glassProminent)
            .controlSize(.extraLarge)
            .tint(WisselColors.signal)
            .foregroundStyle(WisselColors.onSignal)
    }
}

/// One of the zone's two menus: the choice on one line, a long name cut at its end with … (#152), with the menu's
/// chevrons; tapping it lists every option in full, with a check mark at the choice. A menu picker draws its own label
/// and wraps a long name over two lines whatever line limit it gets, so this menu wraps the picker instead.
/// VoiceOver reads the title and the whole choice.
private struct ZoneMenu<Options: View>: View {
    let title: Text
    let chosen: Text
    @ViewBuilder let options: () -> Options

    var body: some View {
        Menu {
            options()
        } label: {
            // Ink, not the tint: the chevrons say it is a menu, and the text stays on a pair the tokens allow (#175).
            HStack(spacing: 4) {
                chosen.lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down").imageScale(.small).fontWeight(.semibold)
            }
            .foregroundStyle(WisselColors.ink)
        }
        .accessibilityLabel(title)
        .accessibilityValue(chosen)
    }
}

/// The stat sheet's look (#175, plan decision #49, `docs/spikes/2026-redesign.md` › The Wisselbord look): ink on the
/// page, jersey numbers in Compressed Black, and who is on court marked by an amber bar at the row's or cell's leading
/// edge and by weight (their minutes in Black, the others' in Medium; their name in Semibold), never by colour alone.
/// A player uit is muted and struck through, with the word "uit" in the table. No glass and no fill under the text
/// (decision #37); every text sits on the page, a pair `WisselColors.textPairs` allows.
enum OnCourtCell {
    /// The text of a cell or row: ink, the same on court as off it (the bar and the weight mark who is on court).
    static let textName = WisselColors.Name.ink
    /// The amber bar on who is on court: the amber text tint, which reaches 4.5:1 on the page in every variant (#167).
    static let barName = WisselColors.Name.signalText
    /// What both sit on.
    static let fillName = WisselColors.Name.page
    static let barWidth: CGFloat = 4

    /// The minutes: Compressed, Black on court and Medium off it, with digits of one width so the column lines up.
    static func minutesFont(_ style: Font.TextStyle, onCourt: Bool) -> Font {
        .system(style, weight: onCourt ? .black : .medium).width(.compressed).monospacedDigit()
    }

    /// The bar on who is on court, a hairline on the others, so the cells read as the columns of one sheet.
    static func edge(onCourt: Bool) -> some View {
        Rectangle()
            .fill(onCourt ? WisselColors.signalText : WisselColors.muted.opacity(0.35))
            .frame(width: onCourt ? barWidth : 1)
            .accessibilityHidden(true)
    }
}

/// Every player's minutes at a glance (decision #27), in the stat sheet's look (#175): small cells in jersey order, six
/// or eight to a row, the jersey number above the minutes, who is on court with the amber bar, so all of them fit on a
/// phone without scrolling. The full table is below. At the accessibility text sizes each cell is wide enough for its
/// whole minutes, so fewer fit to a row (#199). Over them the way to every player's blocks and minutes, Minuten; a cell
/// opens its player's match detail (#306).
private struct MinutesOverview: View {
    let rows: [MinutesRow]
    let open: (LiveDetail) -> Void
    /// How many cells to a row; by default six (as on the web) up to twelve players and eight for 13 to 15, so the grid
    /// never takes more than two rows and the change below it stays above the Wissel bar on the Duo's outer screen
    /// (#77). The wide layout has no minutes at a glance: its whole stat sheet is in view (#179).
    var perRow: Int?

    @Environment(\.dynamicTypeSize) private var typeSize
    /// At the accessibility text sizes the narrowest a cell may be: room for "40:00" in the cell's minutes font plus its
    /// bar and padding, growing with the callout text (#199). `LiveUITests` measures the minutes against the cells.
    @ScaledMetric(relativeTo: .callout) private var accessibleCellWidth: CGFloat = 52

    private var columns: [GridItem] {
        if typeSize.isAccessibilitySize {
            return [GridItem(.adaptive(minimum: accessibleCellWidth), spacing: 4)]
        }
        return Array(repeating: GridItem(.flexible(), spacing: 4), count: perRow ?? (rows.count > 12 ? 8 : 6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            allPlayers
            cells
        }
    }

    /// "Minuten", with "Alle spelers" at the end of the row: the sheet with every player. One 44 pt target across the page.
    private var allPlayers: some View {
        Button { open(.minutes) } label: {
            HStack(spacing: 8) {
                Text("Minuten").wisselLabel(.subheadline)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Text("Alle spelers").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.right").imageScale(.small).fontWeight(.semibold)
                }
            }
            .foregroundStyle(WisselColors.ink)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Minuten"))
        .accessibilityHint(Text("Toont de minuten en de blokken van alle spelers in deze match."))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("live.allMinutes")
    }

    /// A cell: the jersey number over the minutes, beside the bar of who is on court.
    private func face(_ row: MinutesRow) -> some View {
        HStack(spacing: 0) {
            OnCourtCell.edge(onCourt: row.onCourt)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: row.player.number).font(WisselType.number(.headline))
                // A player uit: muted and struck through, as on the web.
                Text(verbatim: formatSeconds(row.seconds))
                    .font(OnCourtCell.minutesFont(.subheadline, onCourt: row.onCourt))
                    .strikethrough(row.out)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.leading, 5)
            .padding(.trailing, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(row.out ? WisselColors.muted : WisselColors.ink)
        .frame(maxWidth: .infinity, minHeight: 38)
        // The whole cell is the element, as when it had a fill: without one, VoiceOver's frame (and the one the UI tests
        // measure) would shrink to the texts.
        .contentShape(.accessibility, Rectangle())
        // The cell's 38 pt and the gaps above and below it: 44 pt to the finger.
        .contentShape(.interaction, TallerTarget(outset: 3))
    }

    private var cells: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(rows) { row in
                Button { open(.player(row.player.id)) } label: { face(row) }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(verbatim: "#\(row.player.number)"))
                .accessibilityHint(Text("Toont de match van deze speler."))
                .accessibilityAddTraits(.isButton)
                .accessibilityValue(minutesValue(row))
                .accessibilityIdentifier("live.overview.\(row.player.number)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Minuten tot nu per speler"))
    }
}

/// The minutes table as a stat sheet (#175): the columns Nr, Naam and Minuten, every player by jersey number with their
/// minutes, who is on court with the amber bar and in heavier type, players uit muted and struck through with the word
/// "uit". While the match runs each row ends in a menu (the ⋯ symbol, a 44 × 44 pt target) with Uit, or Terug for a
/// player uit while a next block exists (the Actie column in live.js): not a button in the row, so a stray tap while
/// reading the sheet takes no one out. ⚠ The menu, and the extra tap it asks for, are the agent's choice from the
/// issue's "a menu per cell or a sheet"; not tried at a match.
///
/// The menu is a small popover of SwiftUI buttons rather than a system `Menu`: a system menu's items drop their
/// accessibility identifier and label (seen in the simulator on iOS 27.2), and the items must keep today's
/// (`live.uit.4`, "Uit: #4 Lotte").
///
/// While the match runs a tap on the rest of a row opens its player's match detail (#306). Beside the boards each row
/// also shows the player's blocks under the name (``BlockStrip``): what they played, this block and what the plan gives
/// them. On the phone those are in the Minuten sheet, which has the same rows without the menu.
struct MinutesTable: View {
    let heading: String
    let rows: [MinutesRow]
    let model: LiveModel
    var style = Style.below

    /// Below the court on the phone. Beside the boards on the wide layout upright: its heading level with the other
    /// column. In two halves side by side on the wide layout turned, under one heading and each with its own column
    /// labels, so 15 players take eight rows (#179).
    /// In the Minuten sheet: under the sheet's title, without a heading of its own, every row with its blocks.
    enum Style { case below, beside, halves, sheet }

    /// Opens a player's match detail; by default over the live screen.
    var onPlayer: ((Player) -> Void)?

    /// The Nr column's width, shared by the header and the rows so the columns line up; it grows with the text. ⚠ The
    /// width is the agent's choice, sized for two digits.
    @ScaledMetric(relativeTo: .title3) private var numberWidth: CGFloat = 30
    /// The menu's side: a full 44 pt target (the touch-target guideline, #167).
    private static let target: CGFloat = 44
    /// The player whose menu is open, if any.
    @State private var menuFor: Int?
    /// At the accessibility text sizes each row puts the name on its own line under the number and the minutes, and the
    /// column labels are left out (#180). Not below the court on a turned phone (fix round 1 of #309): there a stacked
    /// row was 151 pt at Accessibility XXXL, more than the room between the bars, while the turned phone's width holds
    /// the row on one line.
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var stacked: Bool {
        typeSize.isAccessibilitySize && !(style == .below && verticalSizeClass == .compact)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if style != .sheet {
                Text(heading)
                    .wisselLabel(.subheadline)
                    .foregroundStyle(WisselColors.ink)
                    .padding(.bottom, 6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("live.table.heading")
            }
            if style == .halves {
                let half = (rows.count + 1) / 2
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        if !stacked { columnLabels }
                        rowList(rows.prefix(half))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        if !stacked { columnLabels }
                        rowList(rows.dropFirst(half))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                if !stacked { columnLabels }
                rowList(rows[...])
            }
        }
        .padding(.top, style == .below ? 8 : 0)
    }

    /// Nr, Naam and Minuten over the rows, lined up with their columns.
    private var columnLabels: some View {
        HStack(spacing: 8) {
            Text("Nr").frame(width: numberWidth, alignment: .leading)
            Text("Naam")
            Spacer()
            Text("Minuten")
        }
        .wisselLabel()
        .foregroundStyle(WisselColors.muted)
        .padding(.leading, 12)
        .padding(.trailing, hasMenu ? Self.target + 8 : style == .sheet ? 24 : 8)
        .padding(.bottom, 4)
        .accessibilityHidden(true)
    }

    /// Whether the rows end in their menu with Uit or Terug; in the sheet those are in the player's match detail.
    private var hasMenu: Bool { model.isRunning && style != .sheet }
    private var showsBlocks: Bool { model.isRunning && style != .below }

    private func rowList(_ rows: ArraySlice<MinutesRow>) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    rowBody(row)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: LiveModel.label(row.player)))
                        .accessibilityValue(minutesValue(row))
                        // Ignoring the button's children drops what makes it a button to VoiceOver.
                        .accessibilityAddTraits(model.isRunning ? .isButton : [])
                        .accessibilityHint(model.isRunning ? Text("Toont de match van deze speler.") : Text(verbatim: ""))
                        .accessibilityIdentifier("\(style == .sheet ? "live.sheet.row" : "live.minutes").\(row.player.number)")
                    if hasMenu { actionMenu(row) }
                    if style == .sheet {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(WisselColors.muted)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, hasMenu ? 0 : 8)
                // ⚠ 46 pt: a 44 pt target with a point free above and below. Chosen by the agent (wide layout, #143).
                .frame(minHeight: 46)
                .overlay(alignment: .leading) {
                    if row.onCourt { OnCourtCell.edge(onCourt: true) }
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(height: 0.5).accessibilityHidden(true)
                }
            }
        }
    }

    /// A row's text: while the match runs a button that opens the player's match detail, as tall to the finger as the row.
    @ViewBuilder
    private func rowBody(_ row: MinutesRow) -> some View {
        let text = rowText(row).foregroundStyle(row.out ? WisselColors.muted : WisselColors.ink)
        if model.isRunning {
            Button { onPlayer.map { $0(row.player) } ?? model.open(.player(row.player.id)) } label: {
                text
                    .contentShape(.interaction, TallerTarget(outset: 8))
                    .contentShape(.accessibility, Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            text
        }
    }

    /// A row's number, name, the word "uit" for a player uit, and minutes, with the player's blocks under the name where
    /// the table shows them. Only the name gives way to a narrow column
    /// (#152): the number, the tag and the minutes stay whole. At the usual text sizes all on one line; at the
    /// accessibility sizes the name has a line of its own, the row's whole width, under the number and the minutes, so
    /// in the inner screen's narrow halves it is not cut down to a letter or two (#180). ⚠ The stacked row is the agent's
    /// choice, after the setup's and Spelers' rows at these sizes (#177, #200).
    @ViewBuilder
    private func rowText(_ row: MinutesRow) -> some View {
        let number = Text(verbatim: row.player.number)
            .font(WisselType.number(.title3))
            .frame(minWidth: numberWidth, alignment: .leading)
            .fixedSize()
        let name = Text(verbatim: row.player.name)
            .font(WisselType.name())
            .fontWeight(row.onCourt ? .semibold : .regular)
            .strikethrough(row.out)
            .lineLimit(1)
            .truncationMode(.tail)
        let minutes = Text(verbatim: formatSeconds(row.seconds))
            .font(OnCourtCell.minutesFont(.body, onCourt: row.onCourt))
            .strikethrough(row.out)
            .fixedSize()
        if stacked {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    number
                    if row.out { outTag }
                    Spacer(minLength: 12)
                    minutes
                }
                name.frame(maxWidth: .infinity, alignment: .leading)
                if showsBlocks { strip(row).padding(.top, 2) }
            }
            .padding(.vertical, 4)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                number
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        name
                        if row.out { outTag }
                        Spacer(minLength: 12)
                        minutes
                    }
                    if showsBlocks { strip(row) }
                }
            }
        }
    }

    private func strip(_ row: MinutesRow) -> some View {
        BlockStrip(marks: model.marks(row.player), perQuarter: model.state.blocksPerQuarter, current: model.state.block)
    }

    private var outTag: some View {
        Text("uit").wisselLabel(.subheadline).foregroundStyle(WisselColors.ink).fixedSize()
    }

    /// The row's menu with Uit or Terug (``LiveModel/action(for:)``); for a player uit in the last block, where Terug
    /// cannot apply, an empty column of the same width, so the minutes stay in line. VoiceOver reads the ⋯ button as
    /// today's button ("Uit: #4 Lotte"), and the item inside keeps today's label and identifier (`live.uit.4`,
    /// `live.terug.4`), so it works as the button did (#103).
    @ViewBuilder
    private func actionMenu(_ row: MinutesRow) -> some View {
        if let action = model.action(for: row) {
            let label = LiveModel.label(row.player)
            let spoken = action == .uit ? Text("Uit: \(label)") : Text("Terug: \(label)")
            let isOpen = Binding(get: { menuFor == row.player.id },
                                 set: { open in menuFor = open ? row.player.id : nil })
            Button { menuFor = row.player.id } label: {
                // Muted on the page, like the table's other secondary marks; a symbol, so no text sits on a fill.
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(WisselColors.muted)
                    .frame(width: Self.target, height: Self.target)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(spoken)
            .accessibilityIdentifier("live.menu.\(row.player.number)")
            .popover(isPresented: isOpen) {
                RowActionMenu(title: label, action: action, spoken: spoken, number: row.player.number) {
                    menuFor = nil
                    switch action {
                    case .uit: model.uit(row.player)
                    case .terug: model.terug(row.player)
                    }
                }
            }
        } else {
            Color.clear.frame(width: Self.target, height: 1).accessibilityHidden(true)
        }
    }
}

/// The popover a row's ⋯ opens (#175): the player's label as its title, in muted, and the one action, Uit or Terug, in
/// ink, a full-width target at least 44 pt tall. It sits on the opaque page, not on glass, so its text keeps a pair
/// `WisselColors.textPairs` allows; a press draws an ink outline round the action instead of dimming its text.
private struct RowActionMenu: View {
    let title: String
    let action: LiveModel.RowAction
    let spoken: Text
    let number: String
    let perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.subheadline)
                .foregroundStyle(WisselColors.muted)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Button(action: perform) {
                Group {
                    switch action {
                    case .uit: Text("Uit")
                    case .terug: Text("Terug")
                    }
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(WisselColors.ink)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(OutlineWhenPressed())
            .accessibilityLabel(spoken)
            .accessibilityIdentifier(action == .uit ? "live.uit.\(number)" : "live.terug.\(number)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(minWidth: 180, alignment: .leading)
        .presentationBackground(WisselColors.page)
        .presentationCompactAdaptation(.popover)
    }
}

/// The line under the last action, whole (#239): its slot holds two lines and cuts a longer one with …, so a tap on it
/// opens this. Ink on the opaque page, like the row menu's popover, so the text keeps a pair `WisselColors.textPairs`
/// allows.
private struct WholeMessage: View {
    let text: String

    var body: some View {
        // A set width and the height the text needs at it: the popover takes its size from this, and with only a
        // largest width it was laid out a line short, cutting the last line.
        Text(verbatim: text)
            .font(.callout)
            .foregroundStyle(WisselColors.ink)
            .frame(width: 300, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .presentationBackground(WisselColors.page)
            .presentationCompactAdaptation(.popover)
            .accessibilityIdentifier("live.message.whole")
    }
}

/// A press shows as an ink outline round the label; the label's own colour never changes, so it keeps its contrast
/// while pressed.
private struct OutlineWhenPressed: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(WisselColors.ink, lineWidth: configuration.isPressed ? 1.5 : 0)
            }
    }
}

/// What VoiceOver reads after a player, and what the UI tests check: "3:20", "3:20, op het veld" or "3:20, uit".
private func minutesValue(_ row: MinutesRow) -> Text {
    if row.onCourt { return Text("\(formatSeconds(row.seconds)), op het veld") }
    if row.out { return Text("\(formatSeconds(row.seconds)), uit") }
    return Text(verbatim: formatSeconds(row.seconds))
}

#Preview {
    let players = (1...12).map { Player(id: $0, name: "Speler \($0)", number: String($0)) }
    let plan = try! Planner.makePlan(players: players.map(\.id), start: [1, 2, 3, 4, 5], schedule: "equal", seed: 7)
    let started = StartedMatch(savedAt: .now, opponent: "Ajax", schedule: "equal", seed: 7, players: players,
                               startingFive: [1, 2, 3, 4, 5], plan: plan)
    NavigationStack {
        LiveScreen(model: .start(started, store: MatchStore(directory: FileManager.default.temporaryDirectory)))
    }
}
