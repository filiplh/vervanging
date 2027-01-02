import SwiftUI
import VervangingCore

/// The match details over the live screen (#306, the owner's approved proposal): Plan, Minuten and one player of this
/// match. They only show the match, apart from the actions on a player; the live screen under them stays in its block, with
/// the coach's In the zone as it was. From Plan and Minuten a row leads on to its player, and back leads to the row.
///
/// Sluiten is pinned to the bottom, as Klaar in Aanwezig (#305): on the Duo's outer screen the sheet's own bar scrolls away
/// with the content, and a button in it with it. It is not amber: amber is for Wissel.
struct LiveDetailSheet: View {
    let model: LiveModel
    let root: LiveDetail

    /// What was opened from the detail the sheet opened with.
    @State private var path: [LiveDetail] = []

    var body: some View {
        NavigationStack(path: $path) {
            page(root).navigationDestination(for: LiveDetail.self) { page($0) }
        }
        .presentationBackground(WisselColors.page)
    }

    private func page(_ detail: LiveDetail) -> some View {
        ScrollView {
            content(detail)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(WisselColors.page)
        .navigationTitle(title(detail))
        .navigationBarTitleDisplayMode(.inline)
        .scrollEdgeEffectHidden(true, for: .bottom)
        .safeAreaInset(edge: .bottom, spacing: 0) { close }
    }

    @ViewBuilder
    private func content(_ detail: LiveDetail) -> some View {
        switch detail {
        case .plan: LivePlanDetail(model: model) { path.append(.player($0.id)) }
        case .minutes: LiveMinutesDetail(model: model) { path.append(.player($0.id)) }
        case let .player(id): LivePlayerDetail(model: model, id: id)
        }
    }

    /// A player's detail is named for what it is about; the whole name stands in it, where it can wrap.
    private func title(_ detail: LiveDetail) -> Text {
        switch detail {
        case .plan: Text("Plan")
        case .minutes: Text("Minuten tot nu")
        case .player: Text("In deze match")
        }
    }

    private var close: some View {
        Button { model.closeDetail() } label: {
            Text("Sluiten").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .foregroundStyle(WisselColors.ink)
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("live.detail.close")
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .setupBar()
    }
}

/// Plan during a match: who plays each block, with this block outlined, and when In the zone is chosen, first what the
/// choice gives: the five after the wissel and the minutes it changes. Nothing here is played before the coach taps Wissel.
private struct LivePlanDetail: View {
    let model: LiveModel
    let onPlayer: (Player) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.preview != nil { preview }
            VStack(alignment: .leading, spacing: 8) {
                // At the accessibility sizes the note would fill the sheet before the first player, so it comes after them.
                if !typeSize.isAccessibilitySize { note }
                PlanGrid(rows: model.planRows, blocks: model.state.blocks, blocksPerQuarter: model.state.blocksPerQuarter,
                         starters: 0, selected: nil, onTap: { id in model.player(id).map(onPlayer) },
                         currentBlock: model.state.block, nameWidth: width >= 500 ? 180 : 92, identifier: "live.plan")
                if typeSize.isAccessibilitySize { note }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var note: some View {
        Text("Blok \(model.state.block) is omlijnd. Een gele streep is een blok op het veld.")
            .font(.subheadline)
            .foregroundStyle(WisselColors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("live.plan.note")
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Je keuze voor In the zone")
                .font(.headline)
                .foregroundStyle(WisselColors.ink)
                .accessibilityAddTraits(.isHeader)
            if let note = model.zoneNote {
                Text(verbatim: note).font(.callout).foregroundStyle(WisselColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LineupPreview(places: model.lineup, on: model.comingChange.on, onPlayer: onPlayer)
            VStack(alignment: .leading, spacing: 0) {
                Text("Speeltijd in de match")
                    .wisselLabel(.subheadline)
                    .foregroundStyle(WisselColors.ink)
                    .padding(.vertical, 6)
                    .accessibilityAddTraits(.isHeader)
                ForEach(model.forecast) { ForecastRow(line: $0) }
            }
            Text("De match blijft in blok \(model.state.block) tot je op Wissel tikt.")
                .font(.subheadline)
                .foregroundStyle(WisselColors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A player's planned minutes before and after the coach's choice: "4 Lotte  16:40 → 20:00", or the one total when it does
/// not change.
private struct ForecastRow: View {
    let line: MinutesForecast
    @ScaledMetric(relativeTo: .title3) private var numberWidth: CGFloat = 24
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        stack {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: line.player.number).font(WisselType.number(.title3))
                    .frame(minWidth: numberWidth, alignment: .leading)
                    .fixedSize()
                Text(verbatim: line.player.name).font(WisselType.name()).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if line.changes {
                    Text(verbatim: formatSeconds(line.before)).foregroundStyle(WisselColors.muted)
                    Image(systemName: "arrow.right").imageScale(.small).foregroundStyle(WisselColors.muted)
                }
                Text(verbatim: formatSeconds(line.after)).fontWeight(line.changes ? .black : .medium)
            }
            .font(OnCourtCell.minutesFont(.body, onCourt: false))
            .fixedSize()
        }
        .foregroundStyle(WisselColors.ink)
        .frame(minHeight: 36)
        .overlay(alignment: .bottom) {
            Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(height: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: LiveModel.spoken(line)))
        .accessibilityIdentifier("live.forecast.\(line.player.number)")
    }
}

/// Minuten during a match: every player of this match with the minutes so far and their blocks.
private struct LiveMinutesDetail: View {
    let model: LiveModel
    let onPlayer: (Player) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // As in the plan: the players first at the accessibility sizes.
            if !typeSize.isAccessibilitySize { about }
            MinutesTable(heading: "", rows: model.minutes, model: model, style: .sheet, onPlayer: onPlayer)
            if typeSize.isAccessibilitySize { about }
        }
    }

    @ViewBuilder private var about: some View {
        Text("Alleen de spelers van deze match. Je hele ploeg staat bij Spelers.")
            .font(.subheadline)
            .foregroundStyle(WisselColors.muted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("live.sheet.note")
        BlockLegend()
    }
}

/// One player in this match: where they are, what the coming wissel does to them, their minutes and blocks, and In the
/// zone, Uit or Terug where the match allows it. An action closes the sheet: the live screen then says what it did, or why
/// it cannot be done.
private struct LivePlayerDetail: View {
    let model: LiveModel
    let id: Int

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let detail = model.playerDetail(id) {
            VStack(alignment: .leading, spacing: 16) {
                header(detail)
                figures(detail)
                blocks(detail)
                actions(detail)
            }
        }
    }

    private func header(_ detail: PlayerDetail) -> some View {
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 14))
        return stack {
            JerseyMark(number: detail.player.number, size: typeSize.isAccessibilitySize ? 84 : 60)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: detail.player.name)
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Group {
                    switch detail.place {
                    case .court: Text("Op het veld")
                    case .bench: Text("Op de bank")
                    case .out: Text("Uit")
                    }
                }
                .font(.subheadline.weight(.semibold))
                if let coming = detail.coming {
                    Text(verbatim: coming).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(WisselColors.boardText)
        .padding(14)
        .boardSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: [LiveModel.label(detail.player), place(detail.place), detail.coming]
            .compactMap { $0 }.joined(separator: ", ")))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("live.player")
    }

    private func place(_ place: PlayerDetail.Place) -> String {
        switch place {
        case .court: String(localized: "Op het veld")
        case .bench: String(localized: "Op de bank")
        case .out: String(localized: "Uit")
        }
    }

    private func figures(_ detail: PlayerDetail) -> some View {
        VStack(spacing: 0) {
            figure(Text("Minuten tot nu"), detail.played, "live.player.played")
            figure(Text("Gepland voor de hele match"), detail.planned, "live.player.planned")
            if detail.extra > 0 { figure(Text("Waarvan extra minuten"), detail.extra, "live.player.extra") }
        }
    }

    private func figure(_ name: Text, _ seconds: Int, _ identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            name.font(.body).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: formatSeconds(seconds)).font(WisselType.number(.title2)).fixedSize()
        }
        .foregroundStyle(WisselColors.ink)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(WisselColors.muted.opacity(0.35)).frame(height: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(Text(verbatim: formatSeconds(seconds)))
        .accessibilityIdentifier(identifier)
    }

