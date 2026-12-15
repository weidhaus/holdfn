import AppKit

/// Uninstall HoldFn…, in Settings › General: what HoldFn put on this Mac,
/// then the app itself to the Trash, then quit.
///
/// Kept, on purpose: the trial file and its keychain item, so a reinstall
/// does not start a fresh trial, and the licence's keychain item, so it
/// keeps Pro. Whisper's models go with HoldFn's own folder for them
/// (`ModelStore`); elsewhere the speech models go folder by folder, and only
/// those HoldFn downloaded (`DownloadedModels`): the Hub's old tree under
/// ~/Documents/huggingface, where a move cut short may have left one, and
/// FluidAudio's are shared with any other app built on the same libraries.
/// The registry's other models found there — another app's, or downloaded
/// by a build that kept no record — have a row of their own, unticked.
/// So do parrot's folders and logs, left by HoldFn's old name.
///
/// The plan is pure — paths and launchctl commands from the roots it is
/// given — and is carried out through the file manager and launchctl it is
/// handed, so `selftest` checks it, and runs it, against a scratch home.
enum Uninstall {
    /// One line of the confirmation: what it is, and where.
    struct Item: Equatable {
        let title: String
        let paths: [String]
        /// Removed only when ticked (`Plan.ticked`): it may be another app's,
        /// or parrot's.
        var optIn = false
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
        /// The opt-in items ticked, by title.
        var ticked: Set<String> = []

        /// Every opt-in item ticked, or none.
        var optedIn: Bool {
            get { items.allSatisfy { !$0.optIn || ticked.contains($0.title) } }
            set { ticked = newValue ? Set(items.filter(\.optIn).map(\.title)) : [] }
        }

        var paths: [String] { items.filter { !$0.optIn || ticked.contains($0.title) }.flatMap(\.paths) }

        /// Whether `path` may be removed: one this plan names, written
        /// plainly (no `..`, no trailing slash), inside the home it was
        /// made for, which is not `/`, and neither a shared folder nor one
        /// holding what is kept. Compared without case, as APFS does:
        /// Application Support/holdfn is Application Support/HoldFn.
        func allows(_ path: String) -> Bool {
            let folded = path.lowercased()
            guard home != "/", paths.contains(path), URL(fileURLWithPath: path).standardized.path == path,
                folded.hasPrefix(home.lowercased() + "/"), !shared.contains(where: { $0.lowercased() == folded })
            else { return false }
            return !kept.contains { $0.lowercased() == folded || $0.lowercased().hasPrefix(folded + "/") }
        }
    }

    /// Set as the files start to go, so nothing writes them back: not the
    /// minute check, not quitting.
    nonisolated(unsafe) static var done = false

