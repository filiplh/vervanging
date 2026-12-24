import SwiftUI
import UIKit

/// The app's two destinations, Spelers and Match, in that order (#100, #302).
enum AppTab: String, CaseIterable, Hashable, Identifiable {
    case spelers, match

    var id: String { rawValue }

    /// The tab's name on screen and for VoiceOver.
    var title: LocalizedStringKey {
        switch self {
        case .spelers: "Spelers"
        case .match: "Match"
        }
    }

    /// The mark (#302): a sleeveless jersey with a 7 for Spelers, a basketball for Match, custom symbols in
    /// `Symbols.xcassets`. Selected, the mark is filled and its 7 and hem, or its seams, are cut out; otherwise it is
    /// outlined. The names avoid ".fill": the system tab bar asks for a symbol's fill variant by that suffix, and the
    /// outlined mark must stay outlined there.
    func mark(selected: Bool) -> String {
        switch self {
        case .spelers: selected ? "tab.jersey.selected" : "tab.jersey"
        case .match: selected ? "tab.ball.selected" : "tab.ball"
        }
    }

    /// The UI tests find the in-app tabs by this, on every placement except the system tab bar.
    var testIdentifier: String { "tabs.\(rawValue)" }
}

/// Where the tabs sit (#302, the owner's approved proposal).
///
/// - ``tabBar``: at the bottom, where the phone's system tab bar sits (the iPhone 17 Pro, upright or turned), as the
///   app's own pair in the ``MatchTabs/Style/bar`` style. The system tab bar itself cannot show the approved selection
///   (see ``MatchTabs``).
/// - ``rail``: stacked in a rail on the right, labels below the marks. On a window with a column on its right edge,
///   which the Duo's outer screen has for the time (its system tab bar was a small, unlabelled rail in that column),
///   and on the Duo's inner screen turned.
/// - ``header``: side by side, centred at the top, labels beside the marks: the inner screen upright.
///
/// It looks at the window and its safe area, never at the device model, like ``WideLayout``. The inner screen is a
/// window at least 600 pt both ways, so a turned phone (402 pt high) never counts; it does not use the wide layout's
/// threshold, which UI tests lower to turn a phone into a stand-in for the inner screen, so those tests keep the
/// phone's bar.
/// ⚠ The safe areas of the Duo's screens come from the simulator (the outer screen) and from the owner's screenshot of
/// #140 (the inner screen turned); the inner screen upright is a guess. Nobody has seen these placements on a real Duo.
enum TabPlacement: Equatable {
    case tabBar, rail, header

    /// The least window for the inner screen's placements, in points. Debug builds take
    /// `VERVANGING_TABS_INNER_MIN` ("500x0") instead, so a UI test can turn a phone into the inner screen's shape, as an
    /// unfold changes the window the app is in.
    static let innerMinimum: CGSize = {
        #if DEBUG
        if let text = ProcessInfo.processInfo.environment["VERVANGING_TABS_INNER_MIN"] {
            let parts = text.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 { return CGSize(width: parts[0], height: parts[1]) }
        }
        #endif
        return CGSize(width: 600, height: 600)
    }()

    /// The placement for a window of `size` (bars, status bar and safe area included) with these safe area insets.
    static func of(window size: CGSize, insets: EdgeInsets) -> TabPlacement {
        if size.width >= innerMinimum.width, size.height >= innerMinimum.height {
            return size.height > size.width ? .header : .rail
        }
        // A column on the right only: the Duo's outer screen. A turned phone has the same room on both sides.
        return insets.trailing >= 44 && insets.trailing - insets.leading >= 32 ? .rail : .tabBar
    }
}

/// The app's own tab pair (#302): each tab a 44 pt-plus button with its mark and its name, on the system's Liquid
/// Glass. The selected tab sits on the near-black board with its mark in LED amber, its cut-outs showing the board,
/// and its name in white, in light and dark mode alike; the other tab is an outlined mark with its name in ink.
///
/// On the phone too (fix round 1 of #308): the system tab bar keeps its own light selection highlight on iOS 27.2 and
/// ignores both the appearance's selection indicator colour and its indicator image (tried in the simulator), so it
/// cannot show the near-black selected tab. The phone gets this pair in the ``Style/bar`` style instead, at the system
/// tab bar's place and size.
///
/// VoiceOver reads each tab as its name, a button, and "selected" for the selected one; the marks are decoration and
/// read nothing, so the 7 on the jersey is never read. The names keep a fixed size, as the system's tab bar does, and
/// the tabs offer the system's large content viewer for the accessibility text sizes (⚠ the long press that shows it
/// was not tried in the simulator).
struct MatchTabs: View {
    /// How the pair is laid out.
    enum Style {
        /// The rail on the right: stacked, labels below the marks.
        case rail
        /// The header at the top: side by side, labels beside the marks.
        case header
        /// The phone's bar at the bottom: side by side, labels below the marks, as the system tab bar.
        case bar
    }

    @Binding var selection: AppTab
    let style: Style

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    /// The selected tab's edge, so the board stands off the glass: as in the proposal, a little lighter in dark mode,
    /// and stronger with Increase Contrast.
    private var ring: Double { contrast == .increased ? 0.55 : scheme == .dark ? 0.3 : 0.2 }

    /// The rail's width, which the rail's column on the right must have room for.
    static let railWidth: CGFloat = 70
    /// The bar's height: its tabs' 54 pt and the glass around them, as the system tab bar's 62 pt.
    static let barHeight: CGFloat = 62

