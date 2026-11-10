import Foundation

/// Live transcript preview for the overlay. While recording, periodically
/// re-transcribes the last `window` of the capture — enough context each
/// pass for the hypothesis to refine as you speak, instead of accumulating
/// chunk-boundary errors — and hands the text to the UI. Passes are
/// serialized by the transcriber actor. The pill shows two lines, a few
/// seconds of speech, so a pass over the whole take bought nothing for its
/// cost: at five minutes each one re-ran the model over all of it, and to an
/// oMLX server re-uploaded ~10 MB. The final transcription still gets the
/// whole take.
///
/// The final transcription must not wait behind a pass: on release `stop()`
/// cancels the one in flight — FluidAudio and WhisperKit both check for
/// cancellation between their model stages and at every decoder step, so
/// only a stage already running finishes (Whisper's encoder, up to about
/// 280 ms; a pass cancelled while decoding stops within ~5 ms) — passes
/// run at utility priority, below the final's, and none runs over silence,
/// so the pause before letting go leaves the engine idle for the final.
final class StreamingPreview {
    private var task: Task<Void, Never>?

    /// How much of the take each pass hears, in 16 kHz samples: more than
    /// the two lines the pill shows, even dictated slowly with pauses, so
    /// the window's clipped first word is never on show. Twenty seconds
    /// cost Parakeet 1.8x the CPU a pass for words trimmed away; at eight,
    /// slow speech no longer filled the two lines.
    static let window = 12 * 16_000

    /// What a pass transcribes: the newest `window` of the take.
    static func previewed(_ samples: [Float]) -> ArraySlice<Float> {
        samples.suffix(window)
    }

    /// Between passes: 0.6 s, and after each pass in a row that failed
    /// twice as long, up to ten seconds. An oMLX server that is down
    /// refuses at once, and was asked again every 0.6 s for the whole take.
    /// Pure.
    static func pause(afterFailures failures: Int) -> Duration {
        .milliseconds(min(600 << min(failures, 5), 10_000))
    }

    /// `snapshot` returns everything captured so far; it is polled from a
    /// background task, so it must be thread-safe.
    func start(
        snapshot: @escaping @Sendable () -> [Float],
        transcriber: any Transcriber,
        onText: @escaping @MainActor (String) -> Void
    ) {
        stop()
        task = Task.detached(priority: .utility) {
            let minTake = 16_000  // wait for >=1s of audio before the first pass
            let minNew = 8_000    // >=0.5s of new audio between passes
            var lastCount = 0
            var announced = false
            var failures = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pause(afterFailures: failures))
                if Task.isCancelled { break }
                // A pass would start the model loading — or join a first-run
                // download — and the take's own transcription waits for that.
                guard transcriber.isReady else { continue }
                let samples = snapshot()
                guard samples.count >= minTake, samples.count - lastCount >= minNew else {
                    continue
                }
                // Nothing said since the last pass — the pause before letting
                // go — would only redo the same words, and a pass still
                // running at release holds up the final transcription.
                let fresh = samples[min(lastCount, samples.count)...]
                guard MicLevel.of(peak: fresh.lazy.map(abs).max() ?? 0) != .silent else { continue }
                lastCount = samples.count
                do {
                    let text = try await transcriber.transcribe(Array(Self.previewed(samples)))
                    failures = 0
                    if !text.isEmpty, !Task.isCancelled {
                        if !announced {
                            announced = true
                            FileHandle.standardError.write(Data("preview live\n".utf8))
                        }
                        await onText(text)
                    }
                } catch is CancellationError {
                    // In-flight pass cancelled at take end — expected, not an error.
                } catch {
                    failures += 1
                    FileHandle.standardError.write(Data("preview pass failed: \(error)\n".utf8))
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
