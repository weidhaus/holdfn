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
            return "macOS did not let HoldFn save it. If HoldFn asked to use your Documents folder, allow it in System Settings › Privacy & Security › Files & Folders, then try again."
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
    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HoldFn/downloaded-models.json")

    /// Two models may finish loading at once.
    private static let lock = NSLock()

    static func read(at url: URL = url) -> Set<String> {
        guard let data = try? Data(contentsOf: url), let ids = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(ids)
    }

    static func add(_ id: String, at url: URL = url) {
        lock.withLock {
            var ids = read(at: url)
            guard ids.insert(id).inserted, let data = try? JSONEncoder().encode(ids.sorted()) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Room for a model before it is downloaded.
enum ModelSpace {
    /// Its size, and a fifth again for what is in flight beside it. Pure.
    static func fits(sizeMB: Int, available: Int64) -> Bool {
        available >= Int64(sizeMB) * 1_200_000
    }

    /// What to say instead of starting a download that cannot fit, or nil
    /// when it fits, is already here, or is not HoldFn's to fetch.
    static func shortfall(for model: TranscriptionModel) -> String? {
        guard model.weightsURL != nil, !model.isDownloaded,
            let available = try? FileManager.default.homeDirectoryForCurrentUser
                .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                .volumeAvailableCapacityForImportantUsage,
            !fits(sizeMB: model.sizeMB, available: available)
        else { return nil }
        return ModelFailure.diskFull(size: ModelStatus.size(model))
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
