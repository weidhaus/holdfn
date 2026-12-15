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
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { Updater.shared.quitting() } }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { _ in MainActor.assumeIsolated { Updater.shared.poweringOff = true } }
        NotificationCenter.default.addObserver(forName: .takeStageChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Updater.shared.lastTake = Date() }
        }
        noteFailedInstall(runningBuild: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0")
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

    /// Sparkle's own two switches, which it keeps in HoldFn's defaults.
    /// Off, and changing nothing, while the updater is not running.
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    var automaticallyInstalls: Bool {
        get { controller?.updater.automaticallyDownloadsUpdates ?? false }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    /// Called with the new version when a check finds one, once a launch:
    /// the menu row. The daily check was already running; nothing told anyone
    /// about it. Sparkle's own prompt is suppressed entirely once
    /// "automatically install" is ticked, and these apps are LSUIElement with
    /// no window, so an update could sit staged indefinitely with no sign of
    /// it anywhere.
    var onUpdateFound: ((String) -> Void)?

    /// Called once per version, ever: the notification. Remembered only in
    /// memory, it was said again at every launch until the update went in.
    var onUpdateNews: ((String) -> Void)?

    /// Where "once per version" is kept, across launches.
    lazy var ledger = AlertLedger.shared

    /// The same version arrives on every check until it is installed.
    private var announced: String?

    func found(_ version: String) {
        guard announced != version else { return }
        announced = version
        onUpdateFound?(version)
        let key = "update.available \(version)"
        guard ledger.last(key) == nil else { return }
        ledger.record(key, at: Date())
        onUpdateNews?(version)
    }

    /// The last copy's install of a version did not go in (`UpdateAttempt.verdict`):
    /// kept for good, so its notice is said once and no idle install
    /// (`installIfIdle`) tries that version again. A managed Mac's endpoint
    /// security refuses every one the same way (EACCES).
    func noteFailedInstall(runningBuild: String, now: Date = Date(), at url: URL = UpdateAttempt.url) {
        guard let attempt = UpdateAttempt.read(at: url),
            [.announce, .show].contains(UpdateAttempt.verdict(attempt, runningBuild: runningBuild, now: now))
        else { return }
        ledger.record("update.failed \(attempt.build)", at: now)
    }


    // MARK: - SPUUpdaterDelegate

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in Updater.shared.found(version) }
    }

    /// Sparkle quits HoldFn before its installer runs, so an installer that
    /// fails (seen: an endpoint-security tool refused moving the bundle)
    /// tells nobody, and the same update is offered again as if new. What
    /// was about to be installed is written down here for the copy that
    /// starts next to compare itself with (`UpdateAttempt.verdict`).
    ///
    /// Only for an install HoldFn is alive for: Install and Relaunch, and
    /// the idle install (`installIfIdle`). An update installed on quit goes
    /// in as HoldFn quits, and nothing is called then (`willInstallUpdateOnQuit`).
    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        installsOnQuit = nil
        installNow = nil
        attempt(item).write()
    }

    /// The update Sparkle installs once HoldFn has quit, downloaded and
    /// prepared by the automatic check. Written down as HoldFn quits
    /// (`quitting`), for the next copy to compare itself with, as
    /// `willInstallUpdate` writes down an install it is told about.
    var installsOnQuit: UpdateAttempt?

    /// Sparkle calls this only with automatic install on. True: HoldFn
    /// installs it once the Mac is idle (`installIfIdle`, every minute). A
    /// Mac up for a month ran the old build for the month, waiting on a quit.
    /// False — a version tried already — Sparkle installs it on quit, as it
    /// would without this, and its update cycles carry on.
    func updater(
        _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        guard stage(attempt(item), install: immediateInstallHandler) else { return false }
        if idleTimer == nil {
            idleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.installIfIdle() }
            }
            idleTimer?.tolerance = 10
        }
        return true
    }

    /// A skipped update is not installed on quit.
    func updater(
        _ updater: SPUUpdater, userDidMake choice: SPUUserUpdateChoice, forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        if choice == .skip {
            installsOnQuit = nil
            installNow = nil
        }
    }

    // MARK: - Installing while the Mac is idle

    /// Sparkle's go-ahead for the update staged in `installsOnQuit`.
    private var installNow: (() -> Void)?
    private var idleTimer: Timer?
    /// The last take's last stage, or launch: a launch is no time to install.
    var lastTake = Date()

    nonisolated static let idleAfter: TimeInterval = 10 * 60
    /// No keyboard, mouse or trackpad for this long, as well, with the
    /// screen unlocked: someone reading is not someone away.
    nonisolated static let inputIdleAfter: TimeInterval = 5 * 60

    /// Idle: no take under way and no window of HoldFn's open — the install
    /// quits it, and Settings' unsaved vocabulary, an Uninstall sheet, the
    /// welcome window or Sparkle's own go with it — and the screen locked,
    /// or no take for `idleAfter` and no input for `inputIdleAfter`. Pure.
    nonisolated static func isIdle(
        busy: Bool, windowOpen: Bool, locked: Bool, sinceTake: TimeInterval, sinceInput: TimeInterval
    ) -> Bool {
        !busy && !windowOpen && (locked || (sinceTake >= idleAfter && sinceInput >= inputIdleAfter))
    }

    /// A window with a title bar is on screen: Settings, the welcome window,
    /// Mic Check, Sparkle's. Not the menu bar's item nor the pill, which
    /// have none.
    static func windowOpen() -> Bool {
        NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.titled) }
    }

    /// Seconds since the last keyboard, mouse or trackpad event in this
    /// session. Read only, not a tap.
    nonisolated static func sinceInput() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    /// Whether HoldFn installs `attempt` itself, through `install`, once the
    /// Mac is idle. Once per version: one tried, or one the last copy failed
    /// to install, is left for the quit.
    func stage(_ attempt: UpdateAttempt, install: @escaping () -> Void) -> Bool {
        installsOnQuit = attempt
        guard ledger.last("update.tried \(attempt.build)") == nil, ledger.last("update.failed \(attempt.build)") == nil
        else { return false }
        installNow = install
        return true
    }

    /// The staged update goes in now if the Mac is idle. Sparkle quits and
    /// relaunches HoldFn (`updaterWillRelaunchApplication`), the take-waiting
    /// relaunch included; a refused install brings this build back, which
    /// says so once (`UpdateAttempt`) and does not try again.
    func installIfIdle(
        now: Date = Date(), locked: Bool = Updater.screenLocked(), windowOpen: Bool = Updater.windowOpen(),
        sinceInput: TimeInterval = Updater.sinceInput()
    ) {
        guard let install = installNow, let attempt = installsOnQuit,
            Self.isIdle(
                busy: isBusy(), windowOpen: windowOpen, locked: locked, sinceTake: now.timeIntervalSince(lastTake),
                sinceInput: sinceInput)
        else { return }
        installNow = nil
        idleTimer?.invalidate()
        idleTimer = nil
        ledger.record("update.tried \(attempt.build)", at: now)
        logStamped("update: installing \(attempt.version) while the Mac is idle")
        install()
    }

    nonisolated static func screenLocked() -> Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true
    }

    /// The Mac is logging out, restarting or shutting down: willPowerOff
    /// came in the last `powerOffLapse` seconds. Another app can cancel a
    /// logout, and nothing says so; after that a quit is an ordinary one.
    /// ponytail: a logout held past a minute by another app's dialog
    /// quits HoldFn as an ordinary quit; check the quit Apple event's
    /// reason if that is ever seen.
    var poweringOff: Bool {
        get { poweredOffAt.map { ProcessInfo.processInfo.systemUptime - $0 < Self.powerOffLapse } ?? false }
        set { poweredOffAt = newValue ? ProcessInfo.processInfo.systemUptime : nil }
    }

    /// When willPowerOff came, on the uptime clock.
    var poweredOffAt: TimeInterval?

    nonisolated static let powerOffLapse: TimeInterval = 60

    /// HoldFn is booked to come back after this quit (`scheduleComeback`):
    /// a restart, or an update's relaunch.
    var comebackBooked = false

    /// HoldFn is quitting with an update to install: dated now, as the
    /// install begins. Not after Uninstall. Nor as the Mac logs out or shuts
    /// down, or when HoldFn is booked to come back: the installer may not
    /// get its turn before the next copy starts, and that copy would say an
    /// install failed that never ran. The update is offered again either way.
    func quitting(now: Date = Date(), to url: URL = UpdateAttempt.url) {
        guard var attempt = installsOnQuit, !Uninstall.done, !poweringOff, !comebackBooked else { return }
        attempt.at = now
        attempt.write(to: url)
    }

    private func attempt(_ item: SUAppcastItem) -> UpdateAttempt {
        attempt(version: item.displayVersionString, build: item.versionString, download: item.fileURL)
    }

    /// Dated now. A version whose failure was said already is said again
    /// only by its menu row.
    func attempt(version: String, build: String, download: URL?, at date: Date = Date()) -> UpdateAttempt {
        var attempt = UpdateAttempt(version: version, build: build, download: download, at: date)
        attempt.announced = ledger.last("update.failed \(build)") != nil
        return attempt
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
    /// It also books HoldFn to come back once the installer is done
    /// (`comeback`). When the install fails (seen: the installer refused
    /// moving the old app, "Permission denied"), Sparkle relaunches nothing
    /// and launchd does not restart a clean exit, so the app was simply
    /// gone. With the LaunchAgent the job kickstarts it, and after a good
    /// install the relaunched copy's own hand-off replaces this job (same
    /// label) first. Without one — every install dragged from the disk
    /// image — the job opens the bundle again, and the relaunched copy
    /// removes it as it starts (`cancelComeback`): opened over a running
    /// copy, it would bring up Settings. A new build in the bundle is an
    /// install that worked, which Sparkle relaunches itself: the job then
    /// starts nothing, rather than race it (`waitForInstall`).
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        Self.endSheets()
        Self.scheduleComeback(agent: Self.agentDescription() != nil, after: 2, waitForInstall: true)
    }

    /// AppKit will not quit while a window has a sheet up.
    static func endSheets() {
        for window in NSApp.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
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
        scheduleComeback(agent: true, after: seconds, waitForInstall: false)
    }

    /// The launchd job that brings HoldFn back once this process is gone.
    nonisolated static let comebackJob = "\(LoginItem.label).relaunch"

    /// How long, in seconds, the job waits for this process to go.
    nonisolated static let comebackWait = 30

    /// How long, counted with `comebackWait` from the end of the first
    /// sleep, the job waits for an install to be done: a build other than
    /// this one in the bundle, or Sparkle's installer gone — finished, or
    /// refused, as a managed Mac's endpoint security refuses it. Nothing is
    /// started while the bundle is being swapped.
    nonisolated static let comebackInstallLimit = 60

    /// True while Sparkle's installer for this app runs. Sparkle 2 starts it
    /// as `Autoupdate <host bundle id> <home> <user>`, so the bundle id tells
    /// HoldFn's installer from Meetfacts' (a bare `pgrep -x Autoupdate` saw
    /// both). The bracket keeps the pattern from matching the comeback
    /// job's own `sh -c`, whose arguments hold this very text.
    nonisolated static let installerRunning = installerRunning(for: LoginItem.label)

    /// `installerRunning` for the app with bundle id `id`. Pure.
    nonisolated static func installerRunning(for id: String) -> String {
        "/usr/bin/pgrep -f '[A]utoupdate \(id.replacingOccurrences(of: ".", with: #"\."#)) '"
    }

    /// What that job runs, `seconds` from now. Once process `pid` has exited
    /// — within `comebackWait` seconds, or never, and then nothing is
    /// started: it did not quit after all — a kickstart of the LaunchAgent
    /// when there is one (`-k`, see `handOffToAgent`), else `open -g` of
    /// `bundle` — Launch Services' own start, as Finder's would be, kept in
    /// the background. Then it removes itself.
    ///
    /// `waitForInstall`, for an update Sparkle relaunches, waits three
    /// seconds more, then for the install to be done. The bundle holding a
    /// build other than `build` is one that worked, and Sparkle's relaunch
    /// brings HoldFn back, so nothing is started: two starts at once, and
    /// the one that lost asked the other for its window. No `Autoupdate`
    /// process of HoldFn's left (seen twice, a second apart) with the build unchanged
    /// is one that was refused, or `comebackInstallLimit` up: then it
    /// starts HoldFn. A refused install left the menu bar empty for a fixed
    /// minute; now it is a few seconds. A restart and a hand-off have no
    /// installer to wait for, and start it once this copy has gone.
    ///
    /// The pid, the path and the build are the script's arguments, so none
    /// is ever parsed as shell. Pure.
    nonisolated static func comeback(
        agent: Bool, after seconds: Int, waitForInstall: Bool, uid: uid_t, pid: Int32, bundle: String, build: String
    ) -> [String] {
        let start = agent ? "/bin/launchctl kickstart -k gui/\(uid)/\(LoginItem.label)" : #"/usr/bin/open -g "$2""#
        let installer = "\(installerRunning) >/dev/null"
        let quit = #"i=0; while /bin/kill -0 "$1" 2>/dev/null && [ "$i" -lt \#(comebackWait) ]; do /bin/sleep 1; i=$((i+1)); done; "#
        let install = !waitForInstall ? ""
            : #"/bin/sleep 3; new=; gone=0; while [ "$i" -lt \#(comebackInstallLimit) ]; do "#
            + #"v=$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$2/Contents/Info.plist" 2>/dev/null) || v=; "#
            + #"[ -n "$v" ] && [ "$v" != "$3" ] && { new=1; break; }; "#
            + "if \(installer); then gone=0; else gone=$((gone+1)); [ \"$gone\" -ge 2 ] && break; fi; "
            + #"/bin/sleep 1; i=$((i+1)); done; [ -n "$new" ] || "#
        let script = "/bin/sleep \(seconds); \(quit)"
            + #"/bin/kill -0 "$1" 2>/dev/null || { "# + "\(install)\(start); }; /bin/launchctl remove \(comebackJob)"
        return ["/bin/sh", "-c", script, "sh", String(pid), bundle, build]
    }

    /// Book the comeback. False when it could not be: no LaunchAgent and no
    /// app bundle to open (a bare binary), or launchctl refused.
    @discardableResult
    static func scheduleComeback(agent: Bool, after seconds: Int, waitForInstall: Bool) -> Bool {
        let bundle = Bundle.main.bundlePath
        guard agent || bundle.hasSuffix(".app") else { return false }
        _ = launchctl(["remove", comebackJob])
        let status = launchctl(
            ["submit", "-l", comebackJob, "--"]
                + comeback(
                    agent: agent, after: seconds, waitForInstall: waitForInstall, uid: getuid(), pid: getpid(), bundle: bundle,
                    build: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
        guard status == 0 else {
            logStamped("could not book HoldFn's comeback: launchctl submit exited \(status)")
            return false
        }
        shared.comebackBooked = true
        return true
    }

    /// This copy is the comeback, or Sparkle's relaunch got here first: the
    /// job that would open HoldFn again is not needed. Only without the
    /// LaunchAgent; with it, the hand-off's job is the one that started us
    /// and removes itself.
    static func cancelComeback() {
        _ = launchctl(["remove", comebackJob])
    }

    private static func launchctl(_ arguments: [String]) -> Int32 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = arguments
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            logStamped("launchctl \(arguments.first ?? "") failed: \(error)")
            return -1
        }
        task.waitUntilExit()
        return task.terminationStatus
    }
}
