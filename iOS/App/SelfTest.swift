#if DEBUG
import AVFoundation
import Foundation

/// `-HoldFnSelfTest YES` (Debug): the engine's logic, checked where the
/// transcriber and Apple's model are not, the Simulator (§8.5). One line per
/// check, then the app exits 0 or 1. Meetfacts' `selftest` pattern: Chronato's
/// iPhone project has no test target.
///
///     xcrun simctl launch --console-pty <udid> com.holdfn.HoldFn -HoldFnSelfTest YES
@MainActor
enum SelfTest {
    static func runAndExit() {
        Task {
            let checks = Checks()
            let dir = URL.temporaryDirectory.appending(path: "selftest-\(UUID().uuidString)", directoryHint: .isDirectory)
            do {
                try metaKeys(checks)
                try store(checks, base: dir.appending(path: "store"))
                consent(checks)
                try recovery(checks, root: dir.appending(path: "recover"))
                try transcriptAndRules(checks)
                parakeet(checks)
                summaryParsing(checks)
                await summarizer(checks)
                try await audio(checks, dir: dir.appending(path: "audio"))
                fixtures(checks)
                await search(checks)
                await recorder(checks, base: dir.appending(path: "take"))
            } catch {
                checks.expect("threw \(error)", "no error", "a check threw")
            }
            print(checks.failures == 0 ? "SELFTEST PASSED (\(checks.count) checks)" : "SELFTEST FAILED: \(checks.failures) of \(checks.count)")
            // Here, not in a defer: exit() never returns to run one.
            try? FileManager.default.removeItem(at: dir)
            exit(checks.failures == 0 ? 0 : 1)
        }
    }

    // MARK: meta.json

    private static func metaKeys(_ c: Checks) throws {
        print("\nmeta.json")
        let started = Date(timeIntervalSince1970: 1_791_000_000)
        let meta = Meta(started: started, ended: started.addingTimeInterval(192), durationSeconds: 192, kind: .conversation,
                        locale: Language.german.rawValue, interrupted: .init(atMs: 191_500, reason: .call),
                        consent: .init(confirmedAt: started, language: Ask.sie.rawValue, wording: Ask.sie.question),
                        recovered: true, sourceName: "a.m4a")
        let json = try JSONSerialization.jsonObject(with: Store.encoder.encode(meta)) as? [String: Any] ?? [:]
        c.expect(json["started"] as? String, "2026-10-03T04:00:00Z", "started is ISO 8601, as Meetfacts writes it")
        c.expect(json["duration_seconds"] as? Int, 192, "duration_seconds")
        c.expect((json["files"] as? [String: String])?["mic"], "mic.caf", "files.mic")
        let interrupted = json["interrupted"] as? [String: Any]
        c.expect(interrupted?["at_ms"] as? Int, 191_500, "interrupted.at_ms")
        c.expect(interrupted?["reason"] as? String, "call", "interrupted.reason")
        c.expect((json["consent"] as? [String: Any])?["confirmed_at"] is String, true, "consent.confirmed_at")
        c.expect(json["source_name"] as? String, "a.m4a", "source_name")
        c.expect(json["transcribe_error"] == nil, true, "no failure key without a failure")

        let meetfacts = #"{"started":"2026-09-15T14:32:00Z","ended":"2026-09-15T15:02:00Z","duration_seconds":1800,"files":{"mic":"mic.caf","system":"system.caf"},"start_offset_ms":{"mic":0,"system":12}}"#
        let read = try Store.decoder.decode(Meta.self, from: Data(meetfacts.utf8))
        c.expect(read.durationSeconds, 1800, "a Meetfacts meta.json reads")
        c.expect(read.kind, nil, "with no HoldFn keys")
    }

    // MARK: Store

