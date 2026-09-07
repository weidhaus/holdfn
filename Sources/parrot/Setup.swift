import ApplicationServices
import ArgumentParser
import AVFoundation
import IOKit.hid
import Foundation

struct Setup: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Walk through first-run permission setup."
    )

    func run() throws {
        print("parrot setup")
        print("============")
        print()
        print("Parrot needs three permissions:")
        print("  1. Accessibility — to detect the Fn key globally and inject text at the cursor.")
        print("  2. Input Monitoring — to actually receive those key events.")
        print("  3. Microphone — to record audio while you hold Fn.")
        print()
        print("Run from a terminal, these attach to the terminal app (Terminal/iTerm/Ghostty/etc.).")
        print("Run as a LaunchAgent (`parrot install --launch-at-login`), they attach to parrot")
        print("itself — the binary embeds its own Info.plist, so it has a stable TCC identity.")
        print()

        try waitForAccessibility()
        print()
        try waitForInputMonitoring()
        print()
        try waitForMicrophone()
        print()
        print("✓ all set. Run `parrot` to start the daemon.")
    }

    private func waitForAccessibility() throws {
        if AXIsProcessTrusted() {
            print("✓ accessibility already granted")
            return
        }

        print("→ opening accessibility prompt...")
        let promptKey = "AXTrustedCheckOptionPrompt"  // == kAXTrustedCheckOptionPrompt, which imports as a mutable global
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)

        print()
        print("  1. Toggle your terminal on in the Accessibility list.")
        print("  2. Re-run `parrot setup` — macOS only picks up the grant on a fresh process.")
        throw ExitCode(0)
    }

    /// Separate from Accessibility, and the one people miss: without it the
    /// event tap is created successfully and then never delivers an event.
    private func waitForInputMonitoring() throws {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted:
            print("✓ input monitoring already granted")
            return
        case kIOHIDAccessTypeDenied:
            print("✗ input monitoring denied")
            print("  System Settings → Privacy & Security → Input Monitoring — enable it there,")
            print("  then re-run `parrot setup`.")
            throw ExitCode(1)
        default:
            print("→ requesting input monitoring...")
            if IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) {
                print("  ✓ input monitoring granted")
                return
            }
            print()
            print("  1. Toggle your terminal on in the Input Monitoring list.")
            print("  2. Re-run `parrot setup` — macOS only picks up the grant on a fresh process.")
            throw ExitCode(0)
        }
    }

    private func waitForMicrophone() throws {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            print("✓ microphone already granted")
            return
        case .denied, .restricted:
            print("✗ microphone is denied — macOS won't re-prompt once denied.")
            print("  opening Settings → Privacy & Security → Microphone...")
            openSettings("Privacy_Microphone")
            print("  enable your terminal, then re-run `parrot setup`.")
            throw ExitCode(1)
        case .notDetermined:
            print("→ requesting microphone access...")
            if try runBlocking({ await AVCaptureDevice.requestAccess(for: .audio) }) {
                print("  ✓ microphone granted")
            } else {
                print("  ✗ microphone denied")
                throw ExitCode(1)
            }
        @unknown default:
            print("? microphone in unknown state")
        }
    }

    private func openSettings(_ pane: String) {
        let url = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = [url]
        try? task.run()
    }
}
