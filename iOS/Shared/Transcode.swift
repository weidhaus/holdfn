import AVFoundation
import Foundation

/// Meetfacts' `Transcode` (`Audio/Transcode.swift`), copied, plus the `.m4a`
/// export for sharing and imports.
///
/// Recording writes LPCM because it is the only format that survives the
/// process dying mid-recording: AAC in CAF keeps its packet table in a chunk
/// written on close. LPCM costs about four times the disk, so once a recording
/// has stopped cleanly and its meta.json is on disk, it is compressed in
/// place. A failure leaves the LPCM, larger but usable (§7).
enum Transcode {
    enum TranscodeError: Error { case empty, bufferAllocationFailed }

    /// Rewrite `url` as AAC. Returns false and leaves the original untouched
    /// if anything goes wrong.
    @discardableResult
    static func toAAC(_ url: URL) -> Bool {
        let temp = temp(for: url)
        do {
            // `encode` closes both files by returning: the AAC packet table
            // must be on disk before the file is moved into place.
            try encode(from: url, to: temp)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            storeLog.error("compression failed for \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public), keeping LPCM")
            return false
        }
    }

    /// Where `toAAC` writes before the move: `.mic.caf.aac.tmp`.
    static func temp(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).aac.tmp")
    }

    private static func encode(from url: URL, to temp: URL) throws {
        let source = try AVAudioFile(forReading: url)
        guard source.length > 0 else { throw TranscodeError.empty }

        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: source.fileFormat.sampleRate,
            AVNumberOfChannelsKey: source.fileFormat.channelCount,
        ]
        let out = try AVAudioFile(
            forWriting: temp, settings: settings,
            commonFormat: source.processingFormat.commonFormat,
            interleaved: source.processingFormat.isInterleaved)

        let chunk: AVAudioFrameCount = 16384
        while source.framePosition < source.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat, frameCapacity: chunk)
            else { throw TranscodeError.bufferAllocationFailed }
            try source.read(into: buffer)
            if buffer.frameLength == 0 { break }
            try out.write(from: buffer)
        }
    }

    /// Any audio or video AVFoundation reads, as an `.m4a`: AAC passed
    /// through when the source has it, else encoded (an LPCM CAF, an MP3, a
    /// video's other codec). Shared as Audio (§5.4) and how imports land.
    static func exportM4A(from source: URL, to destination: URL) async throws {
        try? FileManager.default.removeItem(at: destination)
        let asset = AVURLAsset(url: source)
        for preset in [AVAssetExportPresetPassthrough, AVAssetExportPresetAppleM4A] {
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            do {
                try await session.export(to: destination, as: .m4a)
                return
            } catch where preset == AVAssetExportPresetPassthrough {
                try? FileManager.default.removeItem(at: destination)
            }
        }
        throw CocoaError(.fileReadCorruptFile)
    }
}
