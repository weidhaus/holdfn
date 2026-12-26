import Foundation
import Synchronization

/// oMLX's fallback to Parakeet, with both models stood in for: no server, no
/// weights, nothing downloaded.
extension SelfTest {
    func omlxFallback(_ c: Checks) {
        fallbackOutcomes(c)
        fallbackStatus(c)
        fallbackCancelled(c)
        fallbackInstance(c)
        fallbackNote(c)
    }

    private typealias Work = @Sendable () async throws -> String

    /// One take, as text: who transcribed it, or the error it failed with.
    private func outcome(_ omlx: @escaping Work, status: @escaping @Sendable () async throws -> Void = {}, backup: Work?) -> String {
        let said = try? runBlocking { () -> String in
            do {
                let heard = try await OMLXFallback.run(omlx, status: status, backup: backup)
                return (heard.usedParakeet ? "parakeet: " : "omlx: ") + heard.value
            } catch {
                return "failed: \(error)"
            }
        }
        return said ?? "nothing"
    }

    private func fallbackOutcomes(_ c: Checks) {
        print("\nOMLXFallback.run")
        final class Backup: Sendable { let calls = Mutex(0) }
        let backup = Backup()
        let parakeet: Work = {
            backup.calls.withLock { $0 += 1 }
            return "spoken words"
        }
        c.expect(outcome({ "hello" }, backup: parakeet), "omlx: hello", "oMLX answers: its words")
        c.expect(backup.calls.withLock { $0 }, 0, "and Parakeet is not touched")

        let troubles: [OMLX.Trouble] = [
            .unreachable, .timedOut, .untrusted, .needsKey, .noStatus, .missing("m"),
            .badReply("oMLX returned 503"), .badReply("not enough memory to load m"), .badReply("oMLX's reply had no text"),
        ]
        var log = ""
        for trouble in troubles {
            var said = ""
            log += stderrText { said = outcome({ throw trouble }, backup: parakeet) }
            c.expect(said, "parakeet: spoken words", "\(trouble): Parakeet transcribes it")
        }
        c.expect([log.contains("not enough memory"), log.contains("spoken words")], [true, false],
                 "the log says why, never the words")
        c.expect(outcome({ throw OMLX.Trouble.timedOut }, backup: nil), "failed: timedOut", "no Parakeet here: oMLX's own error")
        var both = ""
        _ = stderrText { both = outcome({ throw OMLX.Trouble.unreachable }, backup: { throw TranscriberError.notLoaded }) }
        c.expect(both, "failed: unreachable", "Parakeet fails too: still oMLX's error")
    }

    private func fallbackStatus(_ c: Checks) {
        print("\nOMLXFallback.run — the status check beside the request")
        let silent: Work = {
            try await Task.sleep(for: .seconds(30))
            return "too late"
        }
        for trouble in [OMLX.Trouble.unreachable, .timedOut] {
            var said = ""
            let started = Date()
            _ = stderrText { said = outcome(silent, status: { throw trouble }, backup: { "hi" }) }
            c.expect([said, "\(Date().timeIntervalSince(started) < 5)"], ["parakeet: hi", "true"],
                     "status \(trouble): the wait ends early")
        }
        let slow: Work = {
            try await Task.sleep(for: .milliseconds(300))
            return "cold start"
        }
        c.expect(outcome(slow, backup: { "hi" }), "omlx: cold start", "a slow model on a server that answers is waited for")
        c.expect(outcome(slow, status: { throw OMLX.Trouble.noStatus }, backup: { "hi" }), "omlx: cold start",
                 "and on one too old to have a status")
        // A request that ignores being cancelled, and answers all the same.
        let late: Work = {
            await withCheckedContinuation { reply in
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { reply.resume() }
            }
            return "late"
        }
        var said = ""
        _ = stderrText { said = outcome(late, status: { throw OMLX.Trouble.timedOut }, backup: { "hi" }) }
        c.expect(said, "parakeet: hi", "a reply after that is ignored")
    }

    private func fallbackCancelled(_ c: Checks) {
        print("\nOMLXFallback.run — a cancelled take")
        final class Backup: Sendable { let calls = Mutex(0) }
        let backup = Backup()
        let ended = try? runBlocking { () -> String in
            let take = Task { () -> String in
                try await OMLXFallback.run(
                    {
                        // As `OMLX.send` reports a cancelled request.
                        do { try await Task.sleep(for: .seconds(30)) } catch { throw OMLX.Trouble.unreachable }
                        return "too late"
                    }, status: {},
                    backup: {
                        backup.calls.withLock { $0 += 1 }
                        return "hi"
                    }
                ).value
            }
            try? await Task.sleep(for: .milliseconds(50))
            take.cancel()
            do { return try await take.value } catch { return error is CancellationError ? "cancelled" : "\(error)" }
        }
        c.expect(ended, "cancelled", "ends as cancelled")
        c.expect(backup.calls.withLock { $0 }, 0, "and Parakeet is not touched")
    }

    private func fallbackInstance(_ c: Checks) {
        print("\nOMLXFallback.parakeet — one instance, let go once the chosen model works")
        struct Local: Transcriber {
            let modelID = "local"
            func warmUp() async throws {}
            func transcribe(_ audio: [Float]) async throws -> String { "local" }
        }
        guard let model = ModelRegistry.recommended() else { return c.expect("no model", "Parakeet", "the recommended model") }
        c.expect(model.engine, .parakeet, "the recommended model is the fallback")
        let first = OMLXFallback.parakeet(model)
        c.expect(OMLXFallback.parakeet(model) === first, true, "the next take reuses it")
        let heard = try? runBlocking { try await OMLXFallback.transcribe([], with: Local()).value }
        c.expect(heard, "local", "a built-in model transcribes alone")
        c.expect(OMLXFallback.parakeet(model) === first, false, "and the instance is gone")
        _ = try? runBlocking { try await OMLXFallback.transcribe([], with: Local()).value }
    }

    private func fallbackNote(_ c: Checks) {
        print("\nTakeSession.landedNote")
        let note = TakeSession.landedNote
        c.expect(note(nil, false, false), nil, "an ordinary take: no note")
        c.expect(note(nil, true, false), "Typed · oMLX unavailable, used Parakeet", "typed, and by what")
        c.expect(note(nil, true, true), "Copied, ⌘V · oMLX unavailable, used Parakeet", "or copied")
        c.expect(note(.timedOut, false, false), RephraseFallback.timedOut.line(), "Rephrase's own note as it was")
        c.expect(note(.timedOut, true, false), RephraseFallback.timedOut.line() + " · used Parakeet", "both in one note")
    }
}
