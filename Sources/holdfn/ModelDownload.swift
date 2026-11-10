import Foundation
import Network

/// Why a speech model did not load, in words a person can act on.
///
/// The loaders' own errors reached the welcome window as they were: "You
/// don't have permission to save the file “model.mil” in the folder
/// “MelSpectrogram.mlmodelc”". The three that happen to people — no network,
/// a full disk, a folder macOS will not let HoldFn write — say what to do;
/// anything else still says what the loader said.
enum ModelFailure {
    enum Kind: Equatable {
        case offline, unreachable, diskFull, notAllowed, other
    }

    /// Read off the error and everything under it: NSError's underlying
    /// errors, and errors carried as a case's value (the Hub's
    /// `networkError(URLError)`), whose types are not ours to name. Pure.
    static func kind(_ error: Error) -> Kind {
        for cause in causes(error) {
            switch (cause.domain, cause.code) {
            // Only no network at all: that is what coming back online
            // retries (`DownloadRetry`).
            case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost),
                (NSURLErrorDomain, NSURLErrorDataNotAllowed):
                return .offline
            // A network, and no answer: nothing comes back online to retry
            // it, so it is the person's to try again.
            case (NSURLErrorDomain, NSURLErrorTimedOut), (NSURLErrorDomain, NSURLErrorCannotFindHost),
                (NSURLErrorDomain, NSURLErrorCannotConnectToHost), (NSURLErrorDomain, NSURLErrorDNSLookupFailed),
                (NSURLErrorDomain, NSURLErrorInternationalRoamingOff), (NSPOSIXErrorDomain, Int(ENETDOWN)),
                (NSPOSIXErrorDomain, Int(ENETUNREACH)), (NSPOSIXErrorDomain, Int(EHOSTUNREACH)):
                return .unreachable
            case (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError), (NSPOSIXErrorDomain, Int(ENOSPC)),
                (NSPOSIXErrorDomain, Int(EDQUOT)):
                return .diskFull
            case (NSCocoaErrorDomain, NSFileWriteNoPermissionError), (NSCocoaErrorDomain, NSFileReadNoPermissionError),
                (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError), (NSPOSIXErrorDomain, Int(EACCES)),
                (NSPOSIXErrorDomain, Int(EPERM)), (NSPOSIXErrorDomain, Int(EROFS)):
                return .notAllowed
            default:
                continue
            }
        }
        return .other
    }

    /// What follows "Parakeet v3 could not load:" in the menu, the Model
    /// pane and the welcome window. Pure.
    static func text(_ error: Error) -> String {
        switch kind(error) {
        case .offline: return offline
        case .unreachable: return unreachable
        case .diskFull: return diskFull(size: nil)
        case .notAllowed:
            return "macOS did not let HoldFn save it in ~/Library/Application Support. Check that your account can write there, or ask whoever manages this Mac, then try again."
        case .other: return error.localizedDescription
        }
    }

    static let offline = "this Mac is offline. HoldFn downloads it as soon as the Mac is back online."

    static let unreachable = "couldn't reach Hugging Face. Try again in a moment."

    static func diskFull(size: String?) -> String {
        "there is not enough free space on this Mac\(size.map { " for its \($0)" } ?? ""). Free some up, then try again."
    }

    /// `error`, the errors under it, and the errors its cases carry, a few
    /// levels down.
    private static func causes(_ error: Error, depth: Int = 0) -> [NSError] {
        guard depth < 4 else { return [] }
        let ns = error as NSError
        var found = [ns]
        for under in ns.underlyingErrors { found += causes(under, depth: depth + 1) }
        for child in Mirror(reflecting: error).children {
            if let carried = child.value as? Error { found += causes(carried, depth: depth + 1) }
        }
        return found
    }
}

/// The models HoldFn itself downloaded, by id, written as each download it
/// started completes. Their folders are the libraries' own, which any other
/// app built on them shares, so Uninstall removes these and asks about the
/// rest (`Uninstall.modelFolders`).
enum DownloadedModels {
    static let url = DownloadedModels.url(home: ModelStore.home)