    private static func store(_ c: Checks, base: URL) throws {
        print("\nStore")
        let root = Store.recordings(in: base)
        let minute = Date(timeIntervalSince1970: 1_791_000_000)
        let a = try Store.create(in: root, meta: Meta(started: minute, ended: minute, locale: "de-DE"))
        let b = try Store.create(in: root, meta: Meta(started: minute, ended: minute, locale: "en-US"))
        let later = try Store.create(in: root, meta: Meta(started: minute.addingTimeInterval(120), ended: minute, locale: "de-DE"))
        c.expect(b.lastPathComponent, a.lastPathComponent + "-2", "a second recording in the same minute is suffixed")
        c.expect(Store.list(root).map(\.id), [later, b, a].map(\.lastPathComponent), "newest first")

        var recording = try c.unwrap(Store.load(a))
        c.expect(recording.title.hasPrefix("Recording "), true, "untitled: Recording and the time")
        try MeetingSummary(title: "Ideen", overview: "x").write(to: a, title: "Ideen")
        recording = try c.unwrap(Store.load(a))
        c.expect(recording.title, "Ideen", "the summary's title next")
        try Store.rename(a, to: "  Mein Name ")
        c.expect(try c.unwrap(Store.load(a)).title, "Mein Name", "the user's name first, trimmed")
        try Store.rename(a, to: "")
        c.expect(Store.name(in: a), nil, "an empty name removes name.txt")

        try Transcriber.transcript([.init(speaker: "", start_ms: 0, end_ms: 1000, text: "Hallo")], language: .german)
            .write(to: a, title: "x")
        try Store.reset(a, transcript: true, locale: .english)
        recording = try c.unwrap(Store.load(a))
        c.expect([recording.hasTranscript, recording.summary != nil], [false, false], "Transcribe Again removes transcript and summary")
        c.expect(recording.language, .english, "and takes the new language")

        let now = Date()
        try Store.moveToDeleted(a, base: base, now: now.addingTimeInterval(-29 * 24 * 3600))
        try Store.moveToDeleted(b, base: base, now: now.addingTimeInterval(-31 * 24 * 3600))
        c.expect(Store.list(root).count, 1, "Delete leaves the Library")
        c.expect(Store.list(Store.deleted(in: base)).count, 2, "into Recently Deleted")
        Store.purgeDeleted(base: base, now: now)
        let left = Store.list(Store.deleted(in: base))
        c.expect(left.map(\.id), [a.lastPathComponent], "30 days later it is removed, not before")
        try Store.restore(try c.unwrap(left.first).dir, base: base)
        c.expect(Store.list(root).count, 2, "Recover brings it back")
        c.expect(Store.list(root).last?.meta.deletedAt, nil, "without its deletion date")

        c.expect(Store.minutesLeft(free: Store.stopBelow + Store.bytesPerHour), nil, "an hour left: no warning")
        c.expect(Store.minutesLeft(free: Store.stopBelow + Store.bytesPerHour / 2), 30, "N = 60 × (free − 200 MB) ÷ 115 MB")
        c.expect(Store.minutesLeft(free: 100_000_000), 0, "never negative")
    }

    // MARK: Consent

    /// §4's rule follows `Ask.isEnabled`: on, a conversation needs Everyone
    /// Agreed's record; off (the owner's choice, 2026-10-10), it starts at the tap.
    private static func consent(_ c: Checks) {
        print("\nConsent (§4), \(Ask.isEnabled ? "on" : "switched off")")
        c.expect(Engine.mayStart(.conversation, consent: nil), !Ask.isEnabled, "a conversation without a consent record starts only with the step off")
        c.expect(Engine.mayStart(.note, consent: nil), true, "a note as before")
        let convs = Engine.fixture(.ready).recordings.filter { $0.meta.kind == .conversation }
        c.expect(!convs.isEmpty && convs.allSatisfy { ($0.meta.consent != nil) == Ask.isEnabled }, true, "fixture conversations carry consent only with the step on")
    }

    // MARK: Recovery

    private static func recovery(_ c: Checks, root: URL) throws {
        print("\nRecovery")
        let started = Date(timeIntervalSince1970: 1_791_000_000)
        let crashed = try Store.create(in: root, meta: Meta(started: started, kind: .conversation, locale: "de-DE"))
        try sine(seconds: 1.5, to: crashed.appending(path: "mic.caf"))
        Store.recover(crashed, before: started)
        c.expect(Store.readMeta(crashed)?.ended, nil, "a take this process started is left alone")
        Store.recover(crashed)
        let meta = try c.unwrap(Store.readMeta(crashed))
        c.expect(meta.recovered, true, "a take with audio and no `ended` is recovered")
        c.expect(meta.durationSeconds, 1, "its length is the audio's")
        c.expect(meta.ended.map { Int($0.timeIntervalSince(started)) }, 1, "ended where the audio ends")
        c.expect(meta.kind, .conversation, "kind and language survive")
        c.expect(formatID(crashed.appending(path: "mic.caf")), kAudioFormatMPEG4AAC, "and compressed to AAC, as after a clean stop")

        let shell = try Store.create(in: root, meta: Meta(started: started.addingTimeInterval(60), locale: "de-DE"))
        Store.recover(shell)
        c.expect(FileManager.default.fileExists(atPath: shell.path), false, "a start that never got audio is removed")

        let named = try Store.create(in: root, meta: Meta(started: started.addingTimeInterval(120), locale: "de-DE"))
        FileManager.default.createFile(atPath: named.appending(path: "mic.caf").path, contents: Data())
        try Store.rename(named, to: "Keep me")
        Store.recover(named)
        c.expect(FileManager.default.fileExists(atPath: named.path), true, "a folder with anything else in it is left alone")

        let bare = root.appending(path: "2026.10.03-1500", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bare, withIntermediateDirectories: true)
        try sine(seconds: 1, to: bare.appending(path: "mic.caf"))
        Store.recover(bare)
        c.expect(Store.readMeta(bare)?.recovered, true, "a folder with audio and no meta.json gets one")
        c.expect(Store.readMeta(bare)?.started, Store.date(fromFolderName: "2026.10.03-1500"), "started from its name")

        let finished = try Store.create(in: root, meta: Meta(started: started, ended: started, durationSeconds: 7, locale: "de-DE"))
        Store.recover(finished)
        c.expect(Store.readMeta(finished)?.recovered, nil, "a finished recording is untouched")

        // Killed while compressing: the temporary file and the LPCM are left.
        let audio = finished.appending(path: "mic.caf")
        try sine(seconds: 1, to: audio)
        FileManager.default.createFile(atPath: Transcode.temp(for: audio).path, contents: Data("half".utf8))
        Store.recover(finished)
        c.expect(FileManager.default.fileExists(atPath: Transcode.temp(for: audio).path), false, "a compression's leftover is removed")
        c.expect(formatID(audio), kAudioFormatMPEG4AAC, "and the LPCM compressed again")

        // Acceptance 8: killed after a call stopped the take. The interruption
        // wrote meta.json (ended, interrupted: call) before the kill, so the
        // call finished the take: Stopped by a call, not Recovered.
        let byCall = try Store.create(in: root, meta: Meta(started: started.addingTimeInterval(180), ended: started.addingTimeInterval(181),
                                                           durationSeconds: 1, locale: "de-DE", interrupted: .init(atMs: 1_000, reason: .call)))
        let callAudio = byCall.appending(path: "mic.caf")
        try sine(seconds: 1, to: callAudio)
        FileManager.default.createFile(atPath: Transcode.temp(for: callAudio).path, contents: Data("half".utf8))
        Store.recover(byCall)
        c.expect(Store.readMeta(byCall)?.recovered, nil, "killed after a call stopped it: not Recovered")
        c.expect(Store.readMeta(byCall)?.interrupted?.reason, .call, "but Stopped by a call")
        c.expect(formatID(callAudio), kAudioFormatMPEG4AAC, "with its audio up to the call")
    }

