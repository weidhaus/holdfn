import ArgumentParser
import CryptoKit
import Foundation
import Security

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

    @Option(name: .long, help: "Microphone the daemon should use, by name or uid. See `holdfn devices`.")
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
    ///
    /// `sign` is what codesign gets (a SHA-1 for a Developer ID), `name` is
    /// what a person reads.
    func defaultSigningIdentity() throws -> (sign: String, name: String) {
        try signingIdentity()
    }

    private func signingIdentity() throws -> (sign: String, name: String) {
        // A Developer ID first, and not merely for tidiness. The bundle
        // embeds Sparkle.framework, and the hardened runtime's library
        // validation refuses to load a framework whose Team ID differs from
        // the process's. A self-signed certificate has no Team ID at all, so
        // a bundle signed with one cannot load its own framework — dyld
        // rejects it with "different Team IDs" before main() runs.
        if let id = try Self.developerIDIdentity() { return (id.sha1, id.name) }
        let found = run("/usr/bin/security", ["find-certificate", "-c", "holdfn-dev"])
        return found.status == 0 ? ("holdfn-dev", "holdfn-dev") : ("-", "ad hoc")
    }

    /// The team every Developer ID build is signed by, and pinned to.
    static let teamID = "5SB3S8ESR3"

    /// The Developer ID Application identity to sign with, if there is one.
    static func developerIDIdentity() throws -> (sha1: String, name: String)? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        task.arguments = ["find-identity", "-v", "-p", "codesigning"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        let ids = developerIDs(in: text)
        let override = ProcessInfo.processInfo.environment["DEVELOPER_ID_SHA1"] ?? ""
        let id = try chooseDeveloperID(ids, override: override, notBefore: certificateNotBefore)
        if let id, ids.count > 1, override.isEmpty {
            let note = "  using the newest of \(ids.count) Developer ID identities: \(id.name) (\(id.sha1))"
                + " (set DEVELOPER_ID_SHA1 to choose another)\n"
            FileHandle.standardError.write(Data(note.utf8))
        }
        return id
    }

    /// notBefore of the keychain certificate with this SHA-1, nil when it
    /// cannot be read. Reads the keychain, never changes it.
    static func certificateNotBefore(sha1: String) -> Date? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassCertificate, kSecMatchLimit: kSecMatchLimitAll, kSecReturnRef: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
            let certs = result as? [SecCertificate],
            let cert = certs.first(where: {
                Insecure.SHA1.hash(data: SecCertificateCopyData($0) as Data)
                    .map { String(format: "%02X", $0) }.joined() == sha1
            })
        else { return nil }
        let oid = kSecOIDX509V1ValidityNotBefore as String
        guard let values = SecCertificateCopyValues(cert, [oid] as CFArray, nil) as? [String: Any],
            let field = values[oid] as? [String: Any],
            let seconds = field[kSecPropertyKeyValue as String] as? Double
        else { return nil }
        return Date(timeIntervalSinceReferenceDate: seconds)
    }

    /// This team's Developer ID Application identities in `security
    /// find-identity -v -p codesigning` output, once per certificate.
    ///
    /// The same certificate in both the login and the System keychain is
    /// listed twice; it is still one identity, so they are told apart by
    /// SHA-1, never by name.
    static func developerIDs(in text: String) -> [(sha1: String, name: String)] {
        var found: [(sha1: String, name: String)] = []
        for line in text.split(separator: "\n") {
            // `  1) <SHA-1> "<name>"` — the name sits between the quotes, and
            // the line ends at the closing one, so an identity flagged invalid
            // (a trailing "(CSSMERR_…)") never qualifies.
            guard line.hasSuffix("\""), let open = line.firstIndex(of: "\""),
                let close = line.lastIndex(of: "\""), open < close,
                let hash = line[..<open].split(separator: " ").last
            else { continue }
            let sha1 = hash.uppercased()
            let name = String(line[line.index(after: open)..<close])
            guard name.hasPrefix("Developer ID Application: "), name.hasSuffix("(\(teamID))"),
                sha1.count == 40, sha1.allSatisfy(\.isHexDigit),
                !found.contains(where: { $0.sha1 == sha1 })
            else { continue }
            found.append((sha1, name))
        }
        return found
    }

    /// One identity, or a reason to stop. Signing by name would let codesign
    /// pick between two certificates on its own; this makes the choice
    /// explicit instead. Several are all this team's (a renewal, a new name),
    /// so the newest certificate (latest notBefore) wins; when their dates
    /// cannot tell them apart (one unreadable, or two the same) it stops
    /// rather than guess. `DEVELOPER_ID_SHA1` overrides, and must name one of
    /// them when set.
    static func chooseDeveloperID(
        _ ids: [(sha1: String, name: String)], override: String?,
        notBefore: (_ sha1: String) -> Date?
    ) throws -> (sha1: String, name: String)? {
        let listing = ids.map { "  \($0.sha1)  \($0.name)" }.joined(separator: "\n")
        if let override, !override.isEmpty {
            guard let id = ids.first(where: { $0.sha1 == override.uppercased() }) else {
                throw SigningIdentityError(description: """
                    DEVELOPER_ID_SHA1=\(override) is not a valid Developer ID Application \
                    identity for team \(teamID). Valid ones:
                    \(ids.isEmpty ? "  (none)" : listing)
                    """)
            }
            return id
        }
        guard ids.count > 1 else { return ids.first }
        // An unreadable date might be the newest, so it stops like a tie.
        let dates = ids.map { notBefore($0.sha1) }
        guard !dates.contains(nil), let newest = dates.compactMap({ $0 }).max(),
            dates.filter({ $0 == newest }).count == 1,
            let index = dates.firstIndex(of: newest)
        else {
            throw SigningIdentityError(description: """
                \(ids.count) Developer ID Application identities for team \(teamID) and their \
                dates do not tell them apart — set DEVELOPER_ID_SHA1 to the one to sign with:
                \(listing)
                """)
        }
        return ids[index]
    }

    struct SigningIdentityError: Error, CustomStringConvertible {
        let description: String
    }

    /// Whether this identity can be timestamped. Ad-hoc ("-") cannot, and a
    /// self-signed development certificate should not — only a real one needs
    /// the countersignature that notarization checks for.
    static func usesTimestamp(identity: String) -> Bool {
        identity != "-" && !identity.hasSuffix("-dev")
    }

    /// The designated requirement the bundle is signed with.
    ///
    /// Sparkle installs an update whose code satisfies the installed app's
    /// designated requirement, and TCC keys Microphone and Accessibility
    /// grants on it. Identifier alone would let any code that merely claims
    /// our identifier through both, so a real certificate pins the team too.
    /// Only the development identities — ad-hoc and the self-signed "-dev"
    /// certificate, the same split as the timestamp — keep identifier alone:
    /// ad-hoc has no certificate to pin, and both need grants that survive a
    /// rebuild.
    ///
    /// The real-certificate form is codesign's own Developer ID requirement,
    /// the one the nested Sparkle code gets by default: the two marker fields
    /// keep out the team's Apple Development certificates, which also carry
    /// our OU and are far easier to come by than the Developer ID key.
    static func designatedRequirement(identity: String) -> String {
        let pinned = "designated => identifier \"\(label)\""
        guard usesTimestamp(identity: identity) else { return pinned }
        return pinned + " and anchor apple generic"
            + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
            + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            + " and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    /// The bundle's entitlements: the microphone always (without it the
    /// hardened runtime hands the mic over silent), and with a profile the
    /// keychain access group it authorises. Pure.
    static func entitlements(profiled: Bool) -> [String: Any] {
        var entitlements: [String: Any] = ["com.apple.security.device.audio-input": true]
        guard profiled else { return entitlements }
        entitlements["com.apple.application-identifier"] = "\(teamID).\(label)"
        entitlements["com.apple.developer.team-identifier"] = teamID
        entitlements["keychain-access-groups"] = ["\(teamID).\(label)"]
        return entitlements
    }

    /// Why `profile` (decoded) cannot carry this bundle's entitlements, or
    /// nil. A profile that does not match keeps the app from launching at
    /// all, so the build stops here instead. Pure.
    static func profileProblem(_ profile: [String: Any], now: Date) -> String? {
        let granted = profile["Entitlements"] as? [String: Any] ?? [:]
        let appID = "\(teamID).\(label)"
        guard (profile["TeamIdentifier"] as? [String] ?? []).contains(teamID) else { return "not team \(teamID)'s profile" }
        guard granted["com.apple.application-identifier"] as? String == appID else {
            return "for \(granted["com.apple.application-identifier"] as? String ?? "no app"), not \(appID)"
        }
        guard profile["ProvisionsAllDevices"] as? Bool == true else { return "not a Developer ID profile" }
        guard let expires = profile["ExpirationDate"] as? Date, expires > now else { return "expired" }
        let groups = granted["keychain-access-groups"] as? [String] ?? []
        guard groups.contains(appID) || groups.contains("\(teamID).*") else { return "grants no keychain access group \(appID)" }
        return nil
    }

    /// A .provisionprofile's property list, out of its CMS envelope.
    static func decodeProfile(_ url: URL) throws -> [String: Any] {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        task.arguments = ["cms", "-D", "-i", url.path]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0,
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            FileHandle.standardError.write(Data("✗ \(url.path) is not a provisioning profile\n".utf8))
            throw ExitCode(1)
        }
        return plist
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
        try makeAppBundle(binary: binary, destination: appBundleURL, identity: signingIdentity().sign)
        return exe.path
    }

    /// Put Sparkle.framework and llama.framework (Translate's model runner)
    /// in Contents/Frameworks and add the rpath that finds them.
    ///
    /// Each framework is taken from beside the built executable, where
    /// SwiftPM leaves it, falling back to the framework already inside the
    /// installed wrapper when this copy has none beside it.
    private func embedFrameworks(into staging: URL, identity: String) throws {
        let fm = FileManager.default
        let frameworks = staging.appendingPathComponent("Contents/Frameworks", isDirectory: true)
        try fm.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let destination = try copyFramework("Sparkle.framework", into: frameworks)
        let llama = try copyFramework("llama.framework", into: frameworks)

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
        // llama.cpp ships one library and no helpers: its version, signed.
        try sign(llama.appendingPathComponent("Versions/A", isDirectory: true), identity: identity, label: "llama.framework")
    }

    /// One framework into `frameworks`, arm64 only. Returns where it went.
    private func copyFramework(_ name: String, into frameworks: URL) throws -> URL {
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
            built.appendingPathComponent(name, isDirectory: true),
            appBundleURL.appendingPathComponent("Contents/Frameworks/\(name)", isDirectory: true),
        ]
        guard let source = candidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            // Nowhere to take it from. Say so rather than producing a bundle
            // that only fails at launch.
            let where_ = "beside \(built.path) or in \(appBundleURL.path)"
            FileHandle.standardError.write(Data("\(name) not found \(where_)\n".utf8))
            throw ExitCode(1)
        }
        let destination = frameworks.appendingPathComponent(name, isDirectory: true)
        if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
        // Both ship universal; HoldFn is Apple silicon only. `ditto
        // --arch arm64` keeps the framework's symlinks, and when the source is
        // a symlink into SwiftPM's artifacts directory (`resolvingSymlinksInPath`
        // resolves it so ditto copies the framework tree rather than the link
        // itself), `thinToArm64` strips any remaining x86_64 slice via `lipo`
        // before signing.
        let copied = run(
            "/usr/bin/ditto",
            ["--arch", "arm64", source.resolvingSymlinksInPath().path, destination.path])
        if copied.status != 0 {
            FileHandle.standardError.write(Data("ditto could not copy \(name):\n\(copied.stderr)\n".utf8))
            throw ExitCode(1)
        }
        try thinToArm64(in: destination)
        return destination
    }

    /// Strip non-arm64 slices from any universal Mach-O inside `directory`.
    private func thinToArm64(in directory: URL) throws {
        for entry in Self.nonArm64Binaries(in: directory) {
            guard let colon = entry.range(of: ": ") else { continue }
            let path = String(entry[..<colon.lowerBound])
            let thinned = run("/usr/bin/lipo", [path, "-thin", "arm64", "-output", path])
            guard thinned.status == 0 else {
                FileHandle.standardError.write(Data(
                    "lipo -thin arm64 failed for \(path):\n\(thinned.stderr)\n".utf8))
                throw ExitCode(1)
            }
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
    func makeAppBundle(binary: String, destination: URL, identity: String, profile: URL? = nil) throws -> URL {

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
        // holdfn.icns is drawn from BrandMark, as the menu bar is, so a bare
        // binary still needs no resource beside it. A build in a checkout adds
        // the Icon Composer icon, compiled into Assets.car. Without either the
        // .app wears the blank placeholder document icon.
        AppIcon.add(to: &info, resources: resources, binary: binary)

        let plist = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try plist.write(
            to: staging.appendingPathComponent("Contents/Info.plist"),
            options: .atomic
        )

        // An explicit designated requirement — see designatedRequirement.
        // Signing the bundle signs its main executable in place, so this is
        // what gives the running process a stable code identity; ad-hoc's
        // default cdhash-only DR would make every reinstall look like new code
        // and drop the microphone/accessibility grants.
        // --options runtime is not optional here. Notarization rejects a
        // bundle without the hardened runtime, and this one had flags=0x0
        // while the bare binary the installer signs had 0x10000 — so the
        // .app was quietly the one artifact that could never be notarized.
        //
        // --timestamp needs Apple's timestamp authority. A self-signed
        // identity has no business contacting it and would just stall; a real
        // Developer ID needs it, because notarization requires a secure
        // timestamp.
        //
        // The hardened runtime denies the microphone to a signature without
        // the audio-input entitlement, and it does so silently: no prompt, no
        // error, the mic opens and delivers zeros, so every take is empty.
        let entitlementsURL = fm.temporaryDirectory
            .appendingPathComponent("holdfn-entitlements-\(UUID().uuidString).plist")
        defer { try? fm.removeItem(at: entitlementsURL) }
        //
        // With a provisioning profile (a release), the keychain entitlements
        // it authorises go in too, and the profile beside them in the bundle,
        // sealed by this signature: the items then live in the
        // data-protection keychain, and no build is prompted (holdfn#82).
        if let profile {
            let decoded = try Self.decodeProfile(profile)
            if let problem = Self.profileProblem(decoded, now: Date()) {
                FileHandle.standardError.write(Data("✗ \(profile.lastPathComponent): \(problem)\n".utf8))
                throw ExitCode(1)
            }
            try fm.copyItem(at: profile, to: staging.appendingPathComponent("Contents/embedded.provisionprofile"))
        }
        let entitlements = try PropertyListSerialization.data(
            fromPropertyList: Self.entitlements(profiled: profile != nil),
            format: .xml, options: 0)
        try entitlements.write(to: entitlementsURL, options: .atomic)

        var arguments = [
            "--force",
            "--options", "runtime",
            "--entitlements", entitlementsURL.path,
            "--sign", identity,
            "--identifier", Self.label,
            "--requirements", "=" + Self.designatedRequirement(identity: identity),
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