    static func url(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/HoldFn/downloaded-models.json")
    }

    /// Two models may finish loading at once.
    private static let lock = NSLock()

    /// What is recorded. A record that does not read is set aside and
    /// rebuilt (`recorded`), never taken for none.
    static func read(at url: URL = url) -> Set<String> {
        lock.withLock { recorded(at: url) }
    }

    /// Nothing after Uninstall: the record is among what it removes.
    static func add(_ id: String, at url: URL = url) {
        change(at: url) { $0.insert(id).inserted }
    }

    /// Its weights removed (`TranscriptionModel.removeWeights`).
    static func remove(_ id: String, at url: URL = url) {
        change(at: url) { $0.remove(id) != nil }
    }

    /// Written back when `edit` says it changed something.
    private static func change(at url: URL, _ edit: (inout Set<String>) -> Bool) {
        lock.withLock {
            var ids = recorded(at: url)
            guard edit(&ids) else { return }
            write(ids, to: url)
        }
    }

    private static func write(_ ids: Set<String>, to url: URL) {
        guard !Uninstall.done, let data = try? JSONEncoder().encode(ids.sorted()) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    /// What is recorded. A record that does not read is set aside beside
    /// it (`Config.badCopy`), never written over, and rebuilt from the
    /// registry's models whose weights are in this home: any in HoldFn's
    /// own folder for Whisper, which nothing else downloads to, and in
    /// FluidAudio's, which other apps share, only the model the settings
    /// name — a model in use is better recorded than lost, so Uninstall
    /// still finds it; the others there may be another app's.
    private static func recorded(at url: URL) -> Set<String> {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return [] }
        if let data = try? Data(contentsOf: url), let ids = try? JSONDecoder().decode([String].self, from: data) {
            return Set(ids)
        }
        let support = url.deletingLastPathComponent().deletingLastPathComponent()
        let inUse = (Config.string("model").flatMap(ModelRegistry.find) ?? ModelRegistry.recommended())?.id
        let ids = Set(ModelRegistry.shared.filter { model in
            (model.engine == .whisperKit || model.id == inUse)
                && (weights(of: model, support: support).map { fm.fileExists(atPath: $0.path) } ?? false)
        }.map(\.id))
        let bad = Config.badCopy(of: url)
        guard (try? fm.moveItem(at: url, to: bad)) != nil else { return ids }
        Config.pruneBadCopies(of: url)
        write(ids, to: url)
        logStamped("\(url.lastPathComponent) did not read: kept as \(bad.lastPathComponent), rebuilt from the models here: "
            + (ids.isEmpty ? "none" : ids.sorted().joined(separator: ", ")))
        return ids
    }

    /// Where `model`'s weights land under `support`, an Application Support
    /// folder (`TranscriptionModel.weightsURL`, for any home).
    static func weights(of model: TranscriptionModel, support: URL) -> URL? {
        switch model.engine {
        case .whisperKit:
            return model.hubFolders(base: support.appendingPathComponent("HoldFn/Models"))?.weights
        case .parakeet:
            return model.weightsURL.map { support.appendingPathComponent("FluidAudio/Models").appendingPathComponent($0.lastPathComponent) }
        case .omlx:
            return nil
        }
    }

