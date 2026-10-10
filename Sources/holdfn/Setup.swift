import ApplicationServices
import ArgumentParser
import AVFoundation
import IOKit.hid
import Foundation

/// First-run guide. Deliberately does not ask for anything.
///
/// macOS attributes a permission — and a permission *check* — to the process
/// that made the call. A binary run from a terminal is attributed to the
/// terminal, so asking here put Accessibility, Input Monitoring and Microphone
/// on iTerm. The daemon, which is what actually listens for the hotkey, was
/// left blocked while the Settings panes showed everything switched on. That
/// is the shape of every permission problem holdfn has had.
///
/// The daemon already asks for itself: `HotkeyMonitor.start` requests
/// Accessibility and Input Monitoring, and opening the mic requests Microphone
/// — all as holdfn.app, which is the identity that needs them. So this command
/// reports and directs, and leaves the asking to the app.
struct Setup: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Explain first-run permissions and show who currently holds them."
    )

    func run() throws {
        print("holdfn setup")
        print("============")
        print()
        print("holdfn needs three permissions:")
        print("  1. Accessibility — to detect the hotkey globally and inject text at the cursor.")
        print("  2. Input Monitoring — to actually receive those key events.")
        print("  3. Microphone — to record audio while you hold the key.")
        print()
        print("They belong to holdfn.app, not to this terminal.")
        print()
        print("macOS attributes a permission to the process that asks. Asking from here would")
        print("attach all three to \(Responsible.describe()), and the background agent — which is what")
        print("listens for the hotkey — would stay blocked while the Settings panes showed")
        print("everything switched on. So holdfn asks for itself instead:")
        print()
        print("  1. holdfn install --launch-at-login")
        print("  2. Approve the prompts holdfn.app raises.")
        print("  3. Anything still missing appears in the menu bar with a link to the pane.")
        print()
        report()
    }

    // MARK: -

    /// Read-only, and labelled: these calls report the *caller's* grants, so
    /// from a terminal they describe the terminal. Printing them without saying
    /// whose they are is how "doctor says fine, daemon says blocked" happens.
    private func report() {
        print("current grants for \(Responsible.describe()) — holdfn.app has its own, which may differ:")
        print()
        print("  accessibility:    \(AXIsProcessTrusted() ? "granted" : "not granted")")
        print("  input monitoring: \(inputMonitoring())")
        print("  microphone:       \(microphone())")
    }

    private func inputMonitoring() -> String {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return "granted"
        case kIOHIDAccessTypeDenied: return "denied"
        default: return "not determined"
        }
    }

    private func microphone() -> String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "granted"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not determined"
        @unknown default: return "unknown"
        }
    }
}
