import CoreGraphics
import Testing
@testable import Vervanging

/// The plan's LED strips (#240): every block's segment is as wide as every other, the first block of each quarter
/// included, a whole number of pixels, with the live time board's gaps (3 pt between blocks, 8 pt between quarters).
/// Before #240 the first block of each quarter (4, 7 and 10) had a narrower column, and its lit dot came out smaller.
@MainActor
struct PlanStripTests {
    /// The strip widths the screens give it: the phone's plan (about 206 pt at the default text size), the stacked rows
    /// at the accessibility sizes, and the Duo's inner screen upright and turned (#179), plus every width in between.
    static let widths: [CGFloat] = Array(stride(from: 60, through: 720, by: 0.37)) + [158, 206, 312.5, 326]

    @Test(arguments: [(12, 3), (8, 2), (4, 1), (10, 3), (6, 4)])
    func everySegmentIsAsWideAsEveryOtherAtEveryWidth(blocks: Int, perQuarter: Int) {
        for scale: CGFloat in [2, 3] {
            for width in Self.widths {
                let slots = PlanGrid.segmentSlots(width: width, blocks: blocks, perQuarter: perQuarter, scale: scale)
                let context = "\(blocks) blocks of \(perQuarter) per quarter, \(width) pt at @\(Int(scale))x"
                #expect(slots.count == blocks, "\(context)")
                #expect(Set(slots.map(\.width)).count == 1, "\(context): \(slots.map(\.width))")
                for slot in slots {
                    #expect(isWholePixel(slot.x, scale) && isWholePixel(slot.width, scale), "\(context): \(slot)")
                }
                for b in 1..<blocks {
                    let gap = slots[b].x - (slots[b - 1].x + slots[b - 1].width)
                    let expected = b % perQuarter == 0 ? PlanGrid.quarterGap : PlanGrid.segmentGap
                    #expect(abs(gap - expected) < 1e-9, "\(context): the gap before block \(b + 1) is \(gap)")
                }
                // Inside the strip, and as wide as it can be: one pixel more per segment would not fit.
                let last = slots[blocks - 1]
                #expect(slots[0].x >= 0 && last.x + last.width <= width + 1e-9, "\(context): \(slots)")
                let wider = CGFloat(blocks) * (slots[0].width + 1 / scale)
                    + PlanGrid.gapsWidth(blocks: blocks, perQuarter: perQuarter)
                #expect(wider > width, "\(context): the segments could be wider")
                // Centred: the room before the strip is rounded down to a pixel, so it and the room after it differ by
                // less than two pixels (the strip's own width need not be a whole number of pixels).
                #expect(abs(slots[0].x - (width - last.x - last.width)) < 2 / scale + 1e-9, "\(context)")
            }
        }
    }

    /// The case the owner saw (#240): on the phone, blocks 4, 7 and 10 start a quarter, and their segments are now
    /// exactly as wide as block 1's.
    @Test func theFirstBlockOfEachQuarterIsAsWideAsTheOthersOnThePhone() {
        let slots = PlanGrid.segmentSlots(width: 206, blocks: 12, perQuarter: 3, scale: 3)
        for block in [4, 7, 10] { #expect(slots[block - 1].width == slots[0].width, "block \(block)") }
        // 206 pt less the gaps (3 × 8 pt and 8 × 3 pt) over 12 blocks, rounded down to a pixel at @3x.
        #expect(PlanGrid.gapsWidth(blocks: 12, perQuarter: 3) == 48)
        #expect(abs(slots[0].width - 13) < 1e-9)
    }

    @Test func aStripWithNoBlocksOrNoRoomHasNoNegativeSegments() {
        #expect(PlanGrid.segmentSlots(width: 200, blocks: 0, perQuarter: 3, scale: 3).isEmpty)
        let cramped = PlanGrid.segmentSlots(width: 20, blocks: 12, perQuarter: 3, scale: 3)
        #expect(cramped.count == 12)
        #expect(cramped.allSatisfy { $0.width == 0 && $0.x >= 0 })
        // A quarter length of 0 counts as one block per quarter rather than dividing by zero.
        #expect(PlanGrid.segmentSlots(width: 200, blocks: 4, perQuarter: 0, scale: 2).count == 4)
    }

    /// A wide segment is a capsule, as on the time board; a narrow one a bar with rounded corners, so it never comes
    /// out round.
    @Test func aNarrowSegmentKeepsItsCornersSmallerThanACapsule() {
        // The phone: 13 × 8 pt, a capsule (radius half the height).
        #expect(LEDSegment.cornerRadius(CGSize(width: 13, height: 8)) == 4)
        // The Duo's inner screen upright: about 8 × 8 pt, a rounded bar (a third of the width), not a circle.
        #expect(abs(LEDSegment.cornerRadius(CGSize(width: 8, height: 8)) - 8 / 3) < 1e-9)
        // A thin bench segment stays a capsule wherever it fits.
        #expect(LEDSegment.cornerRadius(CGSize(width: 8, height: 3)) == 1.5)
        #expect(LEDSegment.cornerRadius(.zero) == 0)
    }

    private func isWholePixel(_ value: CGFloat, _ scale: CGFloat) -> Bool {
        abs((value * scale).rounded() - value * scale) < 1e-6
    }
}