    /// Everything, from `home`. `modelFolders` are the folders of the models
    /// HoldFn downloaded, relative to it, and `otherModels` those of the
    /// registry's other models (`modelFolders()`). Pure.
    static func plan(home: URL, uid: uid_t, modelFolders: [String], otherModels: [String] = []) -> Plan {
        let root = home.standardized.path
        func at(_ relative: String) -> String { root + "/" + relative }
        let id = LoginItem.label
        let items = [
            Item(title: "Open at login (HoldFn's LaunchAgent)", paths: [at("Library/LaunchAgents/\(id).plist")]),
            Item(title: "Speech models HoldFn downloaded", paths: [at(ModelStore.whisperBasePath)] + modelFolders.map(at)),
            Item(title: "Caches, including the last transcript", paths: [
                at("Library/Caches/holdfn"), at("Library/Caches/\(id)"), at("Library/HTTPStorages/\(id)"),
            ]),
            Item(title: "Settings and vocabulary", paths: [
                at(".config/holdfn"), at("Library/Application Support/HoldFn/vocabulary.txt"),
                at("Library/Application Support/HoldFn/snippets.json"),
                at("Library/Application Support/HoldFn/tones.json"),
                at("Library/Application Support/HoldFn/commands.json"),
                at("Library/Application Support/holdfn/heartbeat.json"),
                at("Library/Application Support/HoldFn/downloaded-models.json"),
                at("Library/Application Support/HoldFn/alerts.json"),
            ]),
            Item(title: "Preferences", paths: [at("Library/Preferences/\(id).plist")]),
            Item(title: "Logs", paths: ["holdfn.out.log", "holdfn.err.log", "holdfn.out.log.1", "holdfn.err.log.1"]
                .map { at("Library/Logs/" + $0) }),
            Item(title: otherModelsTitle, paths: otherModels.map(at), optIn: true),
            // What parrot, HoldFn's old name, left where HoldFn's folders
            // were already there (`Rebrand`): never removed unless ticked.
            Item(title: parrotTitle, paths: [
                ".config/parrot", "Library/Application Support/parrot", "Library/Caches/parrot",
                "Library/Logs/parrot.out.log", "Library/Logs/parrot.err.log",
            ].map(at), optIn: true),
        ]
        let whisperKit = "Documents/huggingface/models/argmaxinc/whisperkit-coreml"
        let shared = [
            "", "Documents", "Documents/huggingface", "Documents/huggingface/models",
            "Documents/huggingface/models/argmaxinc", "Documents/huggingface/models/openai", whisperKit, whisperKit + "/.cache",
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

    static let otherModelsTitle = "Other speech models in shared folders (may be used by other apps)"
    static let parrotTitle = "Settings, vocabulary and logs from parrot, HoldFn's old name"

    /// The registry's models' folders outside HoldFn's own, relative to
    /// `home`: FluidAudio's, and the Hub's old tree's — each Whisper model's
    /// weights and download records there. `ours` for the models HoldFn
    /// downloaded (`downloaded`) and, for Whisper, has not got in its own
    /// folder: one there was moved out of the old tree or downloaded again,
    /// so what the old tree holds of it now is another app's. `others` for
    /// the rest. No tokenizer either way: another app's models may load it.
    /// Only what lies inside `home`.
    static func modelFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser, downloaded: Set<String> = DownloadedModels.read()
    ) -> (ours: [String], others: [String]) {
        let root = home.standardized.path + "/"
        let (old, new) = (ModelStore.legacyWhisperBase(home: home), ModelStore.whisperBase(home: home))
        var ours: [URL] = []
        var others: [URL] = []
        for model in ModelRegistry.shared {
            guard let hub = model.hubFolders(base: old), let own = model.hubFolders(base: new) else {
                if let weights = DownloadedModels.weights(of: model, support: home.appendingPathComponent("Library/Application Support")) {
                    if downloaded.contains(model.id) { ours.append(weights) } else { others.append(weights) }
                }
                continue
            }
            if downloaded.contains(model.id), !FileManager.default.fileExists(atPath: own.weights.path) {
                ours += [hub.weights, hub.cache]
            } else {
                others += [hub.weights, hub.cache]
            }
        }
        func relative(_ urls: [URL]) -> [String] {
            urls.map(\.standardized.path).filter { $0.hasPrefix(root) }.map { String($0.dropFirst(root.count)) }
        }
        return (relative(ours), relative(others))
    }

    /// The confirmation's lines: each item there is something of, with its
    /// size on disk, and whether it goes only when ticked.
    static func present(_ plan: Plan, fileManager: FileManager) -> [(title: String, bytes: Int64, optIn: Bool)] {
        plan.items.compactMap { item in
            let sizes = item.paths.compactMap { size(of: $0, fileManager: fileManager) }
            return sizes.isEmpty ? nil : (item.title, sizes.reduce(0, +), item.optIn)
        }
    }

    /// Bytes on disk at `path`, a file or a folder; nil when nothing is there.
    /// A symbolic link counts as itself, not what it points to: removing it
    /// frees no more than that.
    static func size(of path: String, fileManager: FileManager) -> Int64? {
        guard let type = (try? fileManager.attributesOfItem(atPath: path))?[.type] as? FileAttributeType
        else { return nil }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        func bytes(_ url: URL) -> Int64 {
            let values = try? url.resourceValues(forKeys: keys)
            return Int64(values?.totalFileAllocatedSize ?? values?.fileAllocatedSize ?? 0)
        }
        let url = URL(fileURLWithPath: path)
        guard type == .typeDirectory else { return bytes(url) }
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
        let models = modelFolders(home: home)
        return plan(home: home, uid: getuid(), modelFolders: models.ours, otherModels: models.others)
    }

    /// Why the last `perform` removed nothing, or nil: it went ahead.
    @MainActor static var refused: String?

    static let busyRefusal = "HoldFn is still finishing a take. Wait a moment, then choose Uninstall again."

    /// The longest `perform` waits for an interrupted take to land.
    static let takeWait: TimeInterval = 3

    /// A take under way is ended first, its words copied rather than lost,
    /// and waited for, `takeWait` at most: one landing after the files had
    /// gone would write its transcript back. Still going then, nothing is
    /// removed, `refused` says why, and `finished` gets false.
    ///
    /// Then the files, off the main thread, then the app bundle to the
    /// Trash. `finished` gets false when the bundle could not go (an
    /// endpoint-security tool may refuse it): everything else is gone by
    /// then. Quitting meanwhile waits for the files, rather than leave
    /// HoldFn half removed.
    @MainActor
    static func perform(_ plan: Plan, finished: @escaping @MainActor (Bool) -> Void) {
        refused = nil
        afterTake(isBusy: Updater.shared.isBusy, interrupt: Updater.shared.interruptTake) { idle in
            guard idle else {
                refused = busyRefusal
                logStamped("uninstall: refused, a take is still going")
                return finished(false)
            }
            remove(plan, finished: finished)
        }
    }

    /// `then(true)` once no take is under way — at once when none is,
    /// otherwise after interrupting it, polled until `wait` is up — or
    /// `then(false)` if one still is.
    @MainActor
    static func afterTake(
        isBusy: @escaping () -> Bool, interrupt: () -> Void, wait: TimeInterval = takeWait,
        then: @escaping @MainActor (Bool) -> Void
    ) {
        guard isBusy() else { return then(true) }
        interrupt()
        let deadline = Date().addingTimeInterval(wait)
        Task { @MainActor in
            while isBusy(), Date() < deadline { try? await Task.sleep(for: .milliseconds(100)) }
            then(!isBusy())
        }
    }

    @MainActor
    private static func remove(_ plan: Plan, finished: @escaping @MainActor (Bool) -> Void) {
        done = true
        let removing = DispatchGroup()
        removing.enter()
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in removing.wait() }
        DispatchQueue.global(qos: .userInitiated).async {
            let left = removeFiles(plan, fileManager: .default)
            // The oMLX key typed into HoldFn is in the keychain, not a file:
            // a reinstall must not send it to whatever server is set next.
            do { try OMLXKey.store(nil) } catch { logStamped("uninstall: the oMLX key stayed: \(error)") }
            if !left.isEmpty { logStamped("uninstall: left \(left.joined(separator: ", "))") }
            // What cfprefsd holds would otherwise be written back.
            UserDefaults.standard.removePersistentDomain(forName: LoginItem.label)
            removing.leave()
            DispatchQueue.main.async {
                let bundle = Bundle.main.bundleURL
                guard bundle.pathExtension == "app" else { return finished(true) }
                NSWorkspace.shared.recycle([bundle]) { _, error in
                    if let error { logStamped("uninstall: the app could not go to the Trash: \(error.localizedDescription)") }
                    DispatchQueue.main.async { MainActor.assumeIsolated { finished(error == nil) } }
                }
            }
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
