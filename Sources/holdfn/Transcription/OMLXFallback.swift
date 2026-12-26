import Foundation
import Synchronization

/// The built-in Parakeet model, for a take oMLX could not transcribe. Called
/// for a finished take or a phone's recording, never by the live preview.
/// The chosen model stays as it is: the next take asks oMLX again.
enum OMLXFallback {
    /// oMLX's answer; or, when it fails, `backup`'s; or, when that fails too,
    /// oMLX's own error. With no `backup`, oMLX alone, as long as it takes.
    ///
    /// oMLX's 5 s status check runs beside the request, whose own timeout is
    /// 300 s for a cold model's sake. Unreachable or timed out there ends the
    /// wait. Any other answer means a server at work, which is waited for.
    /// A cancelled take never falls back.
    static func run<T: Sendable>(
        _ omlx: @escaping @Sendable () async throws -> T,
        status: @escaping @Sendable () async throws -> Void = { _ = try await OMLX.speechModels() },
        backup: (@Sendable () async throws -> T)?
    ) async throws -> (value: T, usedParakeet: Bool) {
        guard let backup else { return (try await omlx(), false) }
        let trouble: OMLX.Trouble
        do {
            return (try await answer(omlx, status: status), false)
        } catch let error as OMLX.Trouble {
            trouble = error
        }
        // A cancelled request arrives as `.unreachable` (`OMLX.send`).
        try Task.checkCancellation()
        logStamped("  oMLX failed (\(trouble)) — transcribing with Parakeet")
        do {
            return (try await backup(), true)
        } catch {
            try Task.checkCancellation()
            logStamped("  Parakeet failed too (\(error))")
            throw trouble
        }
    }

    /// The group returns one value, so a reply after the status check has
    /// ended the wait is dropped, and its request cancelled.
    private static func answer<T: Sendable>(
        _ omlx: @escaping @Sendable () async throws -> T, status: @escaping @Sendable () async throws -> Void
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T?.self) { group in
            defer { group.cancelAll() }
            group.addTask { try await omlx() }
            group.addTask {
                do {
                    try await status()
                } catch let trouble as OMLX.Trouble where trouble == .unreachable || trouble == .timedOut {
                    throw trouble
                } catch {}
                return nil
            }
            while let ended = try await group.next() {
                if let reply = ended { return reply }
            }
            throw CancellationError()
        }
    }

    /// Parakeet Multilingual, when all of it is on disk: a take never waits
    /// for a download.
    static var model: TranscriptionModel? {
        guard let model = ModelRegistry.recommended(), model.engine == .parakeet, model.isWhole else { return nil }
        return model
    }

    /// A finished take, by the chosen model or the fallback.
    static func transcribe(
        _ samples: [Float], with chosen: any Transcriber
    ) async throws -> (value: String, usedParakeet: Bool) {
        guard chosen is OMLXTranscriber else {
            release()
            return (try await chosen.transcribe(samples), false)
        }
        var backup: (@Sendable () async throws -> String)?
        if let model { backup = { try await Self.parakeet(model).transcribe(samples) } }
        let heard = try await run({ try await chosen.transcribe(samples) }, backup: backup)
        if !heard.usedParakeet { release() }
        return heard
    }

    private static let loaded = Mutex<ParakeetTranscriber?>(nil)

    /// The one instance takes share, made on first need and kept for as long
    /// as oMLX is down.
    static func parakeet(_ model: TranscriptionModel) -> ParakeetTranscriber {
        loaded.withLock { kept -> ParakeetTranscriber in
            let parakeet = kept ?? ParakeetTranscriber(model: model, mayDownload: false)
            kept = parakeet
            return parakeet
        }
    }

    /// The chosen model works again, so Parakeet's memory goes back. Only the
    /// reference is dropped: a take still being transcribed keeps its own.
    private static func release() {
        loaded.withLock { $0 = nil }
    }
}
