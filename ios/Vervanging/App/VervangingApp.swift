import SwiftUI
import UIKit
import VervangingCore

@main
struct VervangingApp: App {
    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if RootCanvas.isOn { RootCanvas() } else { RootView() }
            #else
            RootView()
            #endif
        }
    }
}

/// Two tabs, as the web app's "Spelers" and "Match": the roster (#100) and the match setup (#101), with the live
/// screen (#102) opened from setup's Start. The app opens on Spelers, or on the live screen when a match is running,
/// so the coach gets back to it after a force-quit (`defaultView` in `public/js/app.js`).
///
/// The tabs are a jersey and a basketball (#302), in the app's own pair (``MatchTabs``) on the system's glass. Where
/// they sit depends on the window (``TabPlacement``): at the bottom where the phone's tab bar sits, and on the iPhone
/// Duo in a rail on the right or at the top. One `TabView` holds both screens, with its own tab bar hidden, so a fold
/// or a turn that moves the tabs keeps each screen as it was.
///
/// The tabs stay on setup, live play and the result alike (#303): the coach can look at Spelers mid-match and come
/// back through Match to the same play. Match has one navigation stack (setup, then live, which shows the result after
/// the end); a tab only shows its stack as it was, so switching tabs never goes back within Match, and the live
/// screen's back button never switches tabs. Only a sheet or an alert covers the tabs for a while.
///
/// Spelers also has one action of its own that leads to Match (#304, ``MatchShortcut``): to setup, to the running match
/// at its block, or to the result. Unlike the Match tab, which shows its stack as it was, it opens the live screen also
/// when the coach went back to setup in between.
struct RootView: View {
    private enum MatchRoute: Hashable { case live }

    private let matchStore = MatchStore.standard()

    @State private var screen: AppTab
    @State private var matchPath: [MatchRoute]
    @State private var live: LiveModel?
    /// Whether an ended match's result is still offered on Spelers (#304): from its start in this session until Nieuwe
    /// match. Going back to setup keeps it. ⚠ An ended match found on launch is not offered again, as in the approved
    /// proposal: its minutes are in the season totals, and the app opens for the next match.
    @State private var keepsResult: Bool
    @State private var placement = TabPlacement.tabBar
    /// The window's safe area on the right: the column the rail sits in.
    @State private var measuredTrailing: CGFloat = 0
    /// The debug canvas's column on the right (debug builds, #302), which the screens are kept out of with padding: 0
    /// in the app.
    private let canvasColumn: CGFloat

    init(canvasColumn: CGFloat = 0) {
        self.canvasColumn = canvasColumn
        let stored = MatchStore.standard().load()
        let model = stored.map { LiveModel(match: $0, store: MatchStore.standard()) }
        let running = model?.isRunning == true
        _live = State(initialValue: model)
        _keepsResult = State(initialValue: running)
        _screen = State(initialValue: running ? .match : .spelers)
        _matchPath = State(initialValue: running ? [.live] : [])
    }

    /// The rail's column: the window's column on the right when the rail fits in it with a margin, else as wide as
    /// the rail needs (the screens then get that much more safe area on the right).
    private var railColumn: CGFloat { max(trailingInset, MatchTabs.railWidth + 12) }

    private var trailingInset: CGFloat { measuredTrailing + canvasColumn }

    var body: some View {
        ZStack {
            Color.clear
                .measuresTabPlacement($placement, column: canvasColumn)
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.trailing } action: { measuredTrailing = $0 }
            // The header sits above the screens, not over them in their safe area: the navigation bars would not move
            // down for a safe area only SwiftUI knows of (seen in the debug canvas), and would cover the tabs.
            VStack(spacing: 0) {
                if placement == .header {
                    MatchTabs(selection: $screen, style: .header)
                        .padding(.vertical, 6)
                }
                tabs
                    .padding(.trailing, canvasColumn)
                    .safeAreaPadding(.trailing, placement == .rail ? railColumn - trailingInset : 0)
            }
            if placement == .rail {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        // Balance the bottom inset to centre the rail in the window. As the keyboard
                        // rises, the spacer shrinks so the rail stays above it and below the status icons.
                        Spacer(minLength: 0).frame(maxHeight: proxy.safeAreaInsets.bottom)
                        MatchTabs(selection: $screen, style: .rail)
                            .padding(.vertical, 8)
                    }
                    .frame(width: railColumn)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
                .ignoresSafeArea(.container, edges: .trailing)
            }
            // The phone's bar sits where the system tab bar sat: centred, its bottom on the safe area's.
            if placement == .tabBar {
                TabBarContainer(tabs: MatchTabs(selection: $screen, style: .bar))
                    .fixedSize()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    // Keep the bar behind the keyboard. The form still needs to scroll above it.
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
        #if DEBUG
        .overlay(alignment: .topLeading) { ScreenAwakeProbe() }
        #endif
    }

    private var tabs: some View {
        TabView(selection: $screen) {
            Tab(value: AppTab.spelers) {
                NavigationStack {
                    SpelersScreen(store: .standard(), match: shortcut, onOpenMatch: openMatch,
                                  tabBarRoom: placement == .tabBar ? MatchTabs.barHeight : 0)
                        .modifier(TabContent(placement: placement, leavesRoom: false))
                }
            } label: {
                tabLabel(.spelers)
            }
            Tab(value: AppTab.match) {
                NavigationStack(path: $matchPath) {
                    SetupScreen(rosterStore: .standard(), setupStore: .standard(),
                                onShowSpelers: { screen = .spelers },
                                onStart: startMatch,
                                runningMatch: live?.isRunning == true ? { matchPath = [.live] } : nil)
                        .modifier(TabContent(placement: placement))
                        .navigationDestination(for: MatchRoute.self) { _ in
                            if let live {
                                LiveScreen(model: live, onNewMatch: newMatch)
                                    .modifier(TabContent(placement: placement))
                            }
                        }
                }
            } label: {
                tabLabel(.match)
            }
        }
    }

