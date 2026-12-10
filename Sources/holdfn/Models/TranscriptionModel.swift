import Foundation

enum Engine: String {
    case whisperKit
    case parakeet
    /// Served by an oMLX server rather than downloaded by holdfn. The weights
    /// are somebody else's and so is the disk they sit on.
    case omlx
}

struct TranscriptionModel {
    let id: String
    let displayName: String
    let engine: Engine
    /// Engine-specific identifier (e.g. "openai_whisper-base.en" for WhisperKit).
    let whisperKitID: String?
    let sizeMB: Int
    let languages: [String]
    let recommended: Bool
    /// The model's own name, under the one people choose by: "Parakeet TDT
    /// 0.6B v3" is what it is, not what anyone asks for.
    var technicalName: String? = nil
}

/// Where HoldFn keeps the speech models it downloads for WhisperKit.
///
/// Its own folder, not the Hub's default ~/Documents/huggingface: iCloud
/// Drive's Desktop & Documents uploads a 1.6 GB model from there, Optimize
/// Storage evicts the weights while their folder still looks whole, and
/// reading ~/Documents asks for a permission dictation has no business
/// needing. Kept out of backups too: the weights are a download away.
enum ModelStore {
    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// WhisperKit's `downloadBase`. The Hub lays repositories out under it
    /// as it did under ~/Documents/huggingface: models/argmaxinc/…, models/openai/….
    static func whisperBase(home: URL = home) -> URL {
        home.appendingPathComponent(whisperBasePath)
    }

    static let whisperBasePath = "Library/Application Support/HoldFn/Models"

    /// Where the Hub put them before (`ModelMove`).
    static func legacyWhisperBase(home: URL = home) -> URL {
        home.appendingPathComponent("Documents/huggingface")
    }

    /// `whisperBase`, there and out of backups. Returns it.
    @discardableResult
    static func prepare(home: URL = home) throws -> URL {
        var base = whisperBase(home: home)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try base.setResourceValues(values)
        return base
    }
}

extension TranscriptionModel {
    /// A Whisper model's three folders under the Hub's `base`: its weights,
    /// the Hub's records of their download, and its tokenizer.
    struct HubFolders: Equatable {
        let weights: URL
        let cache: URL
        let tokenizer: URL
    }

    func hubFolders(base: URL) -> HubFolders? {
        guard engine == .whisperKit, let whisperKitID else { return nil }
        let repo = base.appendingPathComponent("models/argmaxinc/whisperkit-coreml")
        return HubFolders(
            weights: repo.appendingPathComponent(whisperKitID),
            cache: repo.appendingPathComponent(".cache/huggingface/download").appendingPathComponent(whisperKitID),
            tokenizer: base.appendingPathComponent("models/openai").appendingPathComponent(tokenizerName ?? whisperKitID))
    }

    /// The tokenizer WhisperKit fetches for this model, as the Hub names
    /// its folder: "openai_whisper-large-v3-v20240930_turbo" uses
    /// "whisper-large-v3". Pure.
    var tokenizerName: String? {
        guard let whisperKitID, whisperKitID.hasPrefix("openai_") else { return nil }
        return String(whisperKitID.dropFirst("openai_".count))
            .replacingOccurrences(of: #"-v\d{8}.*$"#, with: "", options: .regularExpression)
    }

    /// Where this model's weights land once downloaded, or nil when they are
    /// not holdfn's to fetch: HoldFn's own folder for WhisperKit
    /// (`ModelStore`), FluidAudio's Application Support directory for
    /// Parakeet. Knowing them is what lets the settings window say whether a
    /// 1.6 GB model is already here.
    var weightsURL: URL? {
        switch engine {
        case .whisperKit:
            return hubFolders(base: ModelStore.whisperBase())?.weights
        case .parakeet:
            // FluidAudio names the folder after the repo, minus "-coreml".
            let repo = id.hasSuffix("-v2") ? "parakeet-tdt-0.6b-v2" : "parakeet-tdt-0.6b-v3"
            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first
            else { return nil }
            return support.appendingPathComponent("FluidAudio/Models").appendingPathComponent(repo)
        case .omlx:
            return nil
        }
    }

    var isDownloaded: Bool {
        guard let weightsURL else { return false }
        return FileManager.default.fileExists(atPath: weightsURL.path)
    }

    /// Delete the weights. The model stays in the list — removing it is
    /// reclaiming disk, not hiding the model, and choosing it again downloads
    /// it again. Its record as HoldFn's download goes too: a copy another
    /// app puts in the old tree later is never taken for it (`ModelMove`,
    /// `Uninstall.modelFolders`).
    func removeWeights() throws {
        guard let weightsURL, isDownloaded else { return }
        try FileManager.default.removeItem(at: weightsURL)
        DownloadedModels.remove(id)
    }

    /// What a bulk clear would delete: HoldFn's own downloaded weights, none
    /// of them the model dictation is running on — deleting the in-use one
    /// would leave the next take waiting for a download. A served model has
    /// no weights of its own: the server's disk is not HoldFn's to clean.
    /// `keeping` adds the ones a clear must not touch either: the model
    /// downloading or loading now — its folder exists from the first byte,
    /// so it reads as downloaded — and the one the settings name, which is
    /// all there is to load after a failed first load.
    /// `downloaded` is a parameter so the rule is checkable without a disk.
    static func clearCandidates(
        _ models: [TranscriptionModel], active: String?, keeping: [String?] = [],
        downloaded: (TranscriptionModel) -> Bool = { $0.isDownloaded }
    ) -> [TranscriptionModel] {
        let kept = Set(([active] + keeping).compactMap { $0 })
        return models.filter { $0.engine != .omlx && !kept.contains($0.id) && downloaded($0) }
    }

    /// Downloaded, and HoldFn's to delete. Parakeet's folder is FluidAudio's
    /// shared one, which another app may have filled: only a download
    /// HoldFn recorded as its own counts, as in Uninstall.
    var isClearable: Bool {
        guard isDownloaded else { return false }
        return engine != .parakeet || DownloadedModels.read().contains(id)
    }
}

extension TranscriptionModel {
    /// 0...1 while this model's weights are arriving on disk; nil when it is
    /// not downloading or the size is unknown.
    ///
    /// The bytes under `weightsURL` against the registry's size, which is
    /// the size on disk. A file in transit counts too: FluidAudio streams it
    /// into a `.partial` beside where it lands, the Hub into an `.incomplete`
    /// under the repository's `.cache`, and either one means a download is
    /// under way. The loaders report no progress of their own.
    var downloadedFraction: Double? {
        guard sizeMB > 0 else { return nil }
        let arriving = Self.arriving(in: downloadFolders)
        return Self.downloadedFraction(bytes: arriving.bytes, expectedMB: sizeMB, inFlight: arriving.inFlight)
    }

