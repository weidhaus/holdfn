import ArgumentParser
import AVFoundation
import Foundation

/// Runs an audio file through a registered model on the exact code path the
/// daemon uses (TranscriberFactory → warmUp → transcribe), with no microphone
/// or accessibility permission required. Pairs with `parrot --dump-wav`, which
/// writes each capture to /tmp/parrot-last.wav.
struct Transcribe: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Transcribe an audio file through a registered model (debug)."
    )

    @Argument(help: "Audio file path (wav/aiff/m4a — anything AVAudioFile reads).")
    var path: String

    @Option(name: .long, help: "Model id to use. Defaults to the recommended model.")
    var model: String?

    @Flag(name: .long, help: "Simulate live dictation: stream the file into the preview loop and print each hypothesis (debug).")
    var live: Bool = false

    func run() throws {
        let chosen: TranscriptionModel
        if let id = model {
            guard let m = ModelRegistry.find(id) else {
                FileHandle.standardError.write(Data("unknown model: \(id)\n".utf8))
                FileHandle.standardError.write(Data("run `parrot models list` to see options.\n".utf8))
                throw ExitCode(1)
            }
            chosen = m
        } else {
            guard let m = ModelRegistry.recommended() else {
                FileHandle.standardError.write(Data("no models registered\n".utf8))
                throw ExitCode(1)
            }
            chosen = m
        }

        let samples = try AudioFileLoader.load16kMono(path: path)
        let seconds = Double(samples.count) / AudioCapture.targetSampleRate
        FileHandle.standardError.write(Data(
            String(format: "loaded %.2fs of audio · model: %@\n", seconds, chosen.id).utf8
        ))

        let transcriber = TranscriberFactory.make(for: chosen)
        let live = self.live
        let text = try runBlocking { () -> String in
            try await transcriber.warmUp()
            if live {
                await Self.simulateLive(samples: samples, transcriber: transcriber)
            }
            let started = Date()
            let out = TextCleaner.removeFillers(try await transcriber.transcribe(samples))
            let polished = VocabularyCorrector()?.correct(out) ?? out
            FileHandle.standardError.write(
                Data(String(format: "→ %.2fs\n", Date().timeIntervalSince(started)).utf8))
            return polished
        }
        print(text)
    }

    /// Drive the daemon's exact preview loop against a growing buffer, as if
    /// the file were being spoken (fed at ~3x real time). Hypotheses print to
    /// stderr — verifies the streaming path with no microphone or overlay.
    /// Lock-guarded stand-in for AudioCapture's growing sample buffer: the
    /// preview polls it from a detached task while the feeder appends here.
    private final class FedBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var samples: [Float] = []

        func append(_ more: ArraySlice<Float>) {
            lock.lock()
            defer { lock.unlock() }
            samples.append(contentsOf: more)
        }

        func snapshot() -> [Float] {
            lock.lock()
            defer { lock.unlock() }
            return samples
        }
    }

    private static func simulateLive(samples: [Float], transcriber: any Transcriber) async {
        let fed = FedBuffer()
        let preview = StreamingPreview()
        preview.start(
            snapshot: { fed.snapshot() },
            transcriber: transcriber
        ) { text in
            FileHandle.standardError.write(Data("preview → \(text)\n".utf8))
        }
        let chunk = 8_000  // 0.5s of audio every 0.15s
        var i = 0
        while i < samples.count {
            let end = min(i + chunk, samples.count)
            fed.append(samples[i..<end])
            i = end
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        // Let a final pass land on the complete buffer before tearing down.
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        preview.stop()
    }
}