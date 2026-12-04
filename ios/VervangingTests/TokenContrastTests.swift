import Testing
import UIKit
@testable import Vervanging

/// The Wisselbord colour tokens (#173): every text-on-fill pair in `WisselColors.textPairs` reaches WCAG's 4.5:1 for
/// text, and its floor (the redesign spike's measured ratio where there is one), in light and dark mode, with and
/// without Increase Contrast. Increase Contrast never lowers a pair's contrast.
@MainActor
struct TokenContrastTests {
    nonisolated static let variants: [(String, UIUserInterfaceStyle, UIAccessibilityContrast)] = [
        ("light", .light, .normal),
        ("dark", .dark, .normal),
        ("light, Increase Contrast", .light, .high),
        ("dark, Increase Contrast", .dark, .high),
    ]

    nonisolated static let allNames = [
        WisselColors.Name.page, WisselColors.Name.board, WisselColors.Name.boardText, WisselColors.Name.signal,
        WisselColors.Name.onSignal, WisselColors.Name.signalText, WisselColors.Name.eruit, WisselColors.Name.erin,
        WisselColors.Name.ink, WisselColors.Name.muted, WisselColors.Name.pageRed,
    ]

    static func traits(_ style: UIUserInterfaceStyle, _ contrast: UIAccessibilityContrast) -> UITraitCollection {
        UITraitCollection { traits in
            traits.userInterfaceStyle = style
            traits.accessibilityContrast = contrast
        }
    }

    static func resolved(_ name: String, _ traits: UITraitCollection) throws -> UIColor {
        let color = try #require(UIColor(named: name, in: .main, compatibleWith: traits), "\(name) is in the app")
        return color.resolvedColor(with: traits)
    }

    static func ratio(_ pair: WisselColors.TextPair, _ traits: UITraitCollection) throws -> Double {
        LiveColourTests.contrast(try resolved(pair.text, traits), try resolved(pair.fill, traits))
    }

    @Test(arguments: WisselColors.textPairs.indices, variants.indices)
    func everyTextPairReachesItsFloor(_ pairIndex: Int, _ variantIndex: Int) throws {
        let pair = WisselColors.textPairs[pairIndex]
        let (name, style, contrast) = Self.variants[variantIndex]
        let ratio = try Self.ratio(pair, Self.traits(style, contrast))
        #expect(ratio >= 4.5, "\(pair.text) on \(pair.fill), \(name): \(ratio):1")
        #expect(ratio >= pair.floor, "\(pair.text) on \(pair.fill), \(name): \(ratio):1, floor \(pair.floor):1")
    }

    @Test(arguments: WisselColors.textPairs.indices)
    func increaseContrastNeverLowersAPair(_ pairIndex: Int) throws {
        let pair = WisselColors.textPairs[pairIndex]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let plain = try Self.ratio(pair, Self.traits(style, .normal))
            let high = try Self.ratio(pair, Self.traits(style, .high))
            let mode = style == .light ? "light" : "dark"
            #expect(high >= plain, "\(pair.text) on \(pair.fill), \(mode): \(high):1 with Increase Contrast, \(plain):1 without")
        }
    }

    /// Every token is a colour set the app ships, so a typo in a name fails here rather than drawing nothing.
    @Test(arguments: allNames)
    func everyTokenIsInTheAssetCatalog(_ name: String) throws {
        for (_, style, contrast) in Self.variants {
            _ = try Self.resolved(name, Self.traits(style, contrast))
        }
    }

    /// The tokens that change with the mode do change: the page, the text on it, and the amber text tint.
    @Test(arguments: [WisselColors.Name.page, WisselColors.Name.ink, WisselColors.Name.muted,
                      WisselColors.Name.signalText, WisselColors.Name.pageRed])
    func pageTokensDifferBetweenLightAndDark(_ name: String) throws {
        let light = LiveColourTests.components(try Self.resolved(name, Self.traits(.light, .normal)))
        let dark = LiveColourTests.components(try Self.resolved(name, Self.traits(.dark, .normal)))
        #expect(light != dark, "\(name)")
    }

    /// The page red (#225) in all four variants: these values are not in the spike, so they are pinned here.
    @Test func thePageRedValues() throws {
        let expected: [(UIUserInterfaceStyle, UIAccessibilityContrast, UInt32)] = [
            (.light, .normal, 0xB3261E), (.dark, .normal, 0xFF5C4F), (.light, .high, 0x8C1D18), (.dark, .high, 0xFF7A6E),
        ]
        for (style, contrast, hex) in expected {
            let rgb = LiveColourTests.components(try Self.resolved(WisselColors.Name.pageRed, Self.traits(style, contrast)))
            let value = rgb.prefix(3).reduce(UInt32(0)) { ($0 << 8) | UInt32(($1 * 255).rounded()) }
            let variant = "\(style == .light ? "light" : "dark")\(contrast == .high ? ", Increase Contrast" : "")"
            #expect(value == hex, "\(variant): \(String(value, radix: 16))")
        }
    }

    /// The values match the spike's palette table (`docs/spikes/2026-redesign.md` › The Wisselbord look).
    @Test func thePlainValuesAreTheSpikesPalette() throws {
        let expected: [(String, UIUserInterfaceStyle, UInt32)] = [
            (WisselColors.Name.page, .light, 0xFFFFFF), (WisselColors.Name.page, .dark, 0x000000),
            (WisselColors.Name.board, .light, 0x0F0F12), (WisselColors.Name.board, .dark, 0x0F0F12),
            (WisselColors.Name.signal, .light, 0xFFC21A), (WisselColors.Name.signal, .dark, 0xFFC21A),
            (WisselColors.Name.signalText, .light, 0x8F5B00), (WisselColors.Name.signalText, .dark, 0xFFC21A),
            (WisselColors.Name.eruit, .dark, 0xFF5C4F), (WisselColors.Name.erin, .dark, 0x3DDE85),
            (WisselColors.Name.ink, .light, 0x0A0A0A), (WisselColors.Name.ink, .dark, 0xFFFFFF),
            (WisselColors.Name.muted, .light, 0x5C5C60), (WisselColors.Name.muted, .dark, 0x9A9AA0),
        ]
        for (name, style, hex) in expected {
            let rgb = LiveColourTests.components(try Self.resolved(name, Self.traits(style, .normal)))
            let value = rgb.prefix(3).reduce(UInt32(0)) { ($0 << 8) | UInt32(($1 * 255).rounded()) }
            #expect(value == hex, "\(name), \(style == .light ? "light" : "dark"): \(String(value, radix: 16))")
        }
    }
}