    // MARK: Transcript and rules

    private static func transcriptAndRules(_ c: Checks) throws {
        print("\nTranscript and rules")
        let transcript = Transcriber.transcript([.init(speaker: "", start_ms: 42_000, end_ms: 45_000, text: "Und dann")], language: .german)
        c.expect(transcript.rendered(title: "T").contains("**[0:42]** Und dann"), true, "a line without a speaker is its time and words")
        c.expect(Transcript.clock(3_723_000), "1:02:03", "h:mm:ss past an hour")
        c.expect(Store.preview(of: Transcript(engine: "", model: "", created_at: "", segments: [.init(speaker: "", start_ms: 0, end_ms: 0, text: String(repeating: "a", count: 400))])).count,
                 160, "the Library's preview is about two lines")

        func live(_ reason: StopReason = .user, background: Bool = false, failed: Bool = false, parakeet: Bool = false) -> Bool {
            Engine.liveIsTranscript(reason: reason, wentBackground: background, previewFailed: failed, parakeetDownloaded: parakeet)
        }
        c.expect(live(), true, "before Parakeet, a foreground take: the live text is the transcript")
        c.expect(live(.call), false, "not after an interruption")
        c.expect(live(background: true), false, "not after the background")
        c.expect(live(failed: true), false, "not without a live preview throughout")
        c.expect(live(parakeet: true), false, "with Parakeet downloaded, Parakeet writes it")
        c.expect([LivePreview.spaced("Welt", after: "Hallo"), LivePreview.spaced(" Welt", after: "Hallo"), LivePreview.spaced("Hallo", after: "")],
                 [" Welt", " Welt", "Hallo"], "live words never run together")

        var r = Recording(dir: URL(filePath: "/x"), meta: Meta(started: .now, ended: .now, durationSeconds: 119, locale: "de-DE"), preview: "Hallo")
        c.expect(r.wantsSummary(automatically: true, requested: false), false, "under 2 minutes: not automatically")
        c.expect(r.wantsSummary(automatically: true, requested: true), true, "but when Summarise is tapped")
        r.meta.durationSeconds = 120
        c.expect(r.wantsSummary(automatically: true, requested: false), true, "2 minutes or more: automatically")
        c.expect(r.wantsSummary(automatically: false, requested: false), false, "unless Summarise Automatically is off")
        r.meta.summaryError = "x"
        c.expect(r.wantsSummary(automatically: true, requested: false), false, "a failure waits for Try Again")
        r.meta.summaryError = nil
        r.preview = ""
        c.expect(r.wantsSummary(automatically: true, requested: true), false, "no speech, nothing to summarise")
        c.expect(Ask.default(for: .german), .sie, "the consent wording follows the language")
    }

    // MARK: Parakeet