    /// The hidden system tab bar's item, kept to name each tab.
    private func tabLabel(_ tab: AppTab) -> some View {
        Label { Text(tab.title) } icon: { Image(tab.mark(selected: screen == tab)) }
    }

    /// A started match replaces the one before (setup asked first when it was still running) and opens live.
    private func startMatch(_ started: StartedMatch) {
        live = LiveModel.start(started, store: matchStore)
        keepsResult = true
        matchPath = [.live]
    }

    /// Nieuwe match on the result: back to setup, and the result is no longer offered on Spelers.
    private func newMatch() {
        keepsResult = false
        matchPath = []
    }

    /// Where Spelers' own action leads (#304).
    private var shortcut: MatchShortcut {
        guard let live else { return .setup }
        return MatchShortcut(isRunning: live.isRunning, block: live.state.block, keepsResult: keepsResult)
    }

    /// Spelers' action: Match with the live screen or the result on top, or with setup when there is neither. Without
    /// the push animation, so the coach never sees setup on the way to the match.
    private func openMatch() {
        var direct = Transaction()
        direct.disablesAnimations = true
        withTransaction(direct) {
            matchPath = shortcut == .setup ? [] : [.live]
            screen = .match
        }
    }
}

/// Each screen under the app's own tabs (Spelers, setup and live): the system tab bar hidden (the app's own pair stands
/// in for it), and on the phone room at the bottom for the bar, as the system tab bar left, so the screens' own bars
/// (setup's Start, live's Ongedaan maken and Wissel, #303) sit above it and lists end above it. On each screen, not on
/// the navigation stack, as each screen's own bar is.
///
/// Spelers leaves that room itself, inside its sheets' modifiers (`leavesRoom` false, #304): room given from outside
/// them is lost for a moment when a sheet closes together with its keyboard, and a list scrolled to its end then jumps
/// up by that much (seen in the simulator, iOS 27.2).
private struct TabContent: ViewModifier {
    let placement: TabPlacement
    var leavesRoom = true

    func body(content: Content) -> some View {
        content
            .toolbarVisibility(.hidden, for: .tabBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if leavesRoom && placement == .tabBar { Color.clear.frame(height: MatchTabs.barHeight) }
            }
    }
}

#if DEBUG
/// Lets the UI tests read whether the screen is kept awake (decision #18): an invisible element whose value is what
/// the system's idle timer switch says now. Debug builds only.
private struct ScreenAwakeProbe: View {
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .allowsHitTesting(false)
            .accessibilityElement()
            .accessibilityIdentifier("debug.screenAwake")
            .accessibilityValue(Text(verbatim: ScreenAwake.shared.isOn ? "on" : "off"))
    }
}

/// Debug builds with `VERVANGING_CANVAS_ROOT=1` and `VERVANGING_CANVAS` (#302): the whole app, tabs included, in a
/// window of the canvas's size, scaled down to fit the simulator's screen, so UI tests and screenshots can check where
/// the tabs sit on the Duo's inner screen, which the simulator cannot unfold. As in ``DebugCanvas``, the app lays out at
/// the full size in points, inside the canvas's safe area, and the column it names on the right is the room the rail
/// sits in beside the screens (`RootView(canvasColumn:)`), as beside the time. The phone's own window shows only the
/// page colour.
/// ⚠ A stand-in: the canvas has no status bar or time of its own, and its safe area is the one `VERVANGING_CANVAS`
/// names (`DebugCanvas.swift` says where those numbers come from).
struct RootCanvas: View {
    /// Also read by the live screen, which then lays out in this canvas with the tabs instead of in a canvas of its own.
    static var isOn: Bool {
        ProcessInfo.processInfo.environment["VERVANGING_CANVAS_ROOT"] == "1" && DebugCanvas.spec != nil
    }

    @State private var window: UIWindow?

    var body: some View {
        WisselColors.page
            .ignoresSafeArea()
            // Shown again when the simulator turns, so the canvas fits the screen. Keyed on the window's size.
            .onGeometryChange(for: CGSize.self) { proxy in
                CGSize(width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                       height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom)
            } action: { _ in
                show()
            }
    }

    private func show() {
        guard let spec = DebugCanvas.spec,
              let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let canvas = window ?? UIWindow(windowScene: scene)
        if window == nil {
            // The column on the right is passed in, not given as safe area: a list's rows do not keep clear of a safe
            // area that only SwiftUI knows of, as they do of the real one.
            let insets = spec.insets
            let host = UIHostingController(rootView: RootView(canvasColumn: insets.trailing).safeAreaPadding(
                EdgeInsets(top: insets.top, leading: insets.leading, bottom: insets.bottom, trailing: 0)))
            host.safeAreaRegions = []
            host.traitOverrides.horizontalSizeClass = .regular
            host.traitOverrides.verticalSizeClass = .regular
            canvas.rootViewController = host
            canvas.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
            canvas.accessibilityIdentifier = "debug.canvas.root"
            window = canvas
        }
        let bounds = scene.effectiveGeometry.coordinateSpace.bounds
        let scale = min(bounds.width / spec.size.width, bounds.height / spec.size.height)
        canvas.transform = .identity
        canvas.bounds = CGRect(origin: .zero, size: spec.size)
        canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
        canvas.center = CGPoint(x: bounds.midX, y: bounds.midY)
        canvas.isHidden = false
    }
}
#endif

#Preview {
    RootView()
}