    /// Once, at launch (`Run`): the model in use, whole in this home and
    /// never recorded — downloaded before HoldFn kept a record (1.2.18) —
    /// recorded as HoldFn's download, so the move out of ~/Documents and
    /// Uninstall see it. A Whisper model is looked for in ~/Documents only
    /// when it is not whole in HoldFn's own folder. True when it recorded it.
    @discardableResult
    static func backfill(
        _ model: TranscriptionModel, home: URL = ModelStore.home, isLocal: (URL) -> Bool = TranscriptionModel.isLocal
    ) -> Bool {
        let record = url(home: home)
        guard !read(at: record).contains(model.id) else { return false }
        let places: [[URL]]
        if let own = model.hubFolders(base: ModelStore.whisperBase(home: home)),
            let old = model.hubFolders(base: ModelStore.legacyWhisperBase(home: home))
        {
            places = [[own.weights, own.cache], [old.weights, old.cache]]
        } else {
            places = weights(of: model, support: home.appendingPathComponent("Library/Application Support")).map { [[$0]] } ?? []
        }
        guard places.contains(where: { folders in
            FileManager.default.fileExists(atPath: folders[0].path)
                && TranscriptionModel.isWhole(TranscriptionModel.arriving(in: folders, isLocal: isLocal), sizeMB: model.sizeMB)
        }) else { return false }
        add(model.id, at: record)
        logStamped("\(model.id): on disk from before HoldFn kept a record of its downloads — recorded now")
        return true
    }
}

/// Whisper's models, out of ~/Documents/huggingface and into HoldFn's own
/// folder (`ModelStore`), at launch.
///
/// Only what is certainly HoldFn's, and certainly whole, moves: a model
/// recorded as HoldFn's download (`DownloadedModels`), every file of it on
/// this Mac rather than evicted to iCloud and all of its size there
/// (`TranscriptionModel.isWhole`), and its tokenizer used by no other
/// model in that tree. Its tokenizer and the Hub's download records go with
/// it. Everything else stays where it is, other apps' copies included, and
/// HoldFn downloads its own the next time the model is used.
///
/// Each folder moves by a rename on the same volume. Otherwise all of them
/// are copied beside where they go first, each copy's file sizes checked
/// against the original's, then renamed into place, the weights last, and
/// only then are the originals removed: a copy cut short leaves the model
/// whole where it was and nothing of it in HoldFn's folder, and the next
/// launch tries again — `copyTries` times in all, and only with room on
/// HoldFn's volume for the model and a margin: a copy that cannot work
/// must not fill the disk at every launch. A Whisper load waits for it
/// (`atLaunch`).
struct ModelMove {
    enum Outcome: Equatable {
        case moved
        /// A file of it is in iCloud only.
        case evicted
        /// Less of it there than the registry's size: an empty folder, or
        /// a download stopped part way.
        case partial
        /// Another model in the old tree loads the same tokenizer.
        case shared
        /// On another volume, and too little room on HoldFn's for a copy.
        case noRoom
        case failed
    }

    var home: URL
    var isLocal: (URL) -> Bool = TranscriptionModel.isLocal
    var sameVolume: (URL, URL) -> Bool = ModelMove.sameVolume
    var freeSpace: (URL) -> Int64? = ModelMove.freeSpace
    var copy: (URL, URL) throws -> Void = { try FileManager.default.copyItem(at: $0, to: $1) }

    /// Copies begun, by model, that have not moved it yet: counted as each
    /// begins, so one the process died in counts too.
    static let copyTries = 3

    var triesURL: URL { ModelStore.whisperBase(home: home).appendingPathComponent(".copies-tried.json") }