    /// §8.2's engine rules, the language, words into lines and lines into
    /// speakers: the pure parts, as the models don't run here reliably.
    private static func parakeet(_ c: Checks) {
        print("\nParakeet, language, speakers (§8.2)")
        func route(again: Bool = false, parakeet: Bool, apple: SpeechModel.Status?) -> Engine.Route? {
            Engine.route(again: again, language: .german, parakeet: parakeet, apple: apple)
        }
        c.expect(route(parakeet: true, apple: .downloaded), .parakeet, "Parakeet downloaded: Parakeet")
        c.expect(route(parakeet: true, apple: nil), .parakeet, "also without Apple's model")
        c.expect(route(again: true, parakeet: true, apple: .downloaded), .apple(.german), "Transcribe Again in a language: Apple's, in it")
        c.expect(route(again: true, parakeet: true, apple: .notDownloaded), nil, "which waits for its model")
        c.expect(route(parakeet: false, apple: .downloaded), .apple(.german), "before Parakeet: Apple's")
        c.expect(route(parakeet: false, apple: .notDownloaded), nil, "neither: wait for the speech model")
        c.expect(route(parakeet: false, apple: .unavailable), nil, "no SpeechTranscriber (the Simulator): wait for Parakeet")

        func may(automatically: Bool, satisfied: Bool = true, expensive: Bool = false, constrained: Bool = false) -> Bool {
            Engine.mayDownload(automatically: automatically, satisfied: satisfied, expensive: expensive, constrained: constrained)
        }
        c.expect(may(automatically: true), true, "the speech model downloads by itself on Wi-Fi (D17)")
        c.expect(may(automatically: true, expensive: true), false, "not on cellular or a hotspot")
        c.expect(may(automatically: true, constrained: true), false, "not in Low Data Mode")
        c.expect(may(automatically: true, expensive: true, constrained: true), false, "nor both")
        c.expect(may(automatically: true, satisfied: false), false, "not offline")
        c.expect([may(automatically: false), may(automatically: false, expensive: true), may(automatically: false, constrained: true),
                  may(automatically: false, expensive: true, constrained: true)], [true, true, true, true],
                 "Download, tapped: on any network")

        c.expect(Language.recognised(in: "Ich muss morgen noch das Angebot fertig machen und die Beispiele an Lena schicken."),
                 .german, "a German transcript is German")
        c.expect(Language.recognised(in: "Pick up the parcel before seven, and call the bakery about Sunday."),
                 .english, "an English one English")
        c.expect(Language.recognised(in: ""), nil, "no text, no language")

        func words(_ list: [(String, Double)]) -> [Parakeet.Word] { list.map { .init(text: $0.0, start: $0.1, end: $0.1 + 0.3) } }
        let lines = Parakeet.segments(from: words([("Hallo", 0), ("zusammen.", 0.4), ("Wie", 1), ("geht's", 1.4), ("weiter", 3)]))
        c.expect(lines.map(\.text), ["Hallo zusammen.", "Wie geht's", "weiter"], "a line ends at a sentence end and before a pause over 1 s")
        c.expect(lines.map(\.start_ms), [0, 1000, 3000], "with its first word's time")
        c.expect(Parakeet.segments(from: words((0 ..< 61).map { ("w", Double($0) * 0.4) })).map { $0.text.split(separator: " ").count },
                 [60, 1], "and at 60 words")
        c.expect(Parakeet.segments(from: words([("am", 0), ("14.", 0.4), ("November", 0.8), ("geplant.", 1.2)])).map(\.text),
                 ["am 14. November geplant."], "a number's full stop is an ordinal, not a sentence end")

        let segments = [(0, 4_000), (4_500, 9_000), (9_500, 12_000), (30_000, 31_000), (13_000, 14_000)].map {
            Transcript.Segment(speaker: "", start_ms: $0.0, end_ms: $0.1, text: "x")
        }
        let turns = [Parakeet.Turn(speaker: "S7", start: 0, end: 5), .init(speaker: "S2", start: 5, end: 12.5)]
        c.expect(Parakeet.label(segments, turns: turns).map(\.speaker), ["Speaker 1", "Speaker 2", "Speaker 2", "", "Speaker 2"],
                 "the speaker overlapping most, numbered by first appearance; the nearest within 2 s; none further")
        c.expect(Parakeet.label(segments, turns: [.init(speaker: "S1", start: 0, end: 40)]).map(\.speaker), Array(repeating: "", count: 5),
                 "one speaker found: no labels")
        let talk = Transcript(engine: "", model: "", created_at: "", segments: Parakeet.label(segments, turns: turns))
        c.expect(talk.plainText.split(separator: "\n").map(String.init), ["Speaker 1: x", "Speaker 2: x", "x", "x", "Speaker 2: x"],
                 "Copy, Share and the summary carry Speaker N: where the speaker changes")
    }

    // MARK: Summary

