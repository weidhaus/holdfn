import AppKit

/// What this run settled when it started, and how to start a fresh one.
///
/// Pro is resolved once at launch (`Run.resolveSettings`), so a licence
/// activated, or a trial that ends, while HoldFn runs changes what the hub
/// shows but not what a take does. The windows say so, and offer the restart.
@MainActor
enum Relaunch {
    /// Pro as this run resolved it. nil when this process is not the daemon,
    /// which has nothing to restart.
    static var launchedWithPro: Bool?

    /// What a take may do: Pro as this run started. A licence that arrives
    /// or ends mid-run applies from the restart, all of it at once. False
    /// in a process that is not the daemon.
    static var runsPro: Bool { launchedWithPro == true }

    /// The licence now says something different from what this run is doing.
    static var proChanged: Bool {
        guard let launchedWithPro else { return false }
        return launchedWithPro != LicenceStore.allowsPro
    }

    /// The LaunchAgent runs this very executable, so the Sparkle hand-over
    /// (`Updater.handOffToAgent`) can bring HoldFn back. Asked once: it spawns
    /// `launchctl`, and the answer does not change while the app runs.
    static let canRestart: Bool = {
        guard let agent = Updater.agentDescription(), let executable = Bundle.main.executablePath
        else { return false }
        return Updater.value(of: "program", in: agent) == executable
    }()

    /// Quit, and let launchd start HoldFn again two seconds later — the same
    /// hand-over an update's relaunch uses. Without the agent there is nobody
    /// to start it again, so this only quits; the windows say "open it again"
    /// in that case rather than offering a Restart that would not come back.
    ///
    /// False, without quitting, when the hand-over could not be arranged:
    /// quitting then would leave HoldFn off with nothing to bring it back.
    @discardableResult
    static func restart() -> Bool {
        if canRestart, !Updater.handOffToAgent() { return false }
        NSApp.terminate(nil)
        return true
    }

    /// What to say when `restart` returned false.
    static let restartFailed = "HoldFn could not arrange its restart. Quit it and open it again."
}
