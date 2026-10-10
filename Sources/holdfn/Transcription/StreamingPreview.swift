import Foundation

/// Live transcript preview for the overlay. While recording, periodically
/// re-transcribes the entire capture buffer so far — full context each pass,
/// so the hypothesis refines as you speak instead of accumulating
/// chunk-boundary errors — and hands the text to the UI. Passes are
/// serialized by the transcriber actor, so the cadence adapts to model speed
/// on long takes, and the clean final decode on hotkey release simply queues
/// behind any in-flight pass.
final class StreamingPreview {
    private var task: Task<Void, Never>?

    /// `snapshot` returns everything captured so far; it is polled from a
    /// background task, so it must be thread-safe.
    func start(
        snapshot: @escaping @Sendable () -> [Float],
        transcriber: any Transcriber,
        onText: @escaping @MainActor (String) -> Void
    ) {
        stop()
        task = Task.detached {
            let minTake = 16_000  // wait for >=1s of audio before the first pass
            let minNew = 8_000    // >=0.5s of new audio between passes
            var lastCount = 0
            var announced = false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 600_000_000)
                if Task.isCancelled { break }
                let samples = snapshot()
                guard samples.count >= minTake, samples.count - lastCount >= minNew else {
                    continue
                }
                lastCount = samples.count
                do {
                    let text = try await transcriber.transcribe(samples)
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