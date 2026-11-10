import AppKit
import Foundation

/// Builds HoldFn's application icon at install time from `BrandMark`, the
/// same drawing as Branding/AppIcon.icns: the navy tile, two pale blue lines
/// and the amber caret, with the 16 px pixel redraw.
///
/// Generated rather than shipped so the binary stays self-contained — there is
/// no resource bundle to install alongside it. Without an icon the .app shows
/// the blank placeholder document, and anything holdfn posts inherits it.
/// A bundle built in a checkout also gets the Icon Composer icon (`add`).
enum AppIcon {
    /// Sizes macOS expects in an iconset, as (filename, pixel size).
    private static let sizes: [(String, Int)] = [
        ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
        ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
        ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
        ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
        ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
    ]

    /// Both icons into `resources`, named in `info`: holdfn.icns drawn from
    /// BrandMark always (CFBundleIconFile), and Branding/HoldFn.icon compiled
    /// into Assets.car (CFBundleIconName) when this binary was built in a
    /// checkout and Xcode's actool is here, as Chronato's build-app.sh does.
    /// macOS takes Assets.car when it is there (on 26 with the system's
    /// glass); holdfn.icns is for every other copy. The catalogue carries
    /// Branding/Accent.xcassets too, Ocean's ink (NSAccentColorName): the
    /// focus rings, text selection and the sidebar's selection follow it
    /// under the Multicolor accent, where they were the system's blue.
    /// Bundled from an installed copy, `info` is that copy's and names its
    /// Assets.car: those two keys are named again only for this one's.
    static func add(to info: inout [String: Any], resources: URL, binary: String) {
        info["CFBundleIconName"] = nil
        info["NSAccentColorName"] = nil
        if let icns = write(into: resources) { info["CFBundleIconFile"] = icns }
        guard let document = layeredSource(binary: binary) else { return }
        let minimum = info["LSMinimumSystemVersion"] as? String ?? "26.0"
        if let name = compile(document, into: resources, minimum: minimum) {
            info["CFBundleIconName"] = name
            info["NSAccentColorName"] = accentName
        }
    }

    static let accentName = "AccentColor"

    /// Branding/Accent.xcassets, beside the icon document.
    static func accentCatalogue(beside document: URL) -> URL {
        document.deletingLastPathComponent().appendingPathComponent("Accent.xcassets")
    }

    /// Branding/HoldFn.icon in the checkout `binary` was built in
    /// (`<checkout>/.build/<triple>/<config>/holdfn`), or nil. Any other copy,
    /// a customer's included, has none and so never runs xcrun, which on a Mac
    /// without the developer tools offers to install them.
    static func layeredSource(binary: String) -> URL? {
        let parts = URL(fileURLWithPath: binary).resolvingSymlinksInPath().pathComponents
        guard let build = parts.lastIndex(of: ".build") else { return nil }
        let document = URL(fileURLWithPath: NSString.path(withComponents: Array(parts[..<build])))
            .appendingPathComponent("Branding/HoldFn.icon")
        return FileManager.default.fileExists(atPath: document.path) ? document : nil
    }

    /// actool with an absolute input path: it hands the job to a shared
    /// daemon that resolves a relative one against its own directory. Returns
    /// the icon's name, or nil after saying why: the bundle then has only
    /// holdfn.icns, the same drawing without the system's glass.
    private static func compile(_ document: URL, into resources: URL, minimum: String) -> String? {
        let fm = FileManager.default
        let out = fm.temporaryDirectory.appendingPathComponent("holdfn-icon-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: out) }
        let name = document.deletingPathExtension().lastPathComponent
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        task.arguments = [
            "actool", document.path, accentCatalogue(beside: document).path, "--compile", out.path,
            "--platform", "macosx", "--minimum-deployment-target", minimum, "--app-icon", name,
            "--accent-color", accentName,
            "--output-partial-info-plist", out.appendingPathComponent("partial.plist").path,
            "--output-format", "human-readable-text",
        ]
        // actool reports its errors on stdout.
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = pipe
        var said = "xcrun did not start"
        if (try? fm.createDirectory(at: out, withIntermediateDirectories: true)) != nil, (try? task.run()) != nil {
            said = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            task.waitUntilExit()
            let car = resources.appendingPathComponent("Assets.car")
            if task.terminationStatus == 0,
               (try? fm.copyItem(at: out.appendingPathComponent("Assets.car"), to: car)) != nil {
                return name
            }
        }
        let why = said.split(separator: "\n").first { $0.contains("error") } ?? Substring(said)
        FileHandle.standardError.write(Data(
            "note: no Assets.car, the app icon is holdfn.icns only. actool: \(why)\n".utf8))
        return nil
    }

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
