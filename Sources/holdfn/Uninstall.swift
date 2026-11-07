import AppKit

/// Uninstall HoldFn…, in Settings › General: what HoldFn put on this Mac,
/// then the app itself to the Trash, then quit.
///
/// Kept, on purpose: the trial file and its keychain item, so a reinstall
/// does not start a fresh trial, and the licence's keychain item, so it
/// keeps Pro. The speech models go folder by folder, HoldFn's own: the
/// Hub's tree under ~/Documents/huggingface and FluidAudio's are shared with
/// any other app built on the same libraries.
///
/// The plan is pure — paths and launchctl commands from the roots it is
/// given — and is carried out through the file manager and launchctl it is
/// handed, so `selftest` checks it, and runs it, against a scratch home.
enum Uninstall {
    /// One line of the confirmation: what it is, and where.
    struct Item: Equatable {
        let title: String
        let paths: [String]
    }

    struct Plan: Equatable {
        let home: String
        let items: [Item]
        /// launchctl's arguments, after the files, in order.
        let launchctl: [[String]]
        /// Never removed, whatever else the plan says.
        let kept: [String]
        /// Folders other things live in or share. Never removed whole.
        let shared: [String]

        var paths: [String] { items.flatMap(\.paths) }

        /// Whether `path` may be removed: one this plan names, written
        /// plainly (no `..`, no trailing slash), inside the home it was
        /// made for, and neither a shared folder nor one holding what is
        /// kept.
        func allows(_ path: String) -> Bool {
            guard paths.contains(path), URL(fileURLWithPath: path).standardized.path == path,
                path.hasPrefix(home + "/"), !shared.contains(path)
            else { return false }
            return !kept.contains { $0 == path || $0.hasPrefix(path + "/") }
        }
    }

    /// Set once the files are gone, so quitting writes none of them back.
    nonisolated(unsafe) static var done = false

    /// Everything, from `home`. `modelFolders` are HoldFn's models'
    /// folders relative to it (`modelFolders()`). Pure.
    static func plan(home: URL, uid: uid_t, modelFolders: [String]) -> Plan {
        let root = home.standardized.path
        func at(_ relative: String) -> String { root + "/" + relative }
        let id = LoginItem.label
        let items = [
            Item(title: "Open at login (HoldFn's LaunchAgent)", paths: [at("Library/LaunchAgents/\(id).plist")]),
            Item(title: "Speech models HoldFn downloaded", paths: modelFolders.map(at)),
            Item(title: "Caches, including the last transcript", paths: [
                at("Library/Caches/holdfn"), at("Library/Caches/\(id)"), at("Library/HTTPStorages/\(id)"),
            ]),
            Item(title: "Settings and vocabulary", paths: [
                at(".config/holdfn"), at("Library/Application Support/HoldFn/vocabulary.txt"),
                at("Library/Application Support/holdfn/heartbeat.json"),
            ]),
            Item(title: "Preferences", paths: [at("Library/Preferences/\(id).plist")]),
            Item(title: "Logs", paths: [at("Library/Logs/holdfn.out.log"), at("Library/Logs/holdfn.err.log")]),
        ]
        let whisperKit = "Documents/huggingface/models/argmaxinc/whisperkit-coreml"
        let shared = [
            "", "Documents", "Documents/huggingface", "Documents/huggingface/models",
            "Documents/huggingface/models/argmaxinc", whisperKit, whisperKit + "/.cache",
            whisperKit + "/.cache/huggingface", whisperKit + "/.cache/huggingface/download", "Library",
            "Library/Application Support", "Library/Application Support/HoldFn",
            "Library/Application Support/FluidAudio", "Library/Application Support/FluidAudio/Models",
            "Library/Caches", "Library/HTTPStorages", "Library/Logs", "Library/Preferences",
            "Library/LaunchAgents", ".config",
        ].map { $0.isEmpty ? root : at($0) }
        return Plan(
            home: root, items: items,
            launchctl: [["remove", Updater.comebackJob], ["bootout", "gui/\(uid)/\(id)"]],
            kept: [at("Library/Application Support/HoldFn/trial")], shared: shared)
    }

