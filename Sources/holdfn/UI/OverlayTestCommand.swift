import AppKit
import ArgumentParser
import Foundation

/// Hidden debug command: drive the recording overlay with synthetic levels
/// and live text — no microphone or accessibility needed — snapshot the pill
/// to PNGs, and print render diagnostics. The pill appears under the caret,
/// or bottom centre without one, for about five seconds while this runs.
struct OverlayTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "overlay-test",
        abstract: "Drive the overlay with fake input and snapshot it (debug).",
        shouldDisplay: false
    )

    private static func snapshotPath(_ n: Int) -> String {
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("overlay-\(n).png").path
    }

    func run() throws {
        MainActor.assumeIsolated { runMain() }
    }

    // Same shape as Run: synchronous entry, main-actor body. This one also
    // ends in app.run(), so it carries the same main-queue constraint.
    @MainActor
    private func runMain() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let overlay = RecordingOverlay()
        overlay.show(.recording(key: "Fn"))

        let words = "the quick brown fox jumps over the lazy dog and keeps running through the wide open meadow"
            .split(separator: " ").map(String.init)

        // Timer fires on the run loop that scheduled it — the main one — so
        // this counter is never touched concurrently despite the @Sendable block.
        nonisolated(unsafe) var step = 0
        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
            step += 1
            // Same nonisolated entry points the daemon uses.
            overlay.pushLevel(Float.random(in: 0.05...0.5))
            overlay.pushLiveText(words.prefix(min(words.count, step)).joined(separator: " "))

            if step == 8 {
                MainActor.assumeIsolated { overlay.debugSnapshot(to: Self.snapshotPath(1)) }
            }
            if step == 16 {
                MainActor.assumeIsolated { overlay.debugSnapshot(to: Self.snapshotPath(2)) }
                timer.invalidate()
                MainActor.assumeIsolated { NSApp.terminate(nil) }
            }
        }

        app.run()
    }
}