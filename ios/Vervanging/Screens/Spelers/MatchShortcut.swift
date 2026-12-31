import SwiftUI
import VervangingCore

/// Where the one action on Spelers leads (#304): to the match setup, back to the running match at its block, or to the
/// result of the match that just ended. The Match tab does not depend on it: that tab shows its screens as they were.
enum MatchShortcut: Equatable {
    case setup
    case running(block: Int)
    case result

    /// From the match this session holds: a running match always comes first; an ended one counts while its result is
    /// kept (until Nieuwe match).
    init(isRunning: Bool, block: Int, keepsResult: Bool) {
        self = isRunning ? .running(block: block) : keepsResult ? .result : .setup
    }

    /// The words on the button.
    var title: String {
        switch self {
        case .setup: String(localized: "Naar Match")
        case let .running(block): String(localized: "Terug naar de match · Blok \(block)")
        case .result: String(localized: "Bekijk resultaat")
        }
    }

    /// Whether the button can be tapped with this many players on the roster: setup needs five; a match that runs or
    /// has ended keeps its own players, so the way back to it is always open.
    func isAvailable(players: Int) -> Bool { self != .setup || players >= Planner.onCourt }

    var isRunning: Bool {
        if case .running = self { true } else { false }
    }
}

/// Spelers' action in a bar pinned to the bottom, like Start on setup (#150): the one amber action on the screen (plan
/// decision #49), LED amber glass with black text in the board's label type. As on setup its text grows no further than
/// Accessibility L, so at the largest sizes it stays a bar instead of covering the rows; a long press shows it large.
struct MatchShortcutBar: View {
    let match: MatchShortcut
    let players: Int
    /// The inner screen turned: the button sits at the right, under the form, at most as wide as in the proposal.
    let trailing: Bool
    let action: () -> Void

    private var isAvailable: Bool { match.isAvailable(players: players) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                // At larger sizes give Blok N its own line without a leading separator.
                ViewThatFits(in: .horizontal) {
                    Text(match.title).fixedSize()
                    Text(match.title.replacingOccurrences(of: " · ", with: "\n"))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .wisselLabel(.headline)
                .multilineTextAlignment(.center)
                Image(systemName: "arrow.right")
                    .font(.headline)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(WisselColors.signal)
        // Black on amber; while it cannot be tapped the glass is grey, and ink stays readable on it in both modes.
        .foregroundStyle(isAvailable ? WisselColors.onSignal : WisselColors.ink)
        .disabled(!isAvailable)
        .accessibilityLabel(Text(verbatim: match.title))
        .accessibilityShowsLargeContentViewer()
        .accessibilityIdentifier("spelers.match")
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .frame(maxWidth: trailing ? 385 : .infinity)
        .frame(maxWidth: .infinity, alignment: .trailing)
        // The margins of the list above it.
        .scenePadding(.horizontal)
        .padding(.vertical, 6)
    }
}