    func tries() -> [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: triesURL))) ?? [:]
    }

    private func setTries(_ id: String, _ count: Int?) {
        var all = tries()
        all[id] = count
        try? JSONEncoder().encode(all).write(to: triesURL, options: .atomic)
    }

    /// This launch's move, off the main thread. Started by `Run`, and by the
    /// first Whisper load if nothing has started it.
    static let atLaunch = Task.detached(priority: .userInitiated) {
        let outcomes = ModelMove(home: ModelStore.home).run()
        guard !outcomes.isEmpty else { return }
        logStamped("models in ~/Documents: " + outcomes.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
            .joined(separator: ", "))
    }

    /// What became of each recorded model found in the old tree. Only a
    /// model recorded as HoldFn's and not yet in its folder is looked for
    /// there: ~/Documents has a permission of its own, which looking for
    /// nothing would ask for. One already in HoldFn's folder leaves the old
    /// tree alone, whatever is in it.
    func run() -> [String: Outcome] {
        let fm = FileManager.default
        let old = ModelStore.legacyWhisperBase(home: home)
        let new = ModelStore.whisperBase(home: home)
        let recorded = DownloadedModels.read(at: DownloadedModels.url(home: home))
        let tried = tries()
        var outcomes: [String: Outcome] = [:]
        for model in ModelRegistry.shared where recorded.contains(model.id) && tried[model.id, default: 0] < Self.copyTries {
            guard let from = model.hubFolders(base: old), let to = model.hubFolders(base: new),
                !fm.fileExists(atPath: to.weights.path), fm.fileExists(atPath: from.weights.path)
            else { continue }
            outcomes[model.id] = move(model, from: from, to: to)
        }
        return outcomes
    }

    private func move(
        _ model: TranscriptionModel, from: TranscriptionModel.HubFolders, to: TranscriptionModel.HubFolders
    ) -> Outcome {
        let fm = FileManager.default
        let repo = from.weights.deletingLastPathComponent()
        if let stem = model.tokenizerName,
            ((try? fm.contentsOfDirectory(atPath: repo.path)) ?? []).contains(where: {
                $0 != model.whisperKitID && !$0.hasPrefix(".") && $0.contains(stem)
            })
        {
            return .shared
        }
        let pairs = [(from.tokenizer, to.tokenizer), (from.cache, to.cache), (from.weights, to.weights)]
            .filter { fm.fileExists(atPath: $0.0.path) && !fm.fileExists(atPath: $0.1.path) }
        // Whole, as a load would take it: every file on this Mac, and the
        // registry's size reached. Of an empty folder, every file is local.
        let found = TranscriptionModel.arriving(in: [from.weights, from.cache], isLocal: isLocal)
        guard TranscriptionModel.isWhole(found, sizeMB: model.sizeMB) else { return found.evicted ? .evicted : .partial }
        guard pairs.flatMap({ Self.files(in: $0.0) }).allSatisfy(isLocal) else { return .evicted }
        var staged: [URL] = []
        do {
            let base = try ModelStore.prepare(home: home)
            let copies = !sameVolume(from.weights, base)
            if copies {
                guard let free = freeSpace(base), ModelSpace.fits(sizeMB: model.sizeMB, available: free) else { return .noRoom }
                setTries(model.id, tries()[model.id, default: 0] + 1)
            }
            // Copied first, all of it, where a rename cannot do it: a copy
            // cut short leaves the old place whole and the new one empty.
            let steps = try pairs.map { source, destination -> (from: URL, to: URL) in
                let parent = destination.deletingLastPathComponent()
                try fm.createDirectory(at: parent, withIntermediateDirectories: true)
                guard !sameVolume(source, parent) else { return (source, destination) }
                let staging = parent.appendingPathComponent(".\(destination.lastPathComponent).moving")
                try? fm.removeItem(at: staging)
                staged.append(staging)
                try copy(source, staging)
                guard Self.sizes(in: staging) == Self.sizes(in: source) else { throw CocoaError(.fileWriteUnknown) }
                return (staging, destination)
            }
            // Then into place, by renames, the weights last; then the
            // originals of what was copied.
            for step in steps { try fm.moveItem(at: step.from, to: step.to) }
            for (step, pair) in zip(steps, pairs) where step.from != pair.0 {
                if (try? fm.removeItem(at: pair.0)) == nil { logStamped("\(model.id): could not remove \(pair.0.path)") }
            }
            if copies { setTries(model.id, nil) }
            return .moved
        } catch {
            for staging in staged { try? fm.removeItem(at: staging) }
            let last = tries()[model.id, default: 0] >= Self.copyTries ? ", and is not copied again" : ""
            logStamped("\(model.id) stays in ~/Documents and downloads again when used\(last): \(error.localizedDescription)")
            return .failed
        }
    }

    /// Every regular file under `folder`.
    static func files(in folder: URL) -> [URL] {
        sizes(in: folder).keys.map { folder.appendingPathComponent($0) }
    }

    /// Each regular file's size, by its path under `folder`.
    static func sizes(in folder: URL) -> [String: Int] {
        var sizes: [String: Int] = [:]
        guard let walk = FileManager.default.enumerator(atPath: folder.path) else { return sizes }
        while let relative = walk.nextObject() as? String {
            guard let attributes = walk.fileAttributes, attributes[.type] as? FileAttributeType == .typeRegular
            else { continue }
            sizes[relative] = (attributes[.size] as? NSNumber)?.intValue ?? -1
        }
        return sizes
    }

    static func freeSpace(_ url: URL) -> Int64? {
        try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        let key: Set<URLResourceKey> = [.volumeIdentifierKey]
        guard let one = try? a.resourceValues(forKeys: key).volumeIdentifier,
            let other = try? b.resourceValues(forKeys: key).volumeIdentifier
        else { return false }
        return one.isEqual(other)
    }
}

