import AppKit
import Foundation
import Sparkle

/// Self-updating, for an app launchd owns.
///
/// Sparkle does the ordinary thing: replaces the bundle, quits this process
/// and relaunches the app through Launch Services. That relaunched copy is not
/// the job launchd supervises, so at startup it hands itself back to the
/// LaunchAgent (`shouldHandOff` / `handOffToAgent`, called from `Run`).
///
/// Do not implement `updaterShouldRelaunchApplication` to return false. Sparkle
/// 2 does not read that as "install, and leave the relaunch to me": it cancels
/// the installation (SPUInstallerDriver `mayUpdateAndRestart`), so "Install and
/// Relaunch" did nothing at all while launchd ran the app. The selftest checks
/// the method stays unimplemented.
@MainActor
final class Updater: NSObject, SPUUpdaterDelegate {
    static let shared = Updater()

    private var controller: SPUStandardUpdaterController?

    /// Start checking. Safe to call once, at launch.
    ///
    /// startingUpdater is deferred to the run loop for the same reason the
    /// notification request is: this runs before NSApplication.run(), and
    /// Sparkle wants a live app.
    func start() {
        guard controller == nil else { return }
        DispatchQueue.main.async { [self] in
            controller = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        }
    }

    /// Menu action. Sparkle shows its own window from here.
    func checkForUpdates() {
        guard let controller else {
            FileHandle.standardError.write(Data(
                "updates unavailable — the updater did not start\n".utf8))
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }

    var canCheck: Bool { controller != nil }

    /// Called with the new version when a check finds one. The daily check was
    /// already running; nothing told anyone about it. Sparkle's own prompt is
    /// suppressed entirely once "automatically install" is ticked, and these
    /// apps are LSUIElement with no window, so an update could sit staged
    /// indefinitely with no sign of it anywhere.
    var onUpdateFound: ((String) -> Void)?

    /// The same version arrives on every check until it is installed. Announce
    /// it once rather than nagging daily.
    private var announced: String?

    private func announce(_ version: String) {
        guard announced != version else { return }
        announced = version
        onUpdateFound?(version)
    }


    // MARK: - SPUUpdaterDelegate

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in Updater.shared.announce(version) }
    }

    /// A take is under way, from key-down until its text has landed. Set by
    /// `Run` once the session exists.
    var isBusy: () -> Bool = { false }

    /// Ends whatever take is still running, its words copied rather than
    /// lost. Set by `Run` once the session exists.
    var interruptTake: () -> Void = {}

    /// The longest an update's relaunch waits for a take to end by itself.
    nonisolated static let longestWait: TimeInterval = 30
    /// After that the take is interrupted, and this long is left for its
    /// words to be transcribed and copied before the relaunch goes anyway.
    nonisolated static let copyWait: TimeInterval = 15

    /// Whether the relaunch may go now, `waited` seconds after it first
    /// asked. Pure.
    nonisolated static func relaunchMayGo(busy: Bool, waited: TimeInterval) -> Bool {
        !busy || waited >= longestWait
    }

    /// "Install and Relaunch" in the middle of a take quit HoldFn under it,
    /// and the take was lost. The relaunch waits until the take has landed —
    /// `longestWait` at most, so a take that never ends cannot hold an
    /// update back. A take still running then (a long hands-free one) is
    /// interrupted, so its words are copied, not lost, and the relaunch
    /// waits up to `copyWait` more for that. Not called at all when the app
    /// will not relaunch.
    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard isBusy() else { return false }
        logStamped("update: the relaunch waits for the take in flight")
        nonisolated(unsafe) let install = installHandler
        let asked = Date()
        Task { @MainActor [weak self] in
            while !Self.relaunchMayGo(busy: self?.isBusy() ?? false, waited: Date().timeIntervalSince(asked)) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            if self?.isBusy() ?? false {
                logStamped("update: the take is still going after \(Int(Self.longestWait))s — copying it, then relaunching")
                self?.interruptTake()
                let cut = Date()
                while self?.isBusy() ?? false, Date().timeIntervalSince(cut) < Self.copyWait {
                    try? await Task.sleep(for: .milliseconds(250))
                }
            }
            install()
        }
        return true
    }

    /// Sparkle's installer quits the app with a quit Apple event, and AppKit
    /// refuses that while any window has a sheet up ("App termination blocked
    /// by modal sheet"). Meetfacts has Check for Updates inside its Settings
    /// sheet, so Install and Relaunch waited there until the window was
    /// closed. Sparkle calls this just before it asks for the quit.
    ///
    /// It also books the LaunchAgent to start in a minute. When the install
    /// fails (seen: the installer refused moving the old app, "Permission
    /// denied"), Sparkle relaunches nothing and launchd does not restart a
    /// clean exit, so the app was simply gone. After a good install the
    /// relaunched copy's own hand-off replaces this job (same label) first.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        for window in NSApp.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        if Self.agentDescription() != nil { Self.handOffToAgent(after: 60) }
    }

    // MARK: - Handing over to launchd

    /// `launchctl print` for our LaunchAgent, or nil when it is not loaded.
    nonisolated static func agentDescription() -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = ["print", "gui/\(getuid())/\(LoginItem.label)"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    /// The first `key = value` line of `launchctl print` output.
    nonisolated static func value(of key: String, in output: String) -> String? {
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("\(key) = ") { return String(trimmed.dropFirst(key.count + 3)) }
        }
        return nil
    }

    /// Should this process give way to the LaunchAgent?
    ///
    /// Yes when the agent is loaded, is not this process, and runs this very
    /// executable: that is Sparkle's relaunch after an update, or the app
    /// opened from Finder. No agent (a drag install), a build run from a
    /// checkout, or a copy somewhere else keeps running as it is.
    nonisolated static func shouldHandOff(agent: String?, pid: Int32, executable: String?) -> Bool {
        guard let agent, let executable else { return false }
        return value(of: "pid", in: agent) != String(pid)
            && value(of: "program", in: agent) == executable
    }

    /// Start the LaunchAgent in this process's place. The caller exits next —
    /// only if this returns true, because false means nothing will start it.
    ///
    /// The kickstart runs from a launchd job of its own, two seconds later:
    /// started at once, the agent's copy could still find this one in
    /// `otherRunningInstance` and quit, leaving nothing running; and a plain
    /// child would not outlive us. `-k`, because the agent's own process may
    /// still be on its way out when it fires — a plain kickstart of a running
    /// job does nothing — and because a clean exit is not one launchd restarts
    /// by itself (`KeepAlive` is `SuccessfulExit: false`). The job removes
    /// itself once the kickstart has gone out (submitted jobs are kept alive
    /// until removed).
    @discardableResult
    static func handOffToAgent(after seconds: Int = 2) -> Bool {
        let job = "\(LoginItem.label).relaunch"
        let start = "sleep \(seconds); /bin/launchctl kickstart -k gui/\(getuid())/\(LoginItem.label); /bin/launchctl remove \(job)"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [
            "-c",
            "/bin/launchctl remove \(job) 2>/dev/null; /bin/launchctl submit -l \(job) -- /bin/sh -c '\(start)'",
        ]
        do {
            try task.run()
        } catch {
            logStamped("hand-over to the LaunchAgent failed: \(error)")
            return false
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            logStamped("hand-over to the LaunchAgent failed: launchctl submit exited \(task.terminationStatus)")
            return false
        }
        return true
    }
}
