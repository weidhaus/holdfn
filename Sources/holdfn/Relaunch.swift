import AppKit

/// What this run settled when it started, and how to start a fresh one.
///
/// Pro is resolved once at launch (`Run.resolveSettings`). A licence that
/// activates mid-run turns it on at once (`LicenceStore.turnOnProForThisRun`);
/// a trial or licence that ends leaves it on until the restart, and the
/// windows say so.
@MainActor
enum Relaunch {
    /// Pro as this run resolved it. nil when this process is not the daemon,
    /// which has nothing to restart.
    static var launchedWithPro: Bool?

    /// What a take may do: Pro as this run started, or as a licence that
    /// activated since turned it on. Pro that ends mid-run stays on until the
    /// restart. False in a process that is not the daemon.
    static var runsPro: Bool { launchedWithPro == true }

    /// The licence now says something different from what this run is doing.
    static var proChanged: Bool {
        guard let launchedWithPro else { return false }
        return launchedWithPro != LicenceStore.allowsPro
    }

    /// The LaunchAgent runs this very executable, so the Sparkle hand-over
    /// (`Updater.handOffToAgent`) can bring HoldFn back. Asked once: it spawns
    /// `launchctl`, and the answer does not change while the app runs.
    static let agentRunsThis: Bool = {
        guard let agent = Updater.agentDescription(), let executable = Bundle.main.executablePath
        else { return false }
        return Updater.value(of: "program", in: agent) == executable
    }()

    /// Something can start HoldFn again after it quits: the LaunchAgent, or
    /// Launch Services opening the app bundle (`Updater.comeback`). Only a
    /// bare binary run from a terminal has neither.
    static var canRestart: Bool { agentRunsThis || Bundle.main.bundlePath.hasSuffix(".app") }

    /// Quit, and come back a moment later: launchd's kickstart when the
    /// LaunchAgent runs this copy, otherwise `open` of the bundle once this
    /// process has gone — the same comeback an update's relaunch books.
    /// Without either there is nobody to start it again, so this only
    /// quits; the windows say "open it again" in that case rather than
    /// offering a Restart that would not come back.
    ///
    /// False, without quitting, when the comeback could not be arranged:
    /// quitting then would leave HoldFn off with nothing to bring it back.
    @discardableResult
    static func restart() -> Bool {
        if canRestart, !Updater.scheduleComeback(agent: agentRunsThis, after: agentRunsThis ? 2 : 1, waitForInstall: false) { return false }
        // A sheet up would refuse the quit, and the comeback would wait on it.
        Updater.endSheets()
        NSApp.terminate(nil)
        return true
    }

    /// What to say when `restart` returned false.
    static let restartFailed = "HoldFn could not arrange its restart. Quit it and open it again."
}
