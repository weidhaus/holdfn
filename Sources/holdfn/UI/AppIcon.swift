import AppKit
import Foundation

/// Builds HoldFn's application icon at install time from `BrandMark`, the
/// same drawing as Branding/AppIcon.icns: the graphite tile, two silver lines
/// and the ocean caret, with the 16 px pixel redraw.
///
/// Generated rather than shipped so the binary stays self-contained — there is
/// no resource bundle to install alongside it. Without an icon the .app shows
/// the blank placeholder document, and anything holdfn posts inherits it.
enum AppIcon {
    /// Sizes macOS expects in an iconset, as (filename, pixel size).
    private static let sizes: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]

    /// Render the icon into `directory` as holdfn.icns. Returns its filename,
    /// or nil if anything went wrong — an app without an icon is worse-looking,
    /// not broken, so this never throws into the install path.
    static func write(into directory: URL) -> String? {
        let fm = FileManager.default
        let iconset = directory.appendingPathComponent("holdfn.iconset", isDirectory: true)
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

        let icns = directory.appendingPathComponent("holdfn.icns")
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        task.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
        task.standardError = Pipe()
        guard (try? task.run()) != nil else { return nil }
        task.waitUntilExit()
        guard task.terminationStatus == 0, fm.fileExists(atPath: icns.path) else { return nil }
        return "holdfn.icns"
    }

    /// One square PNG of the icon.
    private static func render(pixels: Int) -> Data? {
        NSBitmapImageRep(cgImage: BrandMark.icon(pixels)).representation(using: .png, properties: [:])
    }
}