    private func blocks(_ detail: PlayerDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            BlockStrip(marks: detail.marks, perQuarter: model.state.blocksPerQuarter, current: model.state.block, height: 10)
            BlockLegend()
            Text(verbatim: blocksText(detail.blocks))
                .font(.subheadline)
                .foregroundStyle(WisselColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("live.player.blocks")
        }
    }

    private func blocksText(_ blocks: [Int]) -> String {
        blocks.isEmpty ? String(localized: "Speelt in geen enkel blok.")
            : String(localized: "Speelt in blok \(blocks.map(String.init).joined(separator: ", ")).")
    }

    @ViewBuilder
    private func actions(_ detail: PlayerDetail) -> some View {
        let player = detail.player
        VStack(alignment: .leading, spacing: 10) {
            if model.canStayOn(player) {
                if model.zone?.keep == player.id {
                    action(Text("In the zone wissen"), Text("Bij de volgende wissel geldt weer het plan."),
                           "live.player.zone") { model.chooseZone(nil); model.closeDetail() }
                } else {
                    action(Text("In the zone"), Text("Blijft op het veld. Daarna kies je wie op de bank blijft."),
                           "live.player.zone") { model.chooseZone(player); model.closeDetail() }
                }
            }
            switch (detail.place, model.canTerug) {
            case (.court, _):
                action(Text("Uit"), Text("Speelt niet meer mee. Er komt meteen een andere speler in."),
                       "live.player.uit") { model.uit(player) }
            case (.bench, _):
                action(Text("Uit"), Text("Speelt niet meer mee in deze match."), "live.player.uit") { model.uit(player) }
            case (.out, true):
                action(Text("Terug"), Text("Speelt weer mee vanaf het volgende blok."), "live.player.terug") {
                    model.terug(player)
                }
            case (.out, false):
                Text("Kan niet meer terug: dit is het laatste blok.")
                    .font(.subheadline)
                    .foregroundStyle(WisselColors.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("live.player.noTerug")
            }
        }
    }

    /// One action: its name and what it does, in an outlined key across the page, at least 44 pt tall.
    private func action(_ name: Text, _ meaning: Text, _ identifier: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(alignment: .leading, spacing: 2) {
                name.font(.body.weight(.semibold)).foregroundStyle(WisselColors.ink)
                meaning.font(.subheadline).foregroundStyle(WisselColors.muted)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KeyButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityHint(meaning)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(identifier)
    }
}

/// An outlined key: pressed, its outline turns to ink, so its text keeps its contrast.
private struct KeyButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(configuration.isPressed ? WisselColors.ink : WisselColors.muted.opacity(0.6),
                              lineWidth: configuration.isPressed ? 1.5 : 1)
        }
    }
}

