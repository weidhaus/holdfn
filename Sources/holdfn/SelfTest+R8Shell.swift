import AppKit
import SwiftUI

/// Round 8's shell checks: the visual fixes that can be measured without a
/// window on screen. Kept in its own file, as the round's other halves are.
extension SelfTest {
    func r8Shell(_ c: Checks) throws {
        print("\nR8 · shell")
        c.expect(ModelStatus.percent(0.42), "42%", "a percentage as the pill says it, with no space")
        c.expect([.nan, .infinity, -.infinity, -0.3, 1.7].map(ModelStatus.percent), ["0%", "0%", "0%", "0%", "99%"],
                 "no trap on NaN or infinity, and 0 to 99 whatever the fraction")

        // onAccentLabel: the forced ink only while the window is active.
        let (active, inactive) = MainActor.assumeIsolated { (Self.labelInk(active: true), Self.labelInk(active: false)) }
        c.expect(active > 0.9, true, "an active window's prominent label is white on the light ink (luminance \(active))")
        c.expect((0..<0.2).contains(inactive), true, "an inactive one keeps the system's label, not white on grey (luminance \(inactive))")

        // A served oMLX name this long made the Model popup, fixed to its
        // title, widen the card and the window to 997 pt.
        let column = HubView.width - 2 * Studio.Space.xl
        let narrowest = MainActor.assumeIsolated { () -> CGFloat in
            let long = "mlx-community/Qwen3.8-27B-Instruct-abliterated-DWQ-MLX-4bit-v2-long-context"
            let section = RephraseSection(hotkey: .default, latch: nil, pro: true, preset: (apple: nil, served: [long]))
            return NSHostingController(rootView: section)
                .sizeThatFits(in: CGSize(width: 10, height: CGFloat.greatestFiniteMagnitude)).width
        }
        c.expect(narrowest <= column, true,
                 "Rephrase with a long oMLX name fits Settings' \(Int(column)) pt column (narrowest \(Int(narrowest)) pt)")

        let glyph = MainActor.assumeIsolated { Self.glyphColumns() }
        c.expect(glyph.idle.map { abs($0.left - $0.right) <= 1 }, [true, true],
                 "the idle mark is centred in its item at 1x and 2x: \(glyph.idle.map { "\($0.left)|\($0.right)" })")
        c.expect(glyph.soft, 0, "the 1x badges are whole pixels: no part-covered ones")

        let tile = MainActor.assumeIsolated { Self.alpha(BrandMark.tileImage(points: 32), width: 32, scale: 1) }
        c.expect([tile[16 * 32], tile[0]], [255, 0],
                 "the in-app tile runs edge to edge, no icon margin, and its corners are round")

        accentColour(c)
    }

    /// Branding/Accent.xcassets is Ocean's ink, as Studio has it.
    private func accentColour(_ c: Checks) {
        guard let icon = AppIcon.layeredSource(binary: Bundle.main.executablePath ?? CommandLine.arguments[0]),
            let data = try? Data(contentsOf: AppIcon.accentCatalogue(beside: icon)
                .appendingPathComponent("AccentColor.colorset/Contents.json")),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let colours = json["colors"] as? [[String: Any]]
        else {
            print("AccentColor — skipped: no checkout beside this binary")
            return
        }
        let hexes = colours.compactMap { entry -> UInt32? in
            guard let parts = (entry["color"] as? [String: Any])?["components"] as? [String: String] else { return nil }
            let value = { (key: String) in UInt32(parts[key]?.dropFirst(2) ?? "", radix: 16) ?? 0 }
            return value("red") << 16 | value("green") << 8 | value("blue")
        }
        c.expect(hexes, [Studio.Theme.ocean.inkLight, Studio.Theme.ocean.inkDark],
                 "the app's accent colour is Ocean's ink, light and dark")
    }

    /// How light a prominent button's label is drawn, in a window active or not.
    @MainActor
    private static func labelInk(active: Bool) -> Double {
        let label = Text("Continue").font(.system(size: 20, weight: .bold)).onAccentLabel()
            .environment(\.appearsActive, active).environment(\.colorScheme, .light)
        return inkLuminance(ImageRenderer(content: label).nsImage)
    }

    /// The mean luminance of the inked pixels: the ink a label is drawn in
    /// (the system's label is 85 % opaque).
    private static func inkLuminance(_ image: NSImage?) -> Double {
        guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return -1 }
        let rep = NSBitmapImageRep(cgImage: cg)
        var sum = 0.0, count = 0.0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let colour = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), colour.alphaComponent > 0.6 else { continue }
                sum += 0.2126 * colour.redComponent + 0.7152 * colour.greenComponent + 0.0722 * colour.blueComponent
                count += 1
            }
        }
        return count > 0 ? sum / count : -1
    }

    /// `image` drawn into a bitmap `width` points wide at `scale`, its alpha
    /// row by row from the top.
    @MainActor
    private static func alpha(_ image: NSImage, width: Int, scale: Int) -> [UInt8] {
        let w = width * scale, h = Int(image.size.height) * scale
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: w * 4, bitsPerPixel: 32)
        else { return [] }
        // Points before the context, so it draws at `scale` pixels a point.
        rep.size = NSSize(width: CGFloat(width), height: image.size.height)
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else { return [] }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.bitmapData else { return [] }
        return (0..<(w * h)).map { data[$0 * 4 + 3] }
    }

    /// The idle glyph's empty columns left and right of its ink, at 1x and
    /// 2x, and how many 1x badge pixels are part-covered.
    @MainActor
    private static func glyphColumns() -> (idle: [(left: Int, right: Int)], soft: Int) {
        let width = Int(BrandMark.widestGlyph)
        let idle = [1, 2].map { scale -> (left: Int, right: Int) in
            let w = width * scale
            let inked = alpha(BrandMark.glyphImage(.idle), width: width, scale: scale).enumerated()
                .filter { $0.element > 64 }.map { $0.offset % w }
            return ((inked.min() ?? 0), w - 1 - (inked.max() ?? w))
        }
        let badgeColumn = Int(BrandMark.markX + BrandMark.badgeX)
        let soft = BrandMark.State.allCases.filter { $0.pixels != nil }.map { state in
            alpha(BrandMark.glyphImage(state), width: width, scale: 1).enumerated()
                .filter { $0.offset % width >= badgeColumn && (9...246).contains($0.element) }.count
        }.reduce(0, +)
        return (idle, soft)
    }
}
