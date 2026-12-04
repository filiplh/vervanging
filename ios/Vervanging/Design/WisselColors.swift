import SwiftUI

/// The Wisselbord look's colours (plan decision #49, `docs/spikes/2026-redesign.md` › The Wisselbord look).
///
/// Each token is a colour set in `Colors.xcassets` with four values: light, dark, and an Increase Contrast value for
/// each. Screens use these tokens, never literal colours. Text goes only on the fill it is paired with in
/// ``textPairs``: those pairs are the ones `TokenContrastTests` proves reach WCAG's 4.5:1 in every variant.
///
/// ⚠ The Increase Contrast values were chosen for #173 (except `#6E4500`, from the spike) so that every pair's ratio
/// goes up; nobody has looked at them on screen yet. ⚠ Every ratio is computed with the WCAG formula from these
/// values; none was measured on a real iPhone, the iPhone Duo or in a sports hall.
///
/// Glass stays in the bars (plan decision #37): these colours are for the content layer, plus the amber background of
/// the one prominent glass action (Wissel, Start), which is ``signal`` with ``onSignal`` text.
enum WisselColors {
    /// The colour set names, for code that needs a `UIColor` (tests, UIKit) rather than a SwiftUI `Color`.
    enum Name {
        static let page = "WisselPage"
        static let board = "WisselBoard"
        static let boardText = "WisselBoardText"
        static let signal = "WisselSignal"
        static let onSignal = "WisselOnSignal"
        static let signalText = "WisselSignalText"
        static let eruit = "WisselEruit"
        static let erin = "WisselErin"
        static let ink = "WisselInk"
        static let muted = "WisselMuted"
        static let pageRed = "WisselPageRed"
    }

    /// The page behind everything: white in light mode, black in dark mode.
    static let page = Color(Name.page)
    /// The board, the opaque near-black content surface (the time board, the substitution board), the same in light
    /// and dark mode; pure black with Increase Contrast.
    static let board = Color(Name.board)
    /// Plain text on the ``board``: white (labels such as "Wissel op", "Blok 2 van 12").
    static let boardText = Color(Name.boardText)
    /// LED amber, the one signal colour: the time on the ``board``, and the fill of the primary action. Only for time
    /// and the primary action, never decoration.
    static let signal = Color(Name.signal)
    /// Text and symbols on a ``signal`` fill: black in every mode.
    static let onSignal = Color(Name.onSignal)
    /// Amber as a text tint on the ``page``: dark amber on white, LED amber on black.
    static let signalText = Color(Name.signalText)
    /// Eruit red, for the ▼ numbers of who goes off, on the ``board``. Always with the arrow and the word, never colour
    /// alone.
    static let eruit = Color(Name.eruit)
    /// Erin green, for the ▲ numbers of who comes on, on the ``board``. Always with the arrow and the word, never
    /// colour alone.
    static let erin = Color(Name.erin)
    /// Ink, the main text on the ``page``: near black in light mode, white in dark mode.
    static let ink = Color(Name.ink)
    /// Muted text on the ``page``, for secondary information.
    static let muted = Color(Name.muted)
    /// Red for error text on the ``page`` (#225), such as the setup screen's save-failed message: a deep red on white,
    /// the Eruit red on black. Always with a warning symbol, never colour alone. ``eruit`` is for the ``board`` only.
    ///
    /// ⚠ The values were chosen for #225 from the WCAG formula; nobody has looked at them on a real iPhone yet.
    static let pageRed = Color(Name.pageRed)

    /// A text colour on the fill it may be used on.
    struct TextPair: Sendable {
        let text: String
        let fill: String
        /// The lowest contrast this pair may have in its plain light and dark values: 4.5:1 for text, or the ratio
        /// the redesign spike measured on the proofs when that is higher. Increase Contrast may only raise it.
        let floor: Double
    }

    /// Every text-on-fill combination the look uses. A new combination is added here first, so the contrast test
    /// covers it.
    static let textPairs: [TextPair] = [
        TextPair(text: Name.signal, fill: Name.board, floor: 11.76),
        TextPair(text: Name.eruit, fill: Name.board, floor: 6.26),
        TextPair(text: Name.erin, fill: Name.board, floor: 10.83),
        TextPair(text: Name.boardText, fill: Name.board, floor: 4.5),
        TextPair(text: Name.onSignal, fill: Name.signal, floor: 12.89),
        TextPair(text: Name.signalText, fill: Name.page, floor: 5.73),
        TextPair(text: Name.ink, fill: Name.page, floor: 4.5),
        TextPair(text: Name.muted, fill: Name.page, floor: 4.5),
        TextPair(text: Name.pageRed, fill: Name.page, floor: 4.5),
    ]
}
