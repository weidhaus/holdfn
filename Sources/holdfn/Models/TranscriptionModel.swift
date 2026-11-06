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

extension TranscriptionModel {
    /// Where this model's weights land once downloaded, or nil when they are
    /// not holdfn's to fetch.
    ///
    /// Both paths belong to the libraries that do the downloading, not to
    /// holdfn — WhisperKit's Hub default and FluidAudio's Application Support
    /// directory. Knowing them is what lets the settings window say whether a
    /// 1.6 GB model is already here, which is the one thing it could not say
    /// before: every row looked identical whether it was on disk or a long
    /// wait away.
    var weightsURL: URL? {
        let fm = FileManager.default
        switch engine {
        case .whisperKit:
            guard let whisperKitID else { return nil }
            return fm.homeDirectoryForCurrentUser
                .appendingPathComponent("Documents/huggingface/models/argmaxinc/whisperkit-coreml")
                .appendingPathComponent(whisperKitID)
        case .parakeet:
            // FluidAudio names the folder after the repo, minus "-coreml".
            let repo = id.hasSuffix("-v2") ? "parakeet-tdt-0.6b-v2" : "parakeet-tdt-0.6b-v3"
            guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)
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
    /// it again.
    func removeWeights() throws {
        guard let weightsURL, isDownloaded else { return }
        try FileManager.default.removeItem(at: weightsURL)
    }
}
