import ArgumentParser
import Foundation

/// Manage holdfn's LaunchAgent so the daemon starts at login.
///
/// Logs go to ~/Library/Logs, never /tmp: /tmp is world-readable and
/// world-writable, so a predictable path there leaks whatever the daemon
/// prints and lets anyone pre-create the file as a symlink before first run.
///
/// We deliberately do NOT use SMAppService.mainApp here — that requires a full
/// .app bundle. Since holdfn ships as a single binary in /usr/local/bin, a
/// plain LaunchAgent plist is the simpler, more honest mechanism.
///
/// The agent does run out of a minimal .app wrapper, though. The embedded
/// __TEXT,__info_plist section gives AppKit and codesign our bundle id, but
/// Launch Services ignores it — `lsappinfo` reports CFBundleIdentifier=NULL for
/// a bare executable. Control Center keys menu-bar rows off the Launch Services
/// identity, so without a real bundle our status item shows up under an invented
/// name and its visibility toggle never persists.
struct Install: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Install or remove the launch-at-login LaunchAgent."
    )

    @Option(name: .long, help: "Push-to-talk key the daemon should use. One of: \(Hotkey.names).")
    var hotkey: String = Hotkey.default.name

    @Option(name: .long, help: "Microphone the daemon should use — name or uid. See `holdfn devices`.")
    var inputDevice: String?

    @Option(name: .long, help: "Seconds to keep the mic open after a take.")
    var micIdle: Double = 30

    @Flag(name: .long, help: "Keep the mic open for the whole session (recording indicator stays lit).")
    var micAlwaysOn: Bool = false

    @Flag(name: .long, help: "Register holdfn to start at login.")
    var launchAtLogin: Bool = false

    @Flag(name: .long, help: "Remove the launch-at-login agent.")
    var uninstall: Bool = false

    func run() throws {
        if launchAtLogin == uninstall {
            FileHandle.standardError.write(Data(
                "specify exactly one of --launch-at-login or --uninstall\n".utf8
            ))
            throw ExitCode(64)
        }

        if uninstall {
            try removeAgent()
        } else {
            try writeAgent()
        }
    }

    // MARK: -

    private static let label = "com.holdfn.HoldFn"
    /// Earlier installs used this label. Boot it out so the old job cannot
    /// keep a stale binary alive next to the new one.
    private static let formerLabels = ["com.digimata.parrot", "com.patronum.parrot"]

    private var plistURL: URL { agentPlist(for: Self.label) }

    private func agentPlist(for label: String) -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(label).plist")
    }

    private func writeAgent() throws {
        let binary = try resolveBinaryPath()
        let retiredOld = retireFormerAgents()
        let bundled = try installAppBundle(binary: binary)

        guard let key = Hotkey.named(hotkey) else {
            FileHandle.standardError.write(Data(
                "unknown hotkey: \(hotkey)\nchoose one of: \(Hotkey.names)\n".utf8))
            throw ExitCode(1)
        }
        // The agent gets the hotkey baked in — it is not re-read at launch, so
        // changing it means re-running install.
        // Settings go in the config file, never into the plist. Baked-in
        // arguments would mean re-running install (and remembering every flag
        // you had set) to change one of them.
        if key != .default { try Config.set("hotkey", to: key.name) }
        if let device = inputDevice {
            guard let found = AudioDevices.find(device) else {
                FileHandle.standardError.write(Data(
                    "unknown input device: \(device)\nrun `holdfn devices` to see options.\n".utf8))
                throw ExitCode(1)
            }
            // Store the uid, not the name: names are not unique and change with
            // the port a device is plugged into.
            try Config.set("input_device", to: found.uid)
        }
        if micIdle != 30 { try Config.set("mic_idle", to: micIdle) }
        if micAlwaysOn { try Config.set("mic_always_on", to: true) }

        let logs = try LoginItem.logPaths()
        let (outLog, errLog) = (logs.out, logs.err)
        let plist = LoginItem.plist(executable: bundled, outLog: outLog, errLog: errLog)

        let url = plistURL
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try PropertyListSerialization.data(
            fromPropertyList: plist,
            format: .xml,
            options: 0
        )
        try data.write(to: url, options: .atomic)

        // Best-effort bootstrap; ignore failure if already loaded.
        _ = runLaunchctl(["bootout", "gui/\(uid())", url.path])
        let result = runLaunchctl(["bootstrap", "gui/\(uid())", url.path])
        if result.status != 0 {
            FileHandle.standardError.write(Data(
                "warning: launchctl bootstrap exited \(result.status):\n\(result.stderr)\n".utf8
            ))
        }

        print("✓ launch-at-login installed")
        print("  plist:  \(url.path)")
        print("  binary: \(bundled)")
        print("  config: \(Config.path.path)")
        print("  logs:   \(outLog), \(errLog)")
        print("  hotkey: \(Config.string("hotkey") ?? Hotkey.default.name)")
        print()
        print("Settings live in the config file — edit it and restart the agent:")
        print("  launchctl kickstart -k gui/$UID/\(Self.label)")
        if retiredOld {
            print()
            print("Privacy grants follow the bundle id. Re-enable Microphone,")
            print("Accessibility, and Input Monitoring for holdfn.")
        }
    }

    private func removeAgent() throws {
        _ = retireFormerAgents()
        let url = plistURL
        if FileManager.default.fileExists(atPath: url.path) {
            _ = runLaunchctl(["bootout", "gui/\(uid())", url.path])
            try FileManager.default.removeItem(at: url)
            print("✓ launch-at-login removed")
        } else {
            print("nothing to remove (no agent at \(url.path))")
        }

        if FileManager.default.fileExists(atPath: appBundleURL.path) {
            // Only ever delete a bundle this installer owns. `holdfn.app` is a
            // plausible name for something the user put there by hand, and
            // "remove launch-at-login" must not take an unrelated app with it.
            let id = Bundle(url: appBundleURL)?.bundleIdentifier
            if id == Self.label || Self.formerLabels.contains(id ?? "") {
                try FileManager.default.removeItem(at: appBundleURL)
                print("✓ removed \(appBundleURL.path)")
            } else {
                print("left \(appBundleURL.path) alone (not ours)")
            }
        }

        // The symlink scripts/install-local.sh creates points into the bundle
        // just deleted. Say so rather than leaving a broken link on $PATH —
        // removing it needs a privilege this process does not have.
        let cli = URL(fileURLWithPath: "/usr/local/bin/holdfn")
        if let target = try? FileManager.default.destinationOfSymbolicLink(atPath: cli.path),
            target.hasPrefix(appBundleURL.path)
        {
            print("  /usr/local/bin/holdfn now dangles — remove it with:")
            print("    sudo rm /usr/local/bin/holdfn")
        }
    }

    /// Stop leftover jobs from a previous identity and delete their plists.
    /// Returns true if at least one former agent was present.
    @discardableResult
    private func retireFormerAgents() -> Bool {
        var retired = false
        for former in Self.formerLabels {
            let url = agentPlist(for: former)
            if FileManager.default.fileExists(atPath: url.path) {
                _ = runLaunchctl(["bootout", "gui/\(uid())", url.path])
                try? FileManager.default.removeItem(at: url)
                retired = true
            } else if runLaunchctl(["print", "gui/\(uid())/\(former)"]).status == 0 {
                _ = runLaunchctl(["bootout", "gui/\(uid())/\(former)"])
                retired = true
            }
        }
        return retired
    }

    // MARK: - App bundle

    private var appBundleURL: URL {
        URL(fileURLWithPath: "/Applications/holdfn.app", isDirectory: true)
    }

    /// Where the bundle used to live. /Applications is group-writable by admin
    /// users, so putting it there costs no privilege the installer did not
    /// already need for /usr/local/bin — and it is where an install dragged
    /// from a disk image would land, which is where this is headed.
    private var legacyAppBundleURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications", isDirectory: true)
            .appendingPathComponent("holdfn.app", isDirectory: true)
    }

    /// Wrap `binary` in a minimal LSUIElement .app so Launch Services (and
    /// therefore Control Center's menu-bar list) sees our real bundle id.
    /// Returns the path of the executable inside the bundle.
    ///
    /// Built in a staging directory and swapped in only once signed and
    /// verified: a half-written bundle would leave the LaunchAgent pointing at
    /// an executable that no longer starts.
    /// The certificate the installer signs the bare binary with, when present;
    /// ad-hoc otherwise.
    ///
    /// Matters because TCC matches on the whole designated requirement. Signing
    /// the wrapper ad-hoc while the binary carries a certificate produces two
    /// different requirements for the same app, so granting Accessibility or
    /// Input Monitoring to one leaves the other — the copy that actually runs —
    /// still blocked.
    func defaultSigningIdentity() -> String { signingIdentity() }

    private func signingIdentity() -> String {
        // A Developer ID first, and not merely for tidiness. The bundle
        // embeds Sparkle.framework, and the hardened runtime's library
        // validation refuses to load a framework whose Team ID differs from
        // the process's. A self-signed certificate has no Team ID at all, so
        // a bundle signed with one cannot load its own framework — dyld
        // rejects it with "different Team IDs" before main() runs.
        if let identity = Self.developerIDIdentity() { return identity }
        let found = run("/usr/bin/security", ["find-certificate", "-c", "holdfn-dev"])
        return found.status == 0 ? "holdfn-dev" : "-"
    }

    /// The first Developer ID Application identity in the keychain, if any.
    static func developerIDIdentity() -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        task.arguments = ["find-identity", "-v", "-p", "codesigning"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where line.contains("Developer ID Application") {
            // The name sits between the only pair of quotes on the line.
            guard let open = line.firstIndex(of: "\""),
                let close = line.lastIndex(of: "\""), open < close
            else { continue }
            return String(line[line.index(after: open)..<close])
        }
        return nil
    }

    /// Whether this identity can be timestamped. Ad-hoc ("-") cannot, and a
    /// self-signed development certificate should not — only a real one needs
    /// the countersignature that notarization checks for.
    static func usesTimestamp(identity: String) -> Bool {
        identity != "-" && !identity.hasSuffix("-dev")
    }

    /// Each Mach-O under `bundle` that is anything but arm64 alone, with its
    /// architectures. lipo fails on a file that is not Mach-O, which skips it;
    /// a tree where lipo recognised nothing is reported too, so a lipo that
    /// cannot run never passes the check unchecked.
    static func nonArm64Binaries(in bundle: URL) -> [String] {
        var found: [String] = []
        var machOs = 0
        let files = FileManager.default.enumerator(
            at: bundle, includingPropertiesForKeys: [.isRegularFileKey])
        while let file = files?.nextObject() as? URL {
            guard (try? file.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
            else { continue }
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
            task.arguments = ["-archs", file.path]
            let pipe = Pipe()
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            guard (try? task.run()) != nil else { continue }
            let archs = String(
                decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { continue }
            machOs += 1
            if archs != "arm64" { found.append("\(file.path): \(archs)") }
        }
        return machOs == 0 ? ["lipo found no binary in \(bundle.path)"] : found
    }

    /// Install the wrapper the LaunchAgent runs, signed for this machine.
    func installAppBundle(binary: String) throws -> String {
        let exe = appBundleURL.appendingPathComponent("Contents/MacOS/holdfn")

        // Already running from inside the bundle: nothing to copy.
        guard URL(fileURLWithPath: binary).standardizedFileURL != exe.standardizedFileURL else {
            return exe.path
        }
        try makeAppBundle(binary: binary, destination: appBundleURL, identity: signingIdentity())
        return exe.path
    }

    /// Put Sparkle.framework in Contents/Frameworks and add the rpath that
    /// finds it.
    ///
    /// The framework is taken from beside the built executable, where SwiftPM
    /// leaves it, falling back to the framework already inside the installed
    /// wrapper when this copy has none beside it.
    private func embedFrameworks(into staging: URL, identity: String) throws {
        let fm = FileManager.default
        let built = URL(fileURLWithPath: CommandLine.arguments[0])
            .resolvingSymlinksInPath()
            .deletingLastPathComponent()
        // Beside the built executable first, where SwiftPM leaves it, so a
        // bundle normally carries the framework it was built against. The
        // installed wrapper is the fallback: a copy in /usr/local/bin has no
        // framework beside it, and running `install` from there by hand is a
        // path this command documents and must keep working.
        let candidates = [
            built.appendingPathComponent("Sparkle.framework", isDirectory: true),
            appBundleURL.appendingPathComponent(
                "Contents/Frameworks/Sparkle.framework", isDirectory: true),
        ]
        guard let source = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            // Nowhere to take it from. Say so rather than producing a bundle
            // that only fails at launch.
            let where_ = "beside \(built.path) or in \(appBundleURL.path)"
            FileHandle.standardError.write(Data(
                "Sparkle.framework not found \(where_)\n".utf8))
            throw ExitCode(1)
        }

        let frameworks = staging.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let destination = frameworks.appendingPathComponent("Sparkle.framework", isDirectory: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        // Sparkle ships universal; HoldFn is Apple silicon only. `ditto
        // --arch arm64` keeps the framework's symlinks and drops the Intel
        // slice from every binary in it, Autoupdate, Updater.app and the XPC
        // services included. Before signing: thinning breaks the signatures,
        // and the loop below replaces them.
        let copied = run(
            "/usr/bin/ditto", ["--arch", "arm64", source.path, destination.path])
        if copied.status != 0 {
            FileHandle.standardError.write(Data(
                "ditto could not copy Sparkle.framework:\n\(copied.stderr)\n".utf8))
            throw ExitCode(1)
        }

        // @executable_path rather than @loader_path: the executable is what
        // moves into Contents/MacOS, and Frameworks is its sibling.
        let exe = staging.appendingPathComponent("Contents/MacOS/holdfn")
        let added = run(
            "/usr/bin/install_name_tool",
            ["-add_rpath", "@executable_path/../Frameworks", exe.path])
        if added.status != 0, !added.stderr.contains("would duplicate path") {
            FileHandle.standardError.write(Data(
                "install_name_tool failed:\n\(added.stderr)\n".utf8))
            throw ExitCode(1)
        }

        // Re-sign the framework with our identity. It arrives carrying
        // Sparkle's own signature, and under the hardened runtime a process
        // will not map a library whose Team ID differs from its own — dyld
        // refuses it with "different Team IDs" and the app dies at launch.
        //
        // Inside out, and explicitly rather than with --deep: Sparkle ships
        // helper executables of its own, and each is code that has to be
        // signed before the bundle enclosing it.
        //
        // The XPC services are discovered rather than named. A hardcoded list
        // of Updater.app and Autoupdate missed Downloader.xpc and
        // Installer.xpc entirely, and Apple rejected the notarization for it
        // — "not signed with a valid Developer ID certificate". Anything
        // Sparkle adds later is now covered without this list being edited.
        let versioned = destination.appendingPathComponent("Versions/B", isDirectory: true)
        let xpc = (try? fm.contentsOfDirectory(
            at: versioned.appendingPathComponent("XPCServices", isDirectory: true),
            includingPropertiesForKeys: nil))?
            .filter { $0.pathExtension == "xpc" } ?? []
        let nested =
            xpc + [
                versioned.appendingPathComponent("Updater.app"),
                versioned.appendingPathComponent("Autoupdate"),
                versioned,
            ]
        for item in nested where fm.fileExists(atPath: item.path) {
            try sign(item, identity: identity, label: item.lastPathComponent)
        }
    }

    /// One signing call, with the arguments every piece of this bundle needs:
    /// hardened runtime always, a timestamp only where the identity supports
    /// one.
    private func sign(_ url: URL, identity: String, label: String) throws {
        var arguments = ["--force", "--options", "runtime", "--sign", identity]
        arguments.append(Self.usesTimestamp(identity: identity) ? "--timestamp" : "--timestamp=none")
        arguments.append(url.path)
        let result = run("/usr/bin/codesign", arguments)
        guard result.status == 0 else {
            FileHandle.standardError.write(Data(
                "codesign failed for \(label):\n\(result.stderr)\n".utf8))
            throw ExitCode(1)
        }
    }

    /// Build a signed .app at `destination`.
    ///
    /// Split out of the installer so `holdfn bundle` can produce the same
    /// wrapper somewhere else, signed with a Developer ID, for a disk image.
    /// Release artifacts have to be the bundle the daemon actually runs —
    /// building a second one in a shell script is how the two drift.
    @discardableResult
    func makeAppBundle(binary: String, destination: URL, identity: String) throws -> URL {

        let fm = FileManager.default
        let staging = destination
            .deletingLastPathComponent()
            .appendingPathComponent(".holdfn.app.staging", isDirectory: true)
        if fm.fileExists(atPath: staging.path) {
            try fm.removeItem(at: staging)
        }
        try fm.createDirectory(
            at: staging.appendingPathComponent("Contents/MacOS", isDirectory: true),
            withIntermediateDirectories: true
        )
        let resources = staging.appendingPathComponent("Contents/Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        try fm.copyItem(
            at: URL(fileURLWithPath: binary),
            to: staging.appendingPathComponent("Contents/MacOS/holdfn")
        )

        // The embedded __TEXT,__info_plist section is the source of truth for
        // our identity and usage strings; the bundle plist only adds the keys
        // that are meaningless inside a bare executable.
        // Sparkle is a dynamic framework, so the executable carries an
        // @rpath reference to it. A loose binary has nothing to resolve that
        // against and dies with "Library not loaded" before main() — which is
        // exactly what shipping it without this did. Copy the framework in and
        // point the executable at it.
        try embedFrameworks(into: staging, identity: identity)

        var info = Bundle.main.infoDictionary ?? [:]
        info["CFBundleIdentifier"] = Self.label
        info["CFBundleExecutable"] = "holdfn"
        info["CFBundlePackageType"] = "APPL"
        info["LSUIElement"] = true
        // Generated from the same bird as the menu bar, so there is still no
        // resource to ship alongside the binary. Without it the .app wears the
        // blank placeholder document icon.
        if let icon = AppIcon.write(into: resources) {
            info["CFBundleIconFile"] = icon
        }

        let plist = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try plist.write(
            to: staging.appendingPathComponent("Contents/Info.plist"),
            options: .atomic
        )

        // Ad-hoc signature with an identifier-pinned designated requirement.
        // Signing the bundle signs its main executable in place, so this is
        // what gives the running process a stable code identity; the default
        // cdhash-only DR would make every reinstall look like new code and
        // drop the microphone/accessibility grants.
        // --options runtime is not optional here. Notarization rejects a
        // bundle without the hardened runtime, and this one had flags=0x0
        // while the bare binary the installer signs had 0x10000 — so the
        // .app was quietly the one artifact that could never be notarized.
        //
        // --timestamp needs Apple's timestamp authority. A self-signed
        // identity has no business contacting it and would just stall; a real
        // Developer ID needs it, because notarization requires a secure
        // timestamp.
        var arguments = [
            "--force",
            "--options", "runtime",
            "--sign", identity,
            "--identifier", Self.label,
            "--requirements", "=designated => identifier \"\(Self.label)\"",
        ]
        arguments.append(Self.usesTimestamp(identity: identity) ? "--timestamp" : "--timestamp=none")
        arguments.append(staging.path)
        let signed = run("/usr/bin/codesign", arguments)
        guard signed.status == 0 else {
            FileHandle.standardError.write(Data(
                "codesign exited \(signed.status):\n\(signed.stderr)\n".utf8
            ))
            throw ExitCode(1)
        }

        // Postconditions, because a bundle that merely parses is not enough:
        // the signature must verify and the identity must be the one we pinned.
        let verified = run("/usr/bin/codesign", ["--verify", "--strict", staging.path])
        guard verified.status == 0 else {
            FileHandle.standardError.write(Data(
                "codesign --verify failed:\n\(verified.stderr)\n".utf8
            ))
            throw ExitCode(1)
        }
        guard Bundle(url: staging)?.bundleIdentifier == Self.label else {
            FileHandle.standardError.write(Data(
                "staged bundle has no usable bundle identifier\n".utf8
            ))
            throw ExitCode(1)
        }
        // Every Mach-O must be arm64 and nothing else: one Intel slice and
        // Finder calls the app Universal and offers "Open using Rosetta".
        let notArm64 = Self.nonArm64Binaries(in: staging)
        guard notArm64.isEmpty else {
            FileHandle.standardError.write(Data(
                "expected arm64 only:\n\(notArm64.joined(separator: "\n"))\n".utf8
            ))
            throw ExitCode(1)
        }

        if fm.fileExists(atPath: destination.path) {
            // ponytail: install claims the path unconditionally; only uninstall
            // checks ownership. Guard here too if holdfn.app ever collides with
            // something a user put there deliberately.
            _ = try fm.replaceItemAt(destination, withItemAt: staging)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
        // Two bundles sharing one identifier is worse than the wrong one:
        // Launch Services resolves to whichever it indexed last, so the
        // LaunchAgent and the notification badge could disagree about which
        // copy is running.
        // Only ever remove a bundle this installer owns: `holdfn.app` under
        // ~/Applications is a plausible thing to have put there by hand.
        if fm.fileExists(atPath: legacyAppBundleURL.path),
            Bundle(url: legacyAppBundleURL)?.bundleIdentifier == Self.label
        {
            try? fm.removeItem(at: legacyAppBundleURL)
        }

        return destination
    }

    private func resolveBinaryPath() throws -> String {
        // The running binary is the one we just built. Prefer it over a leftover
        // /usr/local/bin/holdfn from an older install.
        if let running = Bundle.main.executablePath,
           FileManager.default.isExecutableFile(atPath: running) {
            return running
        }
        let argv0 = CommandLine.arguments.first ?? "holdfn"
        if argv0.hasPrefix("/"), FileManager.default.isExecutableFile(atPath: argv0) {
            return argv0
        }
        let candidate = "/usr/local/bin/holdfn"
        if FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        FileHandle.standardError.write(Data(
            "couldn't locate the holdfn binary.\n".utf8
        ))
        throw ExitCode(1)
    }

    private func uid() -> uid_t { getuid() }

    private func runLaunchctl(_ args: [String]) -> (status: Int32, stderr: String) {
        run("/bin/launchctl", args)
    }

    func run(_ path: String, _ args: [String]) -> (status: Int32, stderr: String) {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        let errPipe = Pipe()
        task.standardError = errPipe
        task.standardOutput = FileHandle.nullDevice
        do {
            try task.run()
        } catch {
            return (-1, "\(error)")
        }
        // Read before waiting: a chatty child can fill the pipe buffer and
        // deadlock against waitUntilExit().
        let err = String(
            data: errPipe.fileHandleForReading.readDataToEndOfFile(),
            encoding: .utf8
        ) ?? ""
        task.waitUntilExit()
        return (task.terminationStatus, err)
    }
}
