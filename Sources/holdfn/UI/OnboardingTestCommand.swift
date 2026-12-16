import AppKit
import ArgumentParser
import Foundation

/// Hidden debug command: open the welcome window on each screen in turn and
/// snapshot it to ~/Library/Caches/holdfn/onboarding-<screen>.png. Asks for
/// nothing and writes no settings, so the flow can be looked at on a Mac
/// where every permission is already granted.
struct OnboardingTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "onboarding-test",
        abstract: "Snapshot every screen of the welcome window (debug).",
        shouldDisplay: false
    )

    func run() throws {
        MainActor.assumeIsolated { runMain() }
    }

    // Same shape as OverlayTest: synchronous entry, main-actor body.
    @MainActor
    private func runMain() {
        let app = NSApplication.shared
        let dir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/holdfn", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let menuBar = MenuBarController(
            settings: .init(
                hotkey: Config.hotkey() ?? .default, deviceUID: nil, idleSeconds: 0,
                alwaysOn: false, modelID: ""))
        // HOLDFN_APPEARANCE=dark|light draws every screen in that appearance;
        // HOLDFN_ONBOARDING_FREE=1 draws the lessons as a run without Pro.
        let env = ProcessInfo.processInfo.environment
        let suffix = [env["HOLDFN_APPEARANCE"], env["HOLDFN_ONBOARDING_FREE"] == "1" ? "free" : nil]
            .compactMap { $0 }.map { "-" + $0 }.joined()
        let pro = env["HOLDFN_ONBOARDING_FREE"] != "1"
        switch env["HOLDFN_APPEARANCE"] {
        case "dark": app.appearance = NSAppearance(named: .darkAqua)
        case "light": app.appearance = NSAppearance(named: .aqua)
        default: break
        }
        let screens = OnboardingView.Step.allCases
        let controller = OnboardingWindowController.shared

        // Timer fires on the main run loop, so the counter is never shared.
        nonisolated(unsafe) var next = 0
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            MainActor.assumeIsolated {
                if next > 0 {
                    let path = dir.appendingPathComponent("onboarding-\(next)-\(screens[next - 1].rawValue)\(suffix).png").path
                    controller.snapshot(to: path)
                    print(path)
                }
                guard next < screens.count else { return NSApp.terminate(nil) }
                controller.show(
                    menuBar: menuBar, startHotkey: { false }, preview: screens[next], previewPro: pro, onClose: {})
                next += 1
            }
        }
        app.run()
    }
}
