import AppKit
import ArgumentParser
import SwiftUI

// The site's app screenshots. scripts/app-shots.mjs copies this file into a detached worktree of the app (never the
// app's own checkout), registers it as a hidden subcommand and runs it with demo settings. Offscreen only: every view
// is drawn from a borderless window far off screen that is never ordered in. No status item, no hub, no licence pane:
// nothing here reads the keychain, the pasteboard or the user's settings (HOLDFN_CONFIG and HOLDFN_OMLX_SETTINGS point
// into the capture folder, and the bundle id is a capture one, so no real defaults are read either).
struct SiteCapture: ParsableCommand {
    static let configuration = CommandConfiguration(commandName: "site-capture", shouldDisplay: false)
    @Option var out: String

    func run() throws { MainActor.assumeIsolated { render() } }

    @MainActor
    private func render() {
        let env = ProcessInfo.processInfo.environment
        for key in ["HOLDFN_CONFIG", "HOLDFN_OMLX_SETTINGS"] {
            precondition(env[key]?.contains("site-capture") == true, "\(key) must point into the capture folder")
        }
        precondition(Bundle.main.bundleIdentifier?.hasSuffix("sitecapture") == true, "capture bundle id")
        NSApplication.shared.setActivationPolicy(.prohibited)
        let dir = URL(fileURLWithPath: out)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

        /// One view in the light and the dark appearance, at 2x, transparent wherever it draws nothing.
        func shot(_ view: some View, _ name: String, _ about: String, width: CGFloat? = nil, height: CGFloat? = nil) {
            for (mode, look) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                let host = NSHostingView(rootView: view.frame(width: width, height: height, alignment: .topLeading).fixedSize(horizontal: false, vertical: true))
                host.appearance = NSAppearance(named: look)
                var size = host.fittingSize
                let window = NSWindow(contentRect: NSRect(origin: NSPoint(x: -30000, y: -30000), size: size),
                                      styleMask: [.borderless], backing: .buffered, defer: true)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.appearance = NSAppearance(named: look)
                window.contentView = host
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                spin(0.4)
                // Measured again in the window: text wraps there, not before.
                size = host.fittingSize
                window.setContentSize(size)
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                spin(0.3)
                host.layoutSubtreeIfNeeded()
                let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                rep.size = size
                host.cacheDisplay(in: host.bounds, to: rep)
                // Rows below the content that the view left empty: cut, so the file is the view and nothing else.
                var bottom = rep.pixelsHigh
                while bottom > 1, (0..<rep.pixelsWide).allSatisfy({ rep.colorAt(x: $0, y: bottom - 1)?.alphaComponent ?? 0 == 0 }) { bottom -= 1 }
                let image = rep.cgImage!.cropping(to: CGRect(x: 0, y: 0, width: rep.pixelsWide, height: bottom))!
                let file = "\(name)-\(mode)@2x.png"
                try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(file))
                print("SHOT\t\(file)\t\(image.width)x\(image.height)\t\(about)")
                window.contentView = nil
            }
        }

        // The pill at the bottom of the screen, in the states the sites talk about.
        func pill(_ state: RecordingOverlay.State, preview: String = "", levels: [Float] = [], _ name: String, _ about: String) {
            let model = OverlayModel()
            model.state = state
            if !preview.isEmpty { model.setPreview(preview) }
            if !levels.isEmpty { model.meter.levels = levels }
            model.shown = true
            shot(OverlayPill(model: model), name, about)
        }
        let levels: [Float] = [0.30, 0.62, 0.88, 0.74, 0.52, 0.24]
        pill(.recording(key: Hotkey.default.label), preview: "Numbers look good, summary is in the doc.", levels: levels,
             "overlay-listening", "The pill while the key is held: the level, the words as they are heard, and how to finish.")
        pill(.handsFree(key: Hotkey.default.label, stopPhrase: "over and out"), preview: "Second point: the invoice goes out on Monday.", levels: levels,
             "overlay-handsfree", "Hands-free: the microphone stays open, with the key and the spoken stop phrase that end the take.")
        pill(.transcribing, "overlay-transcribing", "After the key is let go, while the take becomes text.")
        pill(.rephrasing(RephraseStyle.email.working, escape: true),
             "overlay-rephrasing", "Rephrase (Pro) at work on “as email”, with Esc to type the take as spoken.")
        // The guard's own note, from its own code, for an invented take and a rewrite that lost the time.
        let spoken = "Hi Alex, can we move the design review to Thursday at 2:30, and send me the slides before then"
        let rewrite = "Hi Alex,\n\nCould we move the design review to Thursday? Please send me the slides before then.\n\nThanks"
        if let note = RephraseGuard.verdict(original: spoken, rewrite: rewrite, style: .email)?.note {
            pill(.tip(note), "overlay-kept", "The guard's note when a rewrite lost a time: the take was typed as spoken.")
        }

        // Settings › Dictation › Rephrase, as the hub shows it: Apple's model, then a text model on the user's own server.
        func section(_ name: String, _ about: String) {
            shot(RephraseSection(hotkey: .default, latch: .default, pro: true, preset: (apple: nil, served: ["my-text-model"]))
                    .padding(Studio.Space.xl)
                    .background(Studio.canvas),
                 name, about, width: 640, height: 690)
        }
        try? Config.set("rephrase_model", to: "apple")
        section("settings-rephrase", "Settings › Dictation › Rephrase: the switch, the three styles and their words, Apple's model on this Mac.")
        try? Config.set("omlx_host", to: "studio.local:8000")
        try? Config.set("rephrase_model", to: OMLX.id(for: "my-text-model"))
        section("settings-rephrase-server", "The same section with a text model on the user's own server, and the note on where the text goes.")
        precondition(NSApp.windows.allSatisfy { !$0.isVisible }, "a window became visible")
    }
}
