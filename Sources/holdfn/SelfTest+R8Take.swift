import AppKit
import Foundation

/// UX round 8, the take's half: the pill hanging from a caret on every
/// screen of a wide desk, and its bars' ballistics.
extension SelfTest {
    func r8Take(_ c: Checks) throws {
        print("\nUX round 8 · take")
        r8CaretPin(c)
        r8Ballistics(c)
    }

    /// Wherever the caret is, the pill stays on the caret's screen whole;
    /// with room, its bars stay under the caret as it grows rightward.
    private func r8CaretPin(_ c: Checks) {
        print("\nRecordingOverlay.placement — the pill pinned under the caret")
        let left = CGRect(x: -2560, y: 0, width: 2560, height: 1415)
        let laptop = CGRect(x: 0, y: 0, width: 1512, height: 949)
        let ultrawide = CGRect(x: 1512, y: -200, width: 5120, height: 2135)
        let screens = [left, laptop, ultrawide]
        let inset = RecordingOverlay.inset
        // From one word to the widest it gets.
        let widths: [CGFloat] = [120, 300, 526]
        func pills(_ x: CGFloat, y: CGFloat = 500) -> [ClosedRange<CGFloat>] {
            let p = RecordingOverlay.placement(
                anchors: .init(caret: CGRect(x: x, y: y, width: 2, height: 18), window: nil), screens: screens, fallback: laptop)
            return widths.map { w in
                let from = p.origin.x + RecordingOverlay.pillX(lead: p.lead ?? .nan, width: w)
                return from...(from + w)
            }
        }
        func inside(_ ranges: [ClosedRange<CGFloat>], _ screen: CGRect) -> Bool {
            ranges.allSatisfy { $0.lowerBound >= screen.minX + inset && $0.upperBound <= screen.maxX - inset }
        }
        let mid = pills(4000)
        c.expect(mid.map(\.lowerBound), [3984, 3984, 3984], "ultrawide, mid-screen: the leading edge stays put as it grows")
        c.expect(inside(mid, ultrawide), true, "and the pill is on the ultrawide")
        let rightEdge = pills(ultrawide.maxX - 12)
        c.expect(inside(rightEdge, ultrawide), true, "at the ultrawide's right edge, 5120 pt out, it stays on that screen")
        c.expect(rightEdge.map(\.upperBound), Array(repeating: ultrawide.maxX - inset, count: 3),
                 "growing leftward from its right edge once it would run off")
        let seam = pills(ultrawide.minX + 3)
        c.expect(inside(seam, ultrawide), true, "a caret just inside the ultrawide: never on the laptop beside it")
        let laptopEdge = pills(laptop.maxX - 7)
        c.expect(inside(laptopEdge, laptop), true, "a caret at the laptop's right edge: never on the ultrawide beside it")
        let negative = pills(-5)
        c.expect(inside(negative, left), true, "a display left of the main one, at negative x: on that display")
        c.expect(pills(left.minX + 2).map(\.lowerBound), Array(repeating: left.minX + inset, count: 3),
                 "at its far left edge, slid on with the shadow's room")
        let laptopMid = pills(700)
        c.expect(laptopMid.map(\.lowerBound), [684, 684, 684], "on the laptop, the bars under the caret: 16 pt in from the pill's edge")
        c.expect(
            RecordingOverlay.placement(anchors: .init(caret: nil, window: nil), screens: screens, fallback: laptop).lead, nil,
            "with no caret it is centred, as before")
    }

    /// The bars move with the voice: up at once, down by a fifth each
    /// update, the same each time for the same level, and at rest once the
    /// mic has closed.
    private func r8Ballistics(_ c: Checks) {
        print("\nOverlayModel.pushLevel — the bars' ballistics")
        let (rise, fall, again, rested, shape): ([Float], [Float], Bool, [Float], [Float]) = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.pushLevel(0.1)
            let up = model.meter.levels[2]
            var falling: [Float] = []
            for _ in 0..<3 {
                model.pushLevel(0)
                falling.append(model.meter.levels[2])
            }
            let other = OverlayModel()
            model.settle()
            model.pushLevel(0.05)
            other.pushLevel(0.05)
            let same = model.meter.levels == other.meter.levels
            let peak = model.meter.levels[2]
            let shape = model.meter.levels.map { $0 / peak }
            model.settle()
            return ([up], falling, same, model.meter.levels, shape)
        }
        let heard = Float(SoundCheckView.meterFraction(0.1))
        c.expect(rise, [heard], "a level shows at once, on Mic Check's 60 dB scale")
        c.expect(fall.map { ($0 * 1000).rounded() }, [0.8, 0.64, 0.512].map { (heard * $0 * 1000).rounded() },
                 "then falls by a fifth each update, as Mic Check's meter does")
        c.expect(again, true, "the same level draws the same bars every time: no chance in them")
        c.expect(shape.map { ($0 * 100).rounded() }, [55, 85, 100, 100, 85, 55], "each bar its fixed share, the centre highest")
        c.expect(rested, Array(repeating: 0, count: OverlayModel.barCount), "and the mic closed, they rest")
    }
}
