import Foundation
import Synchronization

/// oMLX's fallback to Parakeet, with both models stood in for: no server, no
/// weights, nothing downloaded.
extension SelfTest {
    func omlxFallback(_ c: Checks) {
        fallbackOutcomes(c)
        fallbackStatus(c)
        fallbackBeside(c)
        fallbackQueue(c)
        fallbackCancelled(c)
        fallbackInstance(c)
        fallbackNote(c)
    }

    private typealias Work = @Sendable () async throws -> String

    /// One take, as text: who transcribed it, or the error it failed with.
    private func outcome(
        _ omlx: @escaping Work, status: @escaping @Sendable () async throws -> Void = {}, grace: Duration = .seconds(15), backup: Work?
    ) -> String {
        let said = try? runBlocking { () -> String in
            do {
                let heard = try await OMLXFallback.run(omlx, status: status, grace: grace, backup: backup)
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
        _ = stderrText { both = outcome({ throw OMLX.Trouble.unreachable }, backup: { "" }) }
        c.expect(both, "failed: unreachable", "Parakeet hears nothing: a failed backup, so oMLX's error too")
        c.expect(outcome({ "" }, backup: parakeet), "omlx: ", "oMLX hears nothing: that is its answer")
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
                     "status \(trouble): Parakeet does not wait for the request to fail")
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

    /// oMLX's status check times out twice or finds no server: both
    /// transcribe, the first to answer is used, and the other is cancelled.
    private func fallbackBeside(_ c: Checks) {
        print("\nOMLXFallback.run — Parakeet beside a silent oMLX")
        final class Count: Sendable {
            let value = Mutex(0)
            @discardableResult func up() -> Int { value.withLock { $0 += 1; return $0 } }
        }
        let timedOut: @Sendable () async throws -> Void = { throw OMLX.Trouble.timedOut }
        let slow: Work = {
            try await Task.sleep(for: .milliseconds(300))
            return "at last"
        }
        let fails: Work = { throw TranscriberError.notLoaded }
        let hearsNothing: Work = { "" }
        /// 30 s of work that counts being cancelled.
        func long(_ cancelled: Count) -> Work {
            {
                do { try await Task.sleep(for: .seconds(30)) } catch {
                    cancelled.up()
                    throw OMLX.Trouble.unreachable
                }
                return "too late"
            }
        }
        /// The loser hears of it on another thread, a moment later.
        func cancelledOnce(_ count: Count) -> Bool {
            for _ in 0..<200 where count.value.withLock({ $0 }) == 0 { usleep(10_000) }
            return count.value.withLock { $0 } == 1
        }
        var said = ""

        let checks = Count(), backups = Count()
        _ = stderrText {
            said = outcome(slow, status: { if checks.up() == 1 { throw OMLX.Trouble.timedOut } }, backup: {
                backups.up()
                return "hi"
            })
        }
        c.expect(said, "omlx: at last", "one slow status reply: a busy server is waited for")
        c.expect([checks.value.withLock { $0 }, backups.value.withLock { $0 }], [2, 0], "asked twice, and Parakeet is not touched")

        let omlxCancelled = Count()
        _ = stderrText { said = outcome(long(omlxCancelled), status: timedOut, backup: { "hi" }) }
        c.expect(said, "parakeet: hi", "Parakeet answers first: its words")
        c.expect(cancelledOnce(omlxCancelled), true, "and oMLX is cancelled")

        for trouble in [OMLX.Trouble.unreachable, .timedOut] {
            let parakeetCancelled = Count()
            _ = stderrText { said = outcome(slow, status: { throw trouble }, backup: long(parakeetCancelled)) }
            c.expect(said, "omlx: at last", "status \(trouble), oMLX answers first: its words")
            c.expect(cancelledOnce(parakeetCancelled), true, "and Parakeet is cancelled")

            for (backup, label) in [(fails, "fails"), (hearsNothing, "hears nothing")] {
                _ = stderrText { said = outcome(slow, status: { throw trouble }, backup: backup) }
                c.expect(said, "omlx: at last", "status \(trouble), Parakeet \(label): oMLX still has time to answer")
            }
        }
        for (backup, label) in [(fails, "fails"), (hearsNothing, "hears nothing")] {
            let requestCancelled = Count()
            let started = Date()
            _ = stderrText { said = outcome(long(requestCancelled), status: timedOut, grace: .milliseconds(100), backup: backup) }
            c.expect([said, "\(Date().timeIntervalSince(started) < 5)"], ["failed: timedOut", "true"],
                     "Parakeet \(label) and oMLX stays silent: the take ends soon after")
            c.expect(cancelledOnce(requestCancelled), true, "and oMLX is cancelled")
        }
        _ = stderrText {
            said = outcome(slow, status: { throw OMLX.Trouble.unreachable }, grace: .milliseconds(1), backup: hearsNothing)
        }
        c.expect(said, "omlx: at last", "a dropped status check never ends the request")
        let broken: Work = {
            try await Task.sleep(for: .milliseconds(100))
            throw OMLX.Trouble.badReply("oMLX returned 503")
        }
        _ = stderrText { said = outcome(broken, status: timedOut, backup: { throw TranscriberError.notLoaded }) }
        c.expect(said, "failed: badReply(\"oMLX returned 503\")", "both fail: oMLX's error")
        _ = stderrText { said = outcome(broken, status: timedOut, backup: slow) }
        c.expect(said, "parakeet: at last", "oMLX fails while Parakeet works: Parakeet is waited for")
    }

    /// The fallback's load behind another Parakeet model's, with neither.
    private func fallbackQueue(_ c: Checks) {
        print("\nParakeetTranscriber.oneAtATime — no wait behind a download")
        /// Loads while another takes 300 ms.
        func load(behindDownload: Bool, waits: Bool) -> String {
            let said = try? runBlocking { () -> String in
                let (started, start) = AsyncStream.makeStream(of: Void.self)
                let ahead = Task {
                    try await ParakeetTranscriber.oneAtATime(downloads: behindDownload) {
                        start.finish()
                        try await Task.sleep(for: .milliseconds(300))
                    }
                }
                for await _ in started {}
                let mine: String
                do {
                    mine = try await ParakeetTranscriber.oneAtATime(downloads: false, waitsForDownloads: waits) { "loaded" }
                } catch { mine = "\(error)" }
                try await ahead.value
                return mine
            }
            return said ?? "nothing"
        }
        c.expect(load(behindDownload: true, waits: false), "notLoaded", "the fallback fails rather than wait for a download")
        c.expect(load(behindDownload: false, waits: false), "loaded", "but waits its turn behind a load from disk")
        c.expect(load(behindDownload: true, waits: true), "loaded", "and the chosen model waits for either")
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
        c.expect(note(nil, false), nil, "an ordinary take: no note")
        c.expect(note(nil, true), "Typed · oMLX unavailable, used Parakeet", "typed, and by what")
        c.expect(note(.timedOut, false), RephraseFallback.timedOut.line(), "Rephrase's own note as it was")
        c.expect(note(.timedOut, true), RephraseFallback.timedOut.line() + " · used Parakeet", "both in one note")

        print("\nTakeSession.typedLine — whose note it is")
        let line = { (note: String, earlier: Bool) in
            TakeSession.typedLine(note, earlier: earlier)
        }
        c.expect(line("Typed · oMLX unavailable, used Parakeet", false), "Typed · oMLX unavailable, used Parakeet",
                 "the newest take's note as it is")
        c.expect(line("Typed · oMLX unavailable, used Parakeet", true), "Earlier take: Typed · oMLX unavailable, used Parakeet",
                 "an earlier take's names it, a command's too")

        print("\nTakeSession.lastWord — why nothing was typed stays, and Parakeet after it")
        let parakeet = TakeSession.aside(nil, usedParakeet: true)
        let word = { (delivery: TakeSession.Delivery, aside: String?) in
            TakeSession.lastWord(delivery: delivery, aside: aside)
        }
        c.expect(word(.focusMoved(copied: true), parakeet), .ready("Focus moved · copied, ⌘V · oMLX unavailable, used Parakeet"),
                 "copied: the reason, then by what")
        c.expect(word(.notEditable(copied: false), parakeet), .failed("No text field · nothing typed · oMLX unavailable, used Parakeet"),
                 "and when the copy failed")
        c.expect(word(.focusMoved(copied: true), TakeSession.aside(.timedOut, usedParakeet: true)),
                 .ready("Focus moved · copied, ⌘V · rephrasing took too long · used Parakeet"), "with Rephrase's reason between")
        c.expect(word(.focusMoved(copied: true), nil), .ready("Focus moved · copied, ⌘V"), "an ordinary take's pill as it was")
        c.expect(word(.typed, parakeet), nil, "a typed take has no pill: its note says it")
        let tip = TakeSession.pasteTipMayFollow
        c.expect([tip(.typed, nil), tip(.typed, note(nil, true)), tip(.focusMoved(copied: true), nil)], [true, false, false],
                 "the paste tip replaces neither a note nor the reason")

        print("\nTakeSession.lastWord — a command's")
        let command = { (note: RecordingOverlay.State) in
            TakeSession.lastWord(note, delivery: .typed, aside: parakeet)
        }
        c.expect(command(.failed("Command: x · nothing changed")),
                 .failed("Command: x · nothing changed · oMLX unavailable, used Parakeet"), "failed or fell back")
        c.expect(command(.ready("Not replaced: x · result copied, ⌘V")),
                 .ready("Not replaced: x · result copied, ⌘V · oMLX unavailable, used Parakeet"), "held back or copied")
        c.expect(TakeSession.earlierLine(.focusMoved(copied: true), stillOnClipboard: true)?.adding(parakeet),
                 .ready("Earlier take: Focus moved · copied, ⌘V · oMLX unavailable, used Parakeet"), "or under a newer take")
    }
}