    private static func summaryParsing(_ c: Checks) {
        print("\nSummary parsing")
        let reply = """
            Here you go:
            ```json
            {"title": "Meeting: Umzug mit Lena.", "overview": "Ein {Plan} für November.", "keyPoints": ["a", " "],
             "decisions": [], "actionItems": [{"task": "Transporter bestellen", "owner": ""}, {"task": " "}]}
            ```
            """
        let summary = try? SummaryPrompt.parse(reply)
        c.expect(summary?.title, "Umzug mit Lena", "the title loses its prefix and full stop")
        c.expect(summary?.overview, "Ein {Plan} für November.", "braces inside strings don't end the object")
        c.expect(summary?.keyPoints, ["a"], "empty points are dropped")
        c.expect(summary?.actionItems, [.init(task: "Transporter bestellen", owner: nil)], "an empty owner is none")
        c.expect((try? SummaryPrompt.parse("I can't help with that.")) == nil, true, "no JSON: an error")
        c.expect((try? SummaryPrompt.parse(#"{"title": "Nur ein Titel"}"#)) == nil, true, "a title alone is not a summary")
        c.expect(SummaryPrompt.title(String(repeating: "Wort ", count: 20)), nil, "a paragraph is not a title")
    }

    private static func summarizer(_ c: Checks) async {
        print("\nSummarizer (TN3193 parts)")
        let engine = FakeEngine()
        let short = "Kurz."
        let one = try? await Summarizer.summarize(text: short, language: .german, engine: engine)
        c.expect(one?.parts, 1, "a short transcript in one request")
        c.expect(one?.engine, "Fake", "the engine is named")

        let long = (1 ... 120).map { "Zeile \($0): Wir haben über den Umzug gesprochen und was noch zu tun ist." }.joined(separator: "\n")
        let stages = Box<[Summarizer.Stage]>([])
        let many = try? await Summarizer.summarize(text: long, language: .german, engine: engine) { stage in stages.append(stage) }
        let pieces = await Summarizer.split(long, budget: await engine.budget(.german), engine: engine)
        c.expect(many?.parts, pieces.count, "a long transcript is summarised in parts")
        c.expect((many?.parts ?? 0) > 1, true, "more than one")
        var fit = true
        for piece in pieces {
            if await engine.tokens(piece) > 100 { fit = false }
        }
        c.expect(fit, true, "every part fits the budget")
        c.expect(pieces.joined().split(separator: "\n"), long.split(separator: "\n"), "no line is lost or cut")
        c.expect(stages.value.first, .starting, "progress starts")
        c.expect(stages.value.contains(.condensing(part: 2, of: pieces.count)), true, "then part 2 of N")
        c.expect(stages.value.last, .writing, "then the summary")
        let wrapped = Summarizer.chunks(of: String(repeating: "wort ", count: 200), size: 100)
        c.expect(wrapped.allSatisfy { $0.count <= 101 }, true, "a line longer than a part is cut at a space")
    }

    /// Four characters a token, a 100-token budget, canned replies.
    private struct FakeEngine: SummaryEngine {
        var name: String { "Fake" }
        func budget(_ language: Language) async -> Int { 100 }
        func tokens(_ text: String) async -> Int { text.count / 4 + 1 }
        func respond(_ prompt: String, language: Language) async throws -> String {
            prompt.hasPrefix("Condense") ? "notes" : #"{"title": "T", "overview": "O", "keyPoints": [], "decisions": [], "actionItems": []}"#
        }
    }

    // MARK: Audio

    private static func audio(_ c: Checks, dir: URL) async throws {
        print("\nAudio")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let caf = dir.appending(path: "mic.caf")
        try sine(seconds: 2, to: caf)
        c.expect(Transcode.toAAC(caf), true, "LPCM compresses to AAC in place")
        let aac = try AVAudioFile(forReading: caf)
        c.expect(aac.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC, "as AAC in the CAF")
        c.expect(abs(aac.length - 32_000) < 2_048, true, "same length")

        let m4a = dir.appending(path: "share.m4a")
        try await Transcode.exportM4A(from: caf, to: m4a)
        c.expect((try? AVAudioFile(forReading: m4a).length).map { $0 > 30_000 }, true, "shared as .m4a")
        let lpcm = dir.appending(path: "lpcm.caf")
        try sine(seconds: 1, to: lpcm)
        try await Transcode.exportM4A(from: lpcm, to: m4a)
        c.expect((try? AVAudioFile(forReading: m4a).length).map { $0 > 14_000 }, true, "LPCM too, encoded")

        // 100 distinct tap buffers of one continuous tone: a third as many
        // frames come out, none dropped (the converter keeps a few for its filter).
        let float = try c.unwrap(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        let resampler = try c.unwrap(Resampler(from: float))
        var total = 0
        var format: AVAudioFormat?
        for n in 0 ..< 100 {
            let buffer = try c.unwrap(AVAudioPCMBuffer(pcmFormat: float, frameCapacity: 4_800))
            buffer.frameLength = 4_800
            for i in 0 ..< 4_800 { buffer.floatChannelData?[0][i] = Float(0.25 * sin(2 * .pi * 440 * Double(n * 4_800 + i) / 48_000)) }
            let out = resampler.convert(buffer)
            format = out?.format
            total += Int(out?.frameLength ?? 0)
        }
        c.expect(format, Recorder.fileFormat, "the tap converts to 16 kHz mono 16-bit")
        c.expect(abs(total - 160_000) < 100, true, "a third of the frames, none dropped (\(total) of 160,000)")

        print("\nImport")
        let fm = FileManager.default
        let root = dir.appending(path: "Recordings")
        let inbox = dir.appending(path: "Import")
        // Open in HoldFn (§6.5): the system's copy in Documents/Inbox, and a file opened in place.
        let documents = dir.appending(path: "Documents")
        let systemInbox = documents.appending(path: "Inbox")
        try fm.createDirectory(at: systemInbox, withIntermediateDirectories: true)
        let copied = systemInbox.appending(path: "Neue Aufnahme.m4a")
        let inPlace = dir.appending(path: "Neue Aufnahme.m4a")
        try fm.copyItem(at: m4a, to: copied)
        try fm.copyItem(at: m4a, to: inPlace)
        Store.receive([copied, inPlace], base: documents, into: inbox)
        c.expect((try? fm.contentsOfDirectory(atPath: inbox.path))?.sorted(), ["Neue Aufnahme 2.m4a", "Neue Aufnahme.m4a"],
                 "an opened file is copied into the import inbox, one of the same name beside it")
        c.expect(fm.fileExists(atPath: systemInbox.path), false, "the system's copy is removed, and its empty Inbox folder")
        c.expect(fm.fileExists(atPath: inPlace.path), true, "a file opened in place stays where it is")
        try fm.createDirectory(at: systemInbox, withIntermediateDirectories: true)
        try fm.copyItem(at: m4a, to: systemInbox.appending(path: "Memo.m4a"))
        Store.receive([], base: documents, into: inbox)
        c.expect(fm.fileExists(atPath: inbox.appending(path: "Memo.m4a").path), true, "a copy the system left without an open is received too")
        // A cold launch's open arrives while the first refresh's sweep takes the same copy.
        c.expect(Store.receive([systemInbox.appending(path: "Memo.m4a")], base: documents, into: inbox), [],
                 "a system copy the sweep already took is no failure")
        let locked = dir.appending(path: "Locked.m4a")
        try fm.copyItem(at: m4a, to: locked)
        try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        let rejected = Store.receive([locked], base: documents, into: inbox)
        c.expect(rejected.map(\.name), ["Locked.m4a"], "a file that can't be copied is named for the alert")
        c.expect(rejected.first?.reason.isEmpty, false, "with why, which the alert and Settings say on the iPhone")
        c.expect(fm.fileExists(atPath: locked.path), true, "and stays where it was")

        await Store.importInbox(from: inbox, into: root, language: .english)
        c.expect(Store.list(root).count, 3, "each inbox file becomes a recording")
        let imported = try c.unwrap(Store.list(root).first { $0.meta.sourceName == "Neue Aufnahme.m4a" })
        c.expect(imported.kind, .imported, "of kind imported")
        c.expect([imported.meta.files["mic"], imported.meta.sourceName], ["mic.m4a", "Neue Aufnahme.m4a"], "its audio and its name")
        c.expect(imported.language, .english, "in Settings' language")
        c.expect(imported.needsTranscript, true, "waiting to transcribe")
        c.expect((try? fm.contentsOfDirectory(atPath: inbox.path))?.isEmpty, true, "and leaves the inbox")

        let junk = inbox.appending(path: "voice.ogg")
        try Data("not audio".utf8).write(to: junk)
        await Store.importFile(junk, into: root, language: .german)
        let kept = Store.list(root).first { $0.meta.sourceName == "voice.ogg" }
        c.expect(kept?.meta.transcribeError, "HoldFn can't read this file.", "an unreadable file says so")
        c.expect(kept.map { FileManager.default.fileExists(atPath: $0.audio.path) }, true, "and is kept, not dropped")

        // An open that arrives while a refresh runs — a cold launch from
        // Voice Memos' share sheet, where the launch refresh is always in
        // flight (WEI-378). The file must be taken at once, inside the scope
        // the open came with, not queued behind the rest of the refresh.
        print("\nAn open mid-refresh (§6.5)")
        let lastOpenBefore = UserDefaults.standard.string(forKey: Prefs.lastOpen)
        let shared = dir.appending(path: "Sprachmemo.m4a")
        try fm.copyItem(at: m4a, to: shared)
        let shareInbox = dir.appending(path: "mid-refresh-inbox")
        let engine = Engine(base: dir.appending(path: "mid-refresh"), inbox: shareInbox)
        // Not awaited: the launch refresh does the real thing — the model
        // status, Parakeet, Apple Intelligence — and the point is that the
        // open does not wait for it.
        _ = Task { await engine.refresh() }
        // Long enough for that refresh to be past its guard and inside its work.
        try? await Task.sleep(for: .milliseconds(50))
        await engine.open(shared)
        let waiting = ((try? fm.contentsOfDirectory(atPath: shareInbox.path))?.contains("Sprachmemo.m4a")) ?? false
        let isRecording = { engine.recordings.contains { $0.meta.sourceName == "Sprachmemo.m4a" } }
        c.expect(waiting || isRecording(), true, "an open that lands mid-refresh is received at once, not at the next refresh")
        c.expect(engine.couldNotOpen, [], "and nothing is reported as unopenable")
        c.expect(fm.fileExists(atPath: shared.path), true, "the file stays where it was: the copy is HoldFn's")
        // Settings' line, which is what a failed share on the device is read
        // from (WEI-378); the real setting is put back, this being the app's own.
        let noted = UserDefaults.standard.string(forKey: Prefs.lastOpen)
        c.expect(noted?.contains("Sprachmemo.m4a — received"), true,
                 "Settings' Last Shared File says what came of the open")
        UserDefaults.standard.set(lastOpenBefore, forKey: Prefs.lastOpen)
        for _ in 0 ..< 80 where !isRecording() { try? await Task.sleep(for: .milliseconds(250)) }
        c.expect(isRecording(), true, "and its import follows on the refresh it arrived during")
    }

    /// The file's format; the AVAudioFile stays alive while its description is read.
    private static func formatID(_ url: URL) -> AudioFormatID? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        return file.fileFormat.streamDescription.pointee.mFormatID
    }

    /// A 440 Hz tone as the recorder writes it: 16 kHz mono 16-bit LPCM.
    private static func sine(seconds: Double, to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: Recorder.fileFormat.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        let frames = AVAudioFrameCount(seconds * 16_000)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: Recorder.fileFormat, frameCapacity: frames), let samples = buffer.int16ChannelData?[0]
        else { throw CocoaError(.featureUnsupported) }
        for i in 0 ..< Int(frames) { samples[i] = Int16(8_000 * sin(2 * .pi * 440 * Double(i) / 16_000)) }
        buffer.frameLength = frames
        try file.write(from: buffer)
    }

    // MARK: A real take

    /// Two seconds from the microphone, through the engine. Opt-in with
    /// `-HoldFnSelfTestRecord YES`, and only when the microphone is already
    /// allowed (`xcrun simctl privacy <udid> grant microphone com.holdfn.HoldFn`),
    /// so it never asks: a Simulator whose Mac gives it no microphone aborts
    /// in CoreAudio (`AURemoteIO::Initialize` RPC timeout) at the first
    /// `inputNode`.
    private static func recorder(_ c: Checks, base: URL) async {
        print("\nA real take")
        guard UserDefaults.standard.bool(forKey: "HoldFnSelfTestRecord") else {
            print("skipped: needs -HoldFnSelfTestRecord YES")
            return
        }
        guard AVAudioApplication.shared.recordPermission == .granted else {
            print("skipped: the microphone isn't allowed")
            return
        }
        let engine = Engine(base: base)
        await engine.record(language: .german)
        c.expect(engine.capture?.isLive, true, "Record starts a take")
        try? await Task.sleep(for: .seconds(2.5))
        let since: Date? = if case .recording(let since)? = engine.capture?.phase { since } else { nil }
        c.expect(since != nil, true, "Recording once buffers arrive")
        c.expect(engine.capture?.levels.contains { $0 > 0 }, true, "the level bars move")
        let id = engine.stop()
        c.expect(engine.capture == nil, true, "Stop closes the Capture sheet")
        for _ in 0 ..< 40 where !engine.phases.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
        let take = engine.recordings.first { $0.id == id }
        c.expect(take?.meta.ended != nil, true, "meta.json has ended")
        c.expect((1 ... 3).contains(take?.meta.durationSeconds ?? 0), true, "about two seconds (\(take?.meta.durationSeconds ?? -1) s)")
        c.expect(take?.meta.interrupted, nil, "not interrupted")
        let file = take.flatMap { try? AVAudioFile(forReading: $0.audio) }
        c.expect(file?.fileFormat.streamDescription.pointee.mFormatID, kAudioFormatMPEG4AAC, "AAC in place after Stop")
        c.expect(file?.fileFormat.sampleRate, 16_000, "16 kHz")
        c.expect(engine.capture?.noLivePreview ?? true, true, "no live preview in the Simulator: the transcript comes from the file")
    }

    // MARK: Fixtures and states

    private static func fixtures(_ c: Checks) {
        print("\nStates (§5.7) through the fixtures")
        func newest(_ fixture: Fixture) -> (Engine, Recording?) {
            let engine = Engine.fixture(fixture)
            return (engine, engine.recordings.first)
        }
        let expected: [(Fixture, Engine.Status)] = [
            (.saving, .saving), (.waitingForModel, .waitingForModel), (.waitingForWiFi, .waitingForModel), (.waitingToTranscribe, .waitingToTranscribe),
            (.transcribing, .transcribing(0.4)), (.separatingSpeakers, .separatingSpeakers), (.summarising, .summarising(.condensing(part: 2, of: 4))),
            (.ready, .ready), (.noSpeech, .noSpeech), (.transcribeFailed, .transcribeFailed("The audio file couldn't be read.")),
            (.recording, .recording),
        ]
        for (fixture, status) in expected {
            let (engine, recording) = newest(fixture)
            c.expect(recording.map(engine.status), status, "\(fixture.rawValue)")
        }
        var (engine, recording) = newest(.noAI)
        c.expect(recording.map(engine.summaryStatus), .unavailable(AppleSummaryEngine.notEnabled), "noAI")
        c.expect(AppleSummaryEngine.notEnabled.contains("Siri (or Press Side Button for Siri) is on"), true, "naming the Siri checks (D16)")
        (engine, recording) = newest(.summaryFailed)
        c.expect(recording.map(engine.summaryStatus), .failed("Apple Intelligence declined to summarise this transcript."), "summaryFailed")
        (engine, recording) = newest(.recovered)
        c.expect(recording?.meta.recovered, true, "recovered")
        (engine, _) = newest(.recentlyDeleted)
        c.expect(engine.deleted.count, 1, "recentlyDeleted")
        (engine, recording) = newest(.ready)
        c.expect(recording?.summary?.parts, 2, "ready: the summary in 2 parts")
        let ready = recording.flatMap { try? Transcript.read(from: $0.dir) }
        c.expect([ready?.engine ?? "", Set(ready?.segments.map(\.speaker) ?? []).sorted().joined(separator: ",")],
                 [Parakeet.engineName, "Speaker 1,Speaker 2"], "ready: Parakeet's, Speaker 1 and Speaker 2")
        (engine, _) = newest(.waitingForModel)
        c.expect(engine.parakeet, .downloading(0.4), "waitingForModel: Parakeet downloading")
        (engine, _) = newest(.waitingForWiFi)
        c.expect([engine.parakeet == .notDownloaded, engine.waitsForWiFi], [true, true], "waitingForWiFi: not downloaded, waiting for Wi-Fi")
        (engine, _) = newest(.library)
        c.expect(engine.recordings.count, 5, "library")
        c.expect(Engine.fixture(.empty).recordings.isEmpty, true, "empty")
        c.expect(Engine.fixture(.micDenied).capture?.phase, .micDenied, "micDenied")
        c.expect(Engine.fixture(.stoppedByCall).capture?.phase.isStopped(by: .call), true, "stoppedByCall")
    }
}

extension SelfTest {
    /// §5.2: every term, case- and diacritic-insensitive, in titles, summaries and
    /// transcripts; the best line, its terms in semibold.
    fileprivate static func search(_ c: Checks) async {
        print("\nLibrary search (§5.2)")
        let all = Engine.fixture(.library).recordings
        func titles(_ query: String) async -> Set<String> {
            let found = await LibrarySearch.run(query, in: all) ?? [:]
            return Set(all.filter { found[$0.id] != nil }.map(\.title))
        }
        c.expect(await LibrarySearch.run("  ", in: all) == nil, true, "blank: not searching")
        c.expect(await titles("BEISPIELE freitag"), ["Ideen für den Vortrag", "Recording \(all[3].meta.started.clockTime)"],
                 "every term, any case, in summary or transcript")
        c.expect(await titles("kuche vermieter"), ["Gespräch mit Lena über den Umzug"], "diacritics ignored (Küche)")
        c.expect(await titles("beispiele umzug"), [], "a term missing: no match")
        let line = LibrarySearch.highlight("Die Beispiele schicke ich bis Freitag", ["beispiele"])
        let bold = line.runs.filter { $0.font != nil }.map { String(line[$0.range].characters) }
        c.expect(bold, ["Beispiele"], "the term in semibold")
    }
}

private extension Engine.Capture.Phase {
    func isStopped(by reason: StopReason) -> Bool {
        if case .stopped(reason, _) = self { true } else { false }
    }
}

/// One line per check; counts the failures.
private final class Checks {
    private(set) var failures = 0
    private(set) var count = 0

    func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
        count += 1
        let ok = actual == expected
        if !ok { failures += 1 }
        print("\(ok ? "✓" : "✗") \(label)")
        if !ok { print("    expected: \(expected)\n    actual:   \(actual)") }
    }

    func unwrap<T>(_ value: T?) throws -> T {
        guard let value else { throw CocoaError(.fileNoSuchFile) }
        return value
    }
}

private final class Box<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T { lock.withLock { stored } }
    func append<E>(_ element: E) where T == [E] { lock.withLock { stored.append(element) } }
}
#endif
