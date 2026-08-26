import AppKit
import ArgumentParser
import Foundation

/// Hidden debug command: drive the recording overlay with synthetic levels
/// and live text — no microphone or accessibility needed — snapshot the pill
/// to PNGs, and print render diagnostics. The pill appears bottom-center for
/// about five seconds while this runs.
struct OverlayTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "overlay-test",
        abstract: "Drive the overlay with fake input and snapshot it (debug).",
        shouldDisplay: false
    )

    func run() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let overlay = MainActor.assumeIsolated { RecordingOverlay() }
        MainActor.assumeIsolated { overlay.show(.recording) }

        let words = "the quick brown fox jumps over the lazy dog and keeps running through the wide open meadow"
            .split(separator: " ").map(String.init)

        var step = 0
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
            step += 1
            // Same nonisolated entry points the daemon uses.
            overlay.pushLevel(Float.random(in: 0.05...0.5))
            overlay.pushLiveText(words.prefix(min(words.count, step)).joined(separator: " "))

            if step == 8 {
                MainActor.assumeIsolated { overlay.debugSnapshot(to: "/tmp/parrot-overlay-1.png") }
            }
            if step == 16 {
                MainActor.assumeIsolated { overlay.debugSnapshot(to: "/tmp/parrot-overlay-2.png") }
                timer.invalidate()
                NSApp.terminate(nil)
            }
        }

        app.run()
    }
}