import Foundation

/// The launch-at-login LaunchAgent, as a thing that can be switched on and off.
///
/// Extracted so the menu-bar toggle and `holdfn install` write byte-identical
/// plists — the toggle existing only as a CLI flag meant a user who installed
/// by dragging the app out of a disk image had no way to reach it at all.
///
/// Enabling deliberately does NOT bootstrap, and disabling does NOT boot out.
/// Both would act on the running process: bootstrapping from a Finder-launched
/// copy starts a second one beside it, and booting out kills the very app whose
/// menu the user just clicked. Writing the plist is what "open at login" means,
/// and it is all this does. `install --launch-at-login` still loads it
/// immediately, because there the daemon is the thing being installed.
enum LoginItem {
    static let label = "com.holdfn.HoldFn"

    static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    /// The agent definition. Shared with `install` so there is one source of
    /// truth for what the daemon is launched with.
    static func plist(executable: String, outLog: String, errLog: String) -> [String: Any] {
        [
            "Label": label,
            "ProgramArguments": [executable, "run", "--skip-doctor"],
            "RunAtLoad": true,
            "KeepAlive": ["SuccessfulExit": false] as [String: Any],
            "ProcessType": "Interactive",
            "StandardOutPath": outLog,
            "StandardErrorPath": errLog,
        ]
    }

    static func logPaths() throws -> (out: String, err: String) {
        let dir = logFolder
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (
            dir.appendingPathComponent("holdfn.out.log").path,
            dir.appendingPathComponent("holdfn.err.log").path
        )
    }

    /// How big the agent's logs get before a launch trims them.
    static let logCap = 2_000_000

    /// At launch: each of the agent's logs past `logCap` is copied whole to
    /// `<name>.1`, over the copy there before, and emptied in place. Not
    /// renamed: launchd holds it open, and would write on into the `.1`.
    /// Emptying is safe for this process's own output only when it appends,
    /// so stdout and stderr are set to append first; without that the next
    /// line lands at the old length, past a hole of the old size. Returns
    /// the logs trimmed. Parrot's old logs are not HoldFn's to trim
    /// (`Uninstall`).
    @discardableResult
    static func trimLogs(in folder: URL = logFolder, cap: Int = logCap) -> [String] {
        for fd in [STDOUT_FILENO, STDERR_FILENO] {
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0, flags & O_APPEND == 0 { _ = fcntl(fd, F_SETFL, flags | O_APPEND) }
        }
        let fm = FileManager.default
        return ["holdfn.err.log", "holdfn.out.log"].filter { name in
            let log = folder.appendingPathComponent(name)
            guard ((try? fm.attributesOfItem(atPath: log.path))?[.size] as? Int ?? 0) > cap else { return false }
            let older = folder.appendingPathComponent(name + ".1")
            try? fm.removeItem(at: older)
            guard (try? fm.copyItem(at: log, to: older)) != nil, truncate(log.path, 0) == 0 else { return false }
            logStamped("\(name) was past \(cap / 1_000_000) MB: kept as \(older.lastPathComponent), started again")
            return true
        }
    }

    static var logFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs", isDirectory: true)
    }

    static func write(executable: String) throws {
        let logs = try logPaths()
        let url = plistURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist(executable: executable, outLog: logs.out, errLog: logs.err),
            format: .xml,
            options: 0)
        try data.write(to: url, options: .atomic)
    }

    /// What the launch's look at the plist found (`repair`).
    enum Repair: Equatable {
        /// No plist, or it opens this copy.
        case fine
        /// It opened HoldFn where it was before the app moved, and opens
        /// this copy now.
        case repaired(from: String)
        /// It opens another copy: one still there, or this one may not take
        /// it over — in its disk image, translocated or a bare binary — or
        /// the plist could not be written.
        case elsewhere(String)
    }

    /// This launch's `repair`, for Settings.
    @MainActor static var atLaunch = Repair.fine

    /// Settings › Startup's note when the launch found the plist naming
    /// another copy, or nil.
    @MainActor static var startupNote: String? {
        switch atLaunch {
        case .fine: return nil
        case .repaired(let old):
            return "HoldFn was moved since this was turned on. It now opens from \(Bundle.main.bundlePath) at login, not \(old)."
        case .elsewhere(let other):
            return "At login this opens the copy of HoldFn at \(other), not this one."
        }
    }

    /// At launch: the plist names an executable that is not this one and
    /// is gone — the app was moved or renamed since, and launchd cannot
    /// start it at login while the switch still shows on — so it is pointed
    /// at this one, its other settings kept, and logged. One still there is
    /// another copy, whose login a second copy run from elsewhere does not
    /// take over. Only from a real install (`installed`): an app bundle not
    /// in its disk image or translocated (`AppLocation`), which would point
    /// it at something gone by the next login. A plist that does not read
    /// is left alone: launchd cannot load it either.
    static func repair(at url: URL = plistURL, executable: String?, installed: Bool) -> Repair {
        guard let executable, let data = try? Data(contentsOf: url),
            var plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
            var arguments = plist["ProgramArguments"] as? [String], let named = arguments.first,
            !samePath(named, executable)
        else { return .fine }
        guard !FileManager.default.isExecutableFile(atPath: named) else { return .elsewhere(named) }
        arguments[0] = executable
        plist["ProgramArguments"] = arguments
        guard installed, let out = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0),
            (try? out.write(to: url, options: .atomic)) != nil
        else { return .elsewhere(named) }
        logStamped("open at login named \(named), which is not this copy — it opens \(executable) now")
        return .repaired(from: named)
    }

    /// After a `repair`: launchd still holds the definition it loaded at
    /// login, which opens the copy that is gone, until the next login — a
    /// crash in between brought nothing back (holdfn#81). So the job is
    /// booted out and bootstrapped from the repaired plist. Only when it is
    /// loaded (`agent`, `launchctl print`) and runs nothing: its executable
    /// is gone, and a copy still running would have stopped this one before
    /// it got here, so the bootout stops no HoldFn. The bootstrap's start
    /// (`RunAtLoad`) finds this copy running and leaves without a window
    /// (`Reopen.signals`), as at login beside a copy opened by hand. Once
    /// more if the bootstrap fails, in case the bootout was still under way.
    /// `launchctl` runs one command and gives its status. Returns what ran.
    @discardableResult
    static func reload(
        at url: URL = plistURL, agent: String?, uid: uid_t = getuid(), pause: () -> Void = { usleep(500_000) },
        launchctl: ([String]) -> Int32
    ) -> [[String]] {
        guard let agent, Updater.value(of: "pid", in: agent) == nil else { return [] }
        let commands = [["bootout", "gui/\(uid)/\(label)"], ["bootstrap", "gui/\(uid)", url.path]]
        var ran = [commands[0]]
        _ = launchctl(commands[0])
        ran.append(commands[1])
        if launchctl(commands[1]) != 0 {
            pause()
            ran.append(commands[1])
            let status = launchctl(commands[1])
            if status != 0 { logStamped("open at login: launchctl bootstrap exited \(status); it opens this copy from the next login") }
        }
        return ran
    }

    /// One file: after symlinks, and without case on a volume that ignores
    /// it, as APFS does by default — /Applications/holdfn.app is HoldFn.app.
    static func samePath(_ named: String, _ executable: String) -> Bool {
        let (a, b) = (URL(fileURLWithPath: named).resolvingSymlinksInPath(), URL(fileURLWithPath: executable).resolvingSymlinksInPath())
        guard a.path != b.path else { return true }
        let caseSensitive = (try? b.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
            .volumeSupportsCaseSensitiveNames ?? true
        return !caseSensitive && a.path.lowercased() == b.path.lowercased()
    }

    /// Switch it on or off. One implementation, because the menu bar and the
    /// hub window both offer this and a toggle that disagrees with itself is
    /// worse than one that does not exist.
    ///
    /// Never for a copy running from its disk image (`AppLocation`): the
    /// path written would be gone by the next login.
    static func set(enabled: Bool) throws {
        if enabled {
            guard !AppLocation.isTemporary else { throw MoveFirst() }
            guard let executable = Bundle.main.executablePath else {
                throw CocoaError(.fileNoSuchFile)
            }
            try write(executable: executable)
        } else {
            try remove()
        }
    }

    struct MoveFirst: LocalizedError {
        var errorDescription: String? { "Move HoldFn to Applications first, then turn this on." }
    }

    static func remove() throws {
        let url = plistURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try FileManager.default.removeItem(at: url)
    }
}