    private var stacked: Bool { style == .rail }
    private var marksAboveNames: Bool { style != .header }

    var body: some View {
        let stack = stacked ? AnyLayout(VStackLayout(spacing: 3)) : AnyLayout(HStackLayout(spacing: 2))
        stack {
            ForEach(AppTab.allCases) { tab in destination(tab) }
        }
        .padding(4)
        .frame(width: style == .rail ? Self.railWidth : nil, height: style == .bar ? Self.barHeight : nil)
        // The system's Liquid Glass, in the pair's shape, behind the tabs.
        .background {
            switch style {
            case .bar: Color.clear.glassEffect(.regular, in: .capsule)
            case .rail: Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 24))
            case .header: Color.clear.glassEffect(.regular, in: .rect(cornerRadius: 20))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func destination(_ tab: AppTab) -> some View {
        let selected = selection == tab
        let shape = style == .bar ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: style == .rail ? 20 : 16, style: .continuous))
        return Button {
            selection = tab
        } label: {
            label(tab, selected: selected)
                // The rail's tabs fill its width (62 × 70 pt); the header's are 120 × 46 pt; the bar's 96 × 54 pt, so
                // the bar is about the system tab bar's 200 × 62 pt.
                .frame(maxWidth: stacked ? .infinity : nil, minHeight: style == .rail ? 70 : style == .bar ? 54 : 46)
                .frame(minWidth: style == .header ? 120 : style == .bar ? 96 : nil)
                .background {
                    if selected {
                        shape.fill(WisselColors.board)
                            .overlay(shape.stroke(WisselColors.boardText.opacity(ring), lineWidth: 1).padding(0.5))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        // One element per tab: its name, and "selected". The mark is decoration.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(tab.title))
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier(tab.testIdentifier)
        .accessibilityShowsLargeContentViewer()
    }

    @ViewBuilder private func label(_ tab: AppTab, selected: Bool) -> some View {
        let stack = marksAboveNames ? AnyLayout(VStackLayout(spacing: style == .bar ? 3 : 6))
            : AnyLayout(HStackLayout(spacing: 9))
        stack {
            Image(tab.mark(selected: selected))
                // The 32-unit drawing is 88 units of a symbol's 100 at a point size: 30 pt in the rail, 27 pt in the
                // header, as in the proposal, and 26 pt in the bar, about the system tab bar's own symbols.
                .font(.system(size: style == .rail ? 34 : style == .header ? 30.7 : 29.5))
                .foregroundStyle(selected ? WisselColors.signal : WisselColors.ink)
                .accessibilityHidden(true)
            Text(tab.title)
                .font(.system(size: style == .header ? 15 : 12, weight: .semibold))
                .tracking(-0.2)
                .lineLimit(1)
                .foregroundStyle(selected ? WisselColors.boardText : WisselColors.ink)
                .fixedSize()
        }
    }
}

/// Hosts the phone's bar in a `UITabBar` with no items and no background of its own, so VoiceOver and the UI tests
/// read it as a tab bar, as they read the system's: neither SwiftUI's `isTabBar` trait on the pair's container nor the
/// tab bar trait on a plain `UIView` did (XCUITest showed both as a plain element on iOS 27.2). The UI tests keep rows
/// clear of `app.tabBars.firstMatch`.
struct TabBarContainer: UIViewRepresentable {
    let tabs: MatchTabs

    func makeUIView(context: Context) -> TabBarHostView { TabBarHostView(tabs) }

    func updateUIView(_ view: TabBarHostView, context: Context) { view.host.rootView = tabs }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: TabBarHostView, context: Context) -> CGSize? {
        uiView.host.sizeThatFits(in: CGSize(width: proposal.width ?? .greatestFiniteMagnitude,
                                            height: proposal.height ?? .greatestFiniteMagnitude))
    }
}

/// The UIKit view behind ``TabBarContainer``: an empty, transparent `UITabBar` holding the SwiftUI pair, which draws
/// the glass and the tabs and takes the taps.
final class TabBarHostView: UITabBar {
    let host: UIHostingController<MatchTabs>

    init(_ tabs: MatchTabs) {
        host = UIHostingController(rootView: tabs)
        super.init(frame: .zero)
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        standardAppearance = appearance
        scrollEdgeAppearance = appearance
        host.safeAreaRegions = []
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.view.topAnchor.constraint(equalTo: topAnchor),
            host.view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
        accessibilityTraits = .tabBar
    }

    override var accessibilityElements: [Any]? {
        get { [host.view as Any] }
        set {}
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize { host.sizeThatFits(in: size) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}

extension View {
    /// Keeps `placement` up to date with the window this view fills: the view's size plus its safe area. `column` is a
    /// column on the right inside the view that counts as safe area (the debug canvas's, 0 in the app).
    func measuresTabPlacement(_ placement: Binding<TabPlacement>, column: CGFloat = 0) -> some View {
        onGeometryChange(for: TabPlacement.self) { proxy in
            var insets = proxy.safeAreaInsets
            let window = CGSize(width: proxy.size.width + insets.leading + insets.trailing,
                                height: proxy.size.height + insets.top + insets.bottom)
            insets.trailing += column
            return TabPlacement.of(window: window, insets: insets)
        } action: {
            placement.wrappedValue = $0
        }
    }
}