/// Room for a model before it is downloaded.
enum ModelSpace {
    /// Its size, and a fifth again for what is in flight beside it. Pure.
    static func fits(sizeMB: Int, available: Int64) -> Bool {
        available >= Int64(sizeMB) * 1_200_000
    }

    /// What to say instead of starting a download that cannot fit, or nil
    /// when it fits, is already here, is copied from Meetfacts instead (a
    /// clone, which takes no room), or is not HoldFn's to fetch.
    static func shortfall(
        for model: TranscriptionModel, meetfacts: URL = ParakeetTranscriber.meetfactsModels,
        available: Int64? = ModelSpace.freeSpace
    ) -> String? {
        guard model.weightsURL != nil, !model.isDownloaded, !ParakeetTranscriber.meetfactsHas(model, in: meetfacts),
            let available, !fits(sizeMB: model.sizeMB, available: available)
        else { return nil }
        return ModelFailure.diskFull(size: ModelStatus.size(model))
    }

    /// At the load itself, before a download: one that cannot fit is not
    /// begun, whatever let the load start — a copy from Meetfacts refused
    /// after `shortfall` counted on it, or a take after `shortfall` said
    /// no. `ModelFailure` says it as disk full.
    static func checkRoom(for model: TranscriptionModel, available: Int64? = ModelSpace.freeSpace) throws {
        guard let available, !fits(sizeMB: model.sizeMB, available: available) else { return }
        throw CocoaError(.fileWriteOutOfSpace)
    }

    static var freeSpace: Int64? {
        try? FileManager.default.homeDirectoryForCurrentUser
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }
}

/// Back online: a return to a usable route from none, still there three
/// seconds on. `NWPathMonitor` reports every change of route — Wi-Fi
/// roaming, a VPN coming up — and only that one is news. Pure.
struct NetworkReturn {
    private var online: Bool?

    /// True when this update is the Mac coming back online.
    mutating func update(online now: Bool) -> Bool {
        defer { online = now }
        return online == false && now
    }
}

/// Calls `retry` when the Mac comes back online (`NetworkReturn`). Lives as
/// long as the process: the monitor's handler holds it.
@MainActor
final class DownloadRetry {
    static let settle: TimeInterval = 3
    private let monitor = NWPathMonitor()
    private var network = NetworkReturn()
    private var pending: DispatchWorkItem?

    func start(_ retry: @escaping @MainActor () -> Void) {
        monitor.pathUpdateHandler = { path in
            let online = path.status == .satisfied
            MainActor.assumeIsolated { self.update(online, retry) }
        }
        monitor.start(queue: .main)
    }

    private func update(_ online: Bool, _ retry: @escaping @MainActor () -> Void) {
        guard network.update(online: online) else {
            if !online { pending?.cancel() }
            return
        }
        pending?.cancel()
        let work = DispatchWorkItem { [self] in
            guard monitor.currentPath.status == .satisfied else { return }
            retry()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.settle, execute: work)
    }
}