    /// All of it on disk: no file in transit, none evicted to iCloud, and at
    /// least `downloadedAt` of the registry's size. The folder alone may be a
    /// download that stopped part way.
    var isWhole: Bool {
        guard isDownloaded else { return false }
        return Self.isWhole(Self.arriving(in: downloadFolders), sizeMB: sizeMB)
    }

    /// Pure.
    static func isWhole(_ arriving: (bytes: Int64, inFlight: Bool, evicted: Bool), sizeMB: Int) -> Bool {
        !arriving.inFlight && !arriving.evicted && Double(arriving.bytes) >= downloadedAt * Double(sizeMB) * 1_000_000
    }

    /// The weights' folder and, for the Hub, its download cache.
    private var downloadFolders: [URL] {
        if let hub = hubFolders(base: ModelStore.whisperBase()) { return [hub.weights, hub.cache] }
        return weightsURL.map { [$0] } ?? []
    }

    /// Weights at this share of the registry's size, with no file in
    /// transit, are a model on disk; below it, a download between files.
    static let downloadedAt = 0.9

    /// Pure. Never 100 % while it is still a download: the last file landing
    /// is the loader's to say.
    static func downloadedFraction(bytes: Int64, expectedMB: Int, inFlight: Bool) -> Double? {
        guard bytes > 0, expectedMB > 0 else { return nil }
        let fraction = Double(bytes) / (Double(expectedMB) * 1_000_000)
        guard inFlight || fraction < downloadedAt else { return nil }
        return min(fraction, 0.99)
    }

    /// Every file's bytes under `folders`, whether one is still arriving,
    /// and whether one is not on this Mac (`isLocal`).
    static func arriving(
        in folders: [URL], isLocal: (URL) -> Bool = TranscriptionModel.isLocal
    ) -> (bytes: Int64, inFlight: Bool, evicted: Bool) {
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey]
        var bytes: Int64 = 0
        var inFlight = false
        var evicted = false
        for folder in folders {
            guard let walk = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { continue }
            for case let url as URL in walk {
                guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true
                else { continue }
                bytes += Int64(values.fileSize ?? 0)
                if ["partial", "incomplete"].contains(url.pathExtension) { inFlight = true }
                if !isLocal(url) { evicted = true }
            }
        }
        return (bytes, inFlight, evicted)
    }

    /// The file's bytes are on this Mac: not evicted to iCloud (Optimize
    /// Mac Storage), which leaves a file of the same size with no data.
    /// Told by iCloud's status and the file system's dataless flag, never
    /// by the blocks it takes: an APFS-compressed or sparse file takes far
    /// fewer than its size, and is whole.
    static func isLocal(_ file: URL) -> Bool {
        var info = stat()
        guard stat(file.path, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else { return false }
        return (try? file.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]))?
            .ubiquitousItemDownloadingStatus != .notDownloaded
    }
}
