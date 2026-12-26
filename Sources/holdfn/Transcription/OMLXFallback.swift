import Foundation
import Synchronization

/// The built-in Parakeet model, for a take oMLX could not transcribe. Called
/// for a finished take or a phone's recording, never by the live preview.
/// The chosen model stays as it is: the next take asks oMLX again.
enum OMLXFallback {
    /// oMLX's answer; or, when it fails, `backup`'s; or, when that fails or
    /// hears nothing too, oMLX's own error. With no `backup`, oMLX alone, as
    /// long as it takes.
    ///
    /// oMLX's 5 s status check runs beside the request, whose own timeout is
    /// 300 s for a cold model's sake. Unreachable there, or timed out twice in
    /// a row, `backup` starts beside the request, and the first to answer wins.
    /// Unreachable never ends the request: one dropped connection looks the
    /// same as no server, and with no server the request fails by itself.
    /// Timed out twice, the request gets `grace` more once `backup` has failed
    /// or heard nothing, then ends as timed out: later takes wait for this one.
    /// Any other answer means a server at work, which is waited for.
    /// A cancelled take never falls back.
    ///
    /// Not a task group, which would wait for the loser: Parakeet may not
    /// stop when cancelled.
    static func run<T: Collection & Sendable>(
        _ omlx: @escaping @Sendable () async throws -> T,
        status: @escaping @Sendable () async throws -> Void = { _ = try await OMLX.speechModels() },
        grace: Duration = .seconds(15),
        backup: (@Sendable () async throws -> T)?
    ) async throws -> (value: T, usedParakeet: Bool) {
        guard let backup else { return (try await omlx(), false) }
        let (events, ended) = AsyncStream.makeStream(of: Event<T>.self)
        let request = Task { _ = ended.yield(.omlx(await result(omlx))) }
        let check = Task {
            var down = await silence(status)
            if down == .timedOut { down = await silence(status) }
            if let down { ended.yield(.silent(down)) }
        }
        var parakeet: Task<Void, Never>?
        var lastWait: Task<Void, Error>?
        defer {
            request.cancel()
            check.cancel()
            parakeet?.cancel()
            lastWait?.cancel()
        }
        /// Why the request failed; nil while it may still answer.
        var trouble: OMLX.Trouble?
        var checkTimedOut = false
        var parakeetFailed = false
        for await event in events {
            try Task.checkCancellation()
            switch event {
            case .omlx(.success(let heard)):
                return (heard, false)
            case .omlx(.failure(let error)):
                guard let error = error as? OMLX.Trouble else { throw error }
                trouble = error
            case .silent(let why):
                checkTimedOut = why == .timedOut
            case .graceOver:
                throw OMLX.Trouble.timedOut
            case .parakeet(.success(let heard)) where !heard.isEmpty:
                return (heard, true)
            case .parakeet(let nothing):
                logStamped("  Parakeet failed too (\(nothing))")
                parakeetFailed = true
            }
            if parakeetFailed {
                if let trouble { throw trouble }
                if checkTimedOut {
                    lastWait = Task {
                        try await Task.sleep(for: grace)
                        ended.yield(.graceOver)
                    }
                }
            } else if parakeet == nil {
                logStamped("  oMLX \(trouble.map { "failed (\($0))" } ?? "is not answering") — transcribing with Parakeet")
                parakeet = Task { _ = ended.yield(.parakeet(await result(backup))) }
            }
        }
        // The stream ends only with the task that reads it.
        throw CancellationError()
    }

    /// What `run` waits for, in the order it happens.
    private enum Event<T: Sendable>: Sendable {
        case omlx(Result<T, Error>)
        /// The status check: unreachable, or timed out twice.
        case silent(OMLX.Trouble)
        case parakeet(Result<T, Error>)
        /// Parakeet had nothing, and the silent server's extra time is up.
        case graceOver
    }

    private static func result<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }

    /// Why the status check got no answer, or nil when a server is there.
    private static func silence(_ status: @Sendable () async throws -> Void) async -> OMLX.Trouble? {
        do {
            try await status()
        } catch let trouble as OMLX.Trouble where trouble == .unreachable || trouble == .timedOut {
            return trouble
        } catch {}
        return nil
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
