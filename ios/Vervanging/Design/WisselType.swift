import SwiftUI

/// The Wisselbord look's type (plan decision #49, `docs/spikes/2026-redesign.md` › The Wisselbord look): SF Pro
/// Compressed Black for every number, SF Pro Condensed Bold in tracked capitals for labels, and SF Pro for names. All
/// system fonts (no third-party font), and all tied to a text style, so Dynamic Type scales them.
enum WisselType {
    /// Numbers that sit in text at a text style's size: jersey numbers in a row, plan rows, minutes. Compressed Black,
    /// with digits of equal width so columns line up and a changing number does not shift its neighbours.
    static func number(_ style: Font.TextStyle = .body) -> Font {
        .system(style, weight: .black).width(.compressed).monospacedDigit()
    }

    /// Labels: Condensed Bold. Use ``SwiftUI/View/wisselLabel(_:)`` for the full label look (capitals and tracking).
    static func label(_ style: Font.TextStyle = .caption) -> Font {
        .system(style, weight: .bold).width(.condensed)
    }

    /// Player names: plain SF Pro at the text style.
    static func name(_ style: Font.TextStyle = .body) -> Font {
        .system(style)
    }

    /// The tracking of a label at its text style's default size, in points; it scales with Dynamic Type like the text.
    /// ⚠ 1.2 pt is a judged value, not yet seen on a screen.
    static let labelTracking: CGFloat = 1.2
}

extension View {
    /// The board's big numbers (the time, the ▼ / ▲ jersey numbers): Compressed Black at `size` points for the
    /// default Dynamic Type setting, scaled with `style` as the person's text size changes (the spike's proofs kept
    /// these fixed; they must scale).
    func wisselBoardNumber(size: CGFloat, relativeTo style: Font.TextStyle = .largeTitle) -> some View {
        modifier(WisselBoardNumber(size: size, style: style))
    }

    /// A label: Condensed Bold in tracked capitals at `style`. Only the case changes on screen; the text and its
    /// String Catalog key stay as they are, and VoiceOver reads the words, not letters.
    func wisselLabel(_ style: Font.TextStyle = .caption) -> some View {
        modifier(WisselLabel(style: style))
    }
}

/// See ``SwiftUI/View/wisselBoardNumber(size:relativeTo:)``.
private struct WisselBoardNumber: ViewModifier {
    @ScaledMetric private var size: CGFloat

    init(size: CGFloat, style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: .black).width(.compressed).monospacedDigit())
    }
}

/// See ``SwiftUI/View/wisselLabel(_:)``.
private struct WisselLabel: ViewModifier {
    let style: Font.TextStyle
    @ScaledMetric private var tracking: CGFloat

    init(style: Font.TextStyle) {
        self.style = style
        _tracking = ScaledMetric(wrappedValue: WisselType.labelTracking, relativeTo: style)
    }

    func body(content: Content) -> some View {
        content
            .font(WisselType.label(style))
            .textCase(.uppercase)
            .tracking(tracking)
    }
}