    /// The registry's models' folders, and the Hub's download cache for
    /// each, relative to `home`. Only what lies inside it.
    static func modelFolders(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [String] {
        let root = home.standardized.path + "/"
        return ModelRegistry.shared.flatMap { model -> [URL] in
            guard let weights = model.weightsURL else { return [] }
            guard model.engine == .whisperKit else { return [weights] }
            return [weights, weights.deletingLastPathComponent()
                .appendingPathComponent(".cache/huggingface/download")
                .appendingPathComponent(weights.lastPathComponent)]
        }
        .map(\.standardized.path)
        .filter { $0.hasPrefix(root) }
        .map { String($0.dropFirst(root.count)) }
    }

    /// The confirmation's lines: each item there is something of, with its
    /// size on disk.
    static func present(_ plan: Plan, fileManager: FileManager) -> [(title: String, bytes: Int64)] {
        plan.items.compactMap { item in
            let sizes = item.paths.compactMap { size(of: $0, fileManager: fileManager) }
            return sizes.isEmpty ? nil : (item.title, sizes.reduce(0, +))
        }
    }

    /// Bytes on disk at `path`, a file or a folder; nil when nothing is there.
    static func size(of path: String, fileManager: FileManager) -> Int64? {
        var folder: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &folder) else { return nil }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        func bytes(_ url: URL) -> Int64 {
            let values = try? url.resourceValues(forKeys: keys)
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        let url = URL(fileURLWithPath: path)
        guard folder.boolValue else { return bytes(url) }
        var total: Int64 = 0
        for case let file as URL in fileManager.enumerator(at: url, includingPropertiesForKeys: Array(keys)) ?? .init() {
            total += bytes(file)
        }
        return total
    }

    /// Remove what is there of each planned path the plan allows. Returns
    /// what was left: refused, or failed.
    @discardableResult
    static func removeFiles(_ plan: Plan, fileManager: FileManager) -> [String] {
        var left: [String] = []
        for path in plan.paths where fileManager.fileExists(atPath: path) {
            guard plan.allows(path) else {
                left.append(path)
                continue
            }
            do {
                try fileManager.removeItem(atPath: path)
            } catch {
                left.append(path)
            }
        }
        return left
    }

    /// The comeback job, then the LaunchAgent: last, because booting it out
    /// ends this very process when launchd started it. Each launchctl
    /// `start` returns is waited for, `wait` seconds at most: quitting at
    /// once, launchd took the launchctl it had just started down with the
    /// job, and the bootout could be lost. The bootout may wait for this
    /// very process to go, so the bound is what ends that wait.
    static func stopAgent(_ plan: Plan, wait: TimeInterval = 2, start: ([String]) -> Process?) {
        for arguments in plan.launchctl {
            guard let task = start(arguments) else { continue }
            let deadline = Date().addingTimeInterval(wait)
            while task.isRunning, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            }
        }
    }

    // MARK: - On this Mac

    @MainActor
    static func live() -> Plan {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return plan(home: home, uid: getuid(), modelFolders: modelFolders(home: home))
    }

    /// The files, then the app bundle to the Trash. `finished` gets false
    /// when the bundle could not go (an endpoint-security tool may refuse
    /// it): everything else is gone by then.
    @MainActor
    static func perform(_ plan: Plan, finished: @escaping @MainActor (Bool) -> Void) {
        let left = removeFiles(plan, fileManager: .default)
        if !left.isEmpty { logStamped("uninstall: left \(left.joined(separator: ", "))") }
        // What cfprefsd holds would otherwise be written back.
        UserDefaults.standard.removePersistentDomain(forName: LoginItem.label)
        done = true
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app" else { return finished(true) }
        NSWorkspace.shared.recycle([bundle]) { _, error in
            if let error { logStamped("uninstall: the app could not go to the Trash: \(error.localizedDescription)") }
            DispatchQueue.main.async { MainActor.assumeIsolated { finished(error == nil) } }
        }
    }

    /// Stop the LaunchAgent, then quit.
    @MainActor
    static func quit(_ plan: Plan) {
        stopAgent(plan) { arguments in
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            task.arguments = arguments
            task.standardOutput = FileHandle.nullDevice
            task.standardError = FileHandle.nullDevice
            return (try? task.run()) == nil ? nil : task
        }
        NSApp.terminate(nil)
    }
}
