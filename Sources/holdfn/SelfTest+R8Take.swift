import AppKit
import Foundation

/// UX round 8, the take's half: the pill's bars' ballistics.
extension SelfTest {
    func r8Take(_ c: Checks) throws {
        print("\nUX round 8 · take")
        r8Ballistics(c)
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