/// A player's blocks as a strip on the page (#306), one segment per block with the quarters apart, as on the time board:
/// played is filled, planned is only an outline, on the bench is a thin line, and this block has a ring round it. Told by
/// shape, not by colour alone. Decoration to VoiceOver, which reads the minutes, and the block numbers in the player's
/// detail. ⚠ The marks and their sizes are the agent's choice.
struct BlockStrip: View {
    let marks: [BlockMark]
    let perQuarter: Int
    /// The block being played, 1-based.
    let current: Int
    var height: CGFloat = 6

    @Environment(\.displayScale) private var displayScale
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let height = typeSize.isAccessibilitySize ? height * 1.6 : height
        SegmentLayout(blocks: marks.count, perQuarter: perQuarter, scale: displayScale) {
            ForEach(Array(marks.enumerated()), id: \.offset) { index, mark in
                BlockSegment(mark: mark, ring: index + 1 == current, height: height)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height + 2 * BlockSegment.ringRoom)
        .accessibilityHidden(true)
    }
}

/// One block of a ``BlockStrip``, and a sample of it in the legend. Amber as text on the page: a block played is time.
private struct BlockSegment: View {
    let mark: BlockMark
    let ring: Bool
    let height: CGFloat

    /// The room the ring takes above and below the segment.
    static let ringRoom: CGFloat = 2

    var body: some View {
        Group {
            switch mark {
            case .played, .now: LEDSegment().fill(WisselColors.signalText)
            case .planned:
                RoundedRectangle(cornerRadius: LEDSegment.cornerRadius(CGSize(width: 8, height: height)))
                    .strokeBorder(WisselColors.signalText, lineWidth: 1.25)
            case .bench: Capsule().fill(WisselColors.muted.opacity(0.55)).frame(height: 2)
            }
        }
        .frame(height: height)
        .padding(.horizontal, ring ? 1 : 0)
        .padding(.vertical, Self.ringRoom)
        .overlay {
            if ring {
                RoundedRectangle(cornerRadius: 3).strokeBorder(WisselColors.ink, lineWidth: 1).padding(.horizontal, -1)
            }
        }
    }
}

/// What the marks of a ``BlockStrip`` mean: "Gespeeld", "Nu" and "Gepland", each after a sample of its mark.
struct BlockLegend: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { items }
            VStack(alignment: .leading, spacing: 4) { items }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder private var items: some View {
        item(.played, ring: false, Text("Gespeeld"))
        item(.now, ring: true, Text("Dit blok"))
        item(.planned, ring: false, Text("Gepland"))
    }

    private func item(_ mark: BlockMark, ring: Bool, _ name: Text) -> some View {
        HStack(spacing: 6) {
            BlockSegment(mark: mark, ring: ring, height: typeSize.isAccessibilitySize ? 13 : 8)
                .frame(width: typeSize.isAccessibilitySize ? 26 : 16)
            name.font(.footnote).foregroundStyle(WisselColors.ink).fixedSize()
        }
    }
}

#if DEBUG
/// Debug builds only: opens a match detail on launch, for a simulator session, which cannot tap (the ui pack's
/// `simulator.md` › Reaching the changed screen). `VERVANGING_LIVE_ZONE` set to `zone` or `extra` first chooses In the zone
/// for the first player due off, without or with Extra minuten; `VERVANGING_LIVE_DETAIL` is `plan`, `minutes` or
/// `player:<number>`. Both go through the same model calls as the taps.
@MainActor
enum LiveDetailLaunch {
    private static var done = false

    static func open(in model: LiveModel) {
        guard !done else { return }
        done = true
        let environment = ProcessInfo.processInfo.environment
        if let zone = environment["VERVANGING_LIVE_ZONE"], ["zone", "extra"].contains(zone) {
            model.chooseZone(model.zoneCandidates.first)
            model.setExtra(zone == "extra")
        }
        switch environment["VERVANGING_LIVE_DETAIL"] {
        case "plan": model.open(.plan)
        case "minutes": model.open(.minutes)
        case let text? where text.hasPrefix("player:"):
            if let player = model.players.first(where: { $0.number == text.dropFirst(7) }) { model.open(.player(player.id)) }
        default: break
        }
    }
}
#endif
