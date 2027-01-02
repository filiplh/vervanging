import SwiftUI
import Testing
import UIKit
@testable import Vervanging

/// Who is on court in the live screen's stat sheet (#167, #175): the ink text and the amber bar of an on-court cell or
/// row each reach WCAG's 4.5:1 on the page in light and dark mode, with and without Increase Contrast, and Increase
/// Contrast never lowers them. Both are `WisselColors` tokens; the text is a pair `WisselColors.textPairs` lists, so
/// `TokenContrastTests` covers it too. (Before #175 this checked white text on the blue `OnCourtFill`.)
@MainActor
struct LiveColourTests {
    nonisolated static let variants: [(String, UIUserInterfaceStyle, UIAccessibilityContrast)] = [
        ("light", .light, .normal),
        ("dark", .dark, .normal),
        ("light, Increase Contrast", .light, .high),
        ("dark, Increase Contrast", .dark, .high),
    ]

    /// The on-court text and the on-court bar, each on what it sits on.
    nonisolated static let onCourtColours = [("text", OnCourtCell.textName), ("bar", OnCourtCell.barName)]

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

    static func ratio(_ name: String, _ traits: UITraitCollection) throws -> Double {
        contrast(try resolved(name, traits), try resolved(OnCourtCell.fillName, traits))
    }

    @Test(arguments: onCourtColours.indices, variants.indices)
    func onCourtTextAndBarReachFourPointFiveToOne(_ colourIndex: Int, _ variantIndex: Int) throws {
        let (part, name) = Self.onCourtColours[colourIndex]
        let (variant, style, contrast) = Self.variants[variantIndex]
        let ratio = try Self.ratio(name, Self.traits(style, contrast))
        #expect(ratio >= 4.5, "the on-court \(part), \(variant): \(ratio):1")
    }

    @Test(arguments: onCourtColours.indices)
    func increaseContrastNeverLowersTheOnCourtColours(_ colourIndex: Int) throws {
        let (part, name) = Self.onCourtColours[colourIndex]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let plain = try Self.ratio(name, Self.traits(style, .normal))
            let high = try Self.ratio(name, Self.traits(style, .high))
            #expect(high >= plain, "the on-court \(part): \(high):1 with Increase Contrast, \(plain):1 without")
        }
    }

    /// The stat sheet uses the look's tokens: ink text and the amber text tint for the bar, both on the page, and the
    /// text is one of the pairs the look allows.
    @Test func theOnCourtColoursAreTheLooksTokens() {
        #expect(OnCourtCell.textName == WisselColors.Name.ink)
        #expect(OnCourtCell.barName == WisselColors.Name.signalText)
        #expect(OnCourtCell.fillName == WisselColors.Name.page)
        #expect(WisselColors.textPairs.contains { $0.text == OnCourtCell.textName && $0.fill == OnCourtCell.fillName })
        #expect(WisselColors.textPairs.contains { $0.text == OnCourtCell.barName && $0.fill == OnCourtCell.fillName })
    }

    /// Who goes off and who comes on, and everyone else, on the lineup board (#306): red, green and white, each a pair the
    /// look allows on the board. (The arrow, the word and the number say it too.)
    @Test func theLineupColoursArePairsOnTheBoard() {
        for name in [WisselColors.Name.eruit, WisselColors.Name.erin, WisselColors.Name.boardText] {
            #expect(WisselColors.textPairs.contains { $0.text == name && $0.fill == WisselColors.Name.board }, "\(name)")
        }
    }

    /// The bar has its own value for each mode and for Increase Contrast (the spike's darker `#6E4500` in light mode).
    @Test func theBarsIncreaseContrastVariantsDifferFromThePlainOnes() throws {
        func bar(_ style: UIUserInterfaceStyle, _ contrast: UIAccessibilityContrast) throws -> [CGFloat] {
            Self.components(try Self.resolved(OnCourtCell.barName, Self.traits(style, contrast)))
        }
        #expect(try bar(.light, .normal) != bar(.light, .high))
        #expect(try bar(.dark, .normal) != bar(.dark, .high))
        #expect(try bar(.light, .normal) != bar(.dark, .normal))
    }

    @Test func theFormulaGivesTheKnownRatios() {
        #expect(abs(Self.contrast(.white, .black) - 21) < 0.01)
        #expect(abs(Self.contrast(.white, .white) - 1) < 0.01)
    }

    // MARK: - WCAG 2 contrast

    static func components(_ color: UIColor) -> [CGFloat] {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha]
    }

    static func luminance(_ color: UIColor) -> Double {
        let channels = components(color).prefix(3).map { value -> Double in
            let channel = min(max(Double(value), 0), 1)
            return channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]
    }

    static func contrast(_ first: UIColor, _ second: UIColor) -> Double {
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}
