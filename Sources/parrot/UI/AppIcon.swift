import AppKit
import Foundation

/// Builds parrot's application icon at install time from the same bird that
/// sits in the menu bar.
///
/// Generated rather than shipped so the binary stays self-contained — there is
/// no resource bundle to install alongside it, which is the reason the SVG is
/// inline in the first place. Without an icon the .app shows the blank
/// placeholder document, and anything parrot posts inherits it.
enum AppIcon {
    /// The menu-bar bird is a template outline sized for 16pt. An app icon has
    /// to read at 16px and at 512px, on light and dark, so it gets a filled
    /// rounded square behind it rather than a bare glyph — and a heavier stroke
    /// than the menu bar uses, because a 1.5 hairline disappears once the glyph
    /// is scaled down into a notification badge.
    private static let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" \
        stroke="#B5D1FF" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">\
        <path d="M16 7h.01"/>\
        <path d="M3.4 18H12a8 8 0 0 0 8-8V7a4 4 0 0 0-7.28-2.3L2 20"/>\
        <path d="m20 7 2 .5-2 .5"/>\
        <path d="M10 18v3"/>\
        <path d="M14 17.75V21"/>\
        <path d="M7 18a6 6 0 0 0 3.84-10.61"/>\
        </svg>
        """

    /// Sizes macOS expects in an iconset, as (filename, pixel size).
    private static let sizes: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]

    /// Render the icon into `directory` as parrot.icns. Returns its filename,
    /// or nil if anything went wrong — an app without an icon is worse-looking,
    /// not broken, so this never throws into the install path.
    static func write(into directory: URL) -> String? {
        let fm = FileManager.default
        let iconset = directory.appendingPathComponent("parrot.iconset", isDirectory: true)
        try? fm.removeItem(at: iconset)
        guard (try? fm.createDirectory(at: iconset, withIntermediateDirectories: true)) != nil
        else { return nil }
        defer { try? fm.removeItem(at: iconset) }

        for (filename, pixels) in sizes {
            guard let png = render(pixels: pixels) else { return nil }
            guard (try? png.write(to: iconset.appendingPathComponent(filename))) != nil else {
                return nil
            }
        }

        let icns = directory.appendingPathComponent("parrot.icns")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        task.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
        task.standardError = Pipe()
        guard (try? task.run()) != nil else { return nil }
        task.waitUntilExit()
        guard task.terminationStatus == 0, fm.fileExists(atPath: icns.path) else { return nil }
        return "parrot.icns"
    }

    /// One square PNG: rounded slate background, bird centred on top.
    private static func render(pixels: Int) -> Data? {
        guard let svgData = svg.data(using: .utf8), let bird = NSImage(data: svgData) else {
            return nil
        }
        let size = CGFloat(pixels)
        guard
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

        // macOS app icons sit in a rounded square with a margin; matching that
        // keeps it from looking oversized beside every other icon.
        let inset = size * 0.08
        let box = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
        let corner = box.width * 0.22
        // Studio.surface's dark value, and the blue the recording overlay
        // already uses. The icon used to be white on slate, which made it look
        // like a different product from the bird in the window.
        NSColor(hex: 0x1D2326).setFill()
        NSBezierPath(roundedRect: box, xRadius: corner, yRadius: corner).fill()

        let glyph = box.insetBy(dx: box.width * 0.18, dy: box.height * 0.18)
        bird.draw(
            in: glyph, from: .zero, operation: .sourceOver, fraction: 1,
            respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])

        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}
