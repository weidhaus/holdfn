import Foundation

/// `-HoldFnFixture <state>` (§8.1): fictional recordings written as real
/// folders into Caches/Fixture, so every screen reads them through the store
/// as it reads real ones. Every fixture but `empty` and `onboarding` has the
/// same Library; a §5.7 state adds the newest recording in that state (the one
/// `-HoldFnScreen recording` opens); a §5.3 state puts the Capture sheet in it.
/// Example content is fictional.
extension Engine {
    static func fixture(_ fixture: Fixture) -> Engine {
        let base = URL.cachesDirectory.appending(path: "Fixture", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: base)
        let engine = Engine(base: base, isFixture: true)
        var models: [Language: SpeechModel.Status] = [.german: .downloaded, .english: .downloaded]
        var parakeet = SpeechModel.Status.downloaded
        var waitsForWiFi = false
        // `-summaryEngine claude` picks one for Settings; a summary fixture sets its own.
        var choice = Prefs.summaryChoice
        var keys: Set<CloudProvider> = []
        var summaryModel = Engine.summaryModelStatus
        var online = true
        guard fixture != .empty, fixture != .onboarding else {
            // Onboarding with its Download button.
            if fixture == .onboarding {
                models = [.german: .notDownloaded, .english: .notDownloaded]
                parakeet = .notDownloaded
            }
            engine.showFixture(capture: nil, models: models, parakeet: parakeet)
            return engine
        }

        let writer = FixtureWriter(root: engine.root)
        writer.library()
        var capture: Capture?
        var phases: [Recording.ID: Phase] = [:]
        var onMac: [Recording.ID: String] = [:]
        var unavailable: [Language: String] = [:]
        let now = Date()

        switch fixture {
        // §5.3: the Capture sheet over the Library.
        case .starting, .cantStart, .recording, .noLivePreview, .noInput, .lowSpace:
            let id = fixture == .cantStart ? nil : writer.write(minutesAgo: 3, seconds: nil, live: true)
            var c = Capture(kind: .note, language: .german, phase: .recording(since: now.addingTimeInterval(-192)), id: id)
            c.input = "iPhone Microphone"
            c.levels = [0.35, 0.6, 0.8, 0.45, 0.7, 0.5]
            c.live = .init(finalized: "Ich muss morgen noch das Angebot fertig machen, ", volatile: "und dann die drei Beispiele")
            switch fixture {
            case .starting: c.phase = .starting; c.levels = Array(repeating: 0, count: 6); c.live = .init()
            case .cantStart: c.phase = .cantStart("HoldFn can't record during a call.")
            case .noLivePreview: c.noLivePreview = true; c.live = .init()
            case .noInput: c.noInput = true; c.levels = Array(repeating: 0, count: 6)
            case .lowSpace: c.minutesLeft = 23
            // With `-HoldFnScreen consent`: a conversation 3 seconds in, the consent sheet
            // turned into the Capture sheet, asking for the yes (§4). With the consent
            // step off (`Ask.isEnabled`): the Capture sheet, no consent record, no prompt.
            case .recording where Launch.screen == .consent:
                c.kind = .conversation
                c.consent = Ask.isEnabled ? .init(confirmedAt: now.addingTimeInterval(-5), language: Ask.sie.rawValue, wording: Ask.sie.question) : nil
                c.phase = .recording(since: now.addingTimeInterval(-3))
                c.live = .init(finalized: "", volatile: "Ja, das ist in Ordnung")
            default: break
            }
            capture = c
        case .stoppedByCall, .stoppedByOtherApp, .spaceStop, .limit:
            let reason: StopReason = switch fixture {
            case .stoppedByCall: .call
            case .stoppedByOtherApp: .otherApp
            case .spaceStop: .full
            default: .limit
            }
            let seconds = reason == .limit ? 8 * 3600 : 312
            let id = writer.write(minutesAgo: seconds / 60, seconds: seconds) { meta in
                if reason == .call || reason == .otherApp {
                    meta.interrupted = .init(atMs: seconds * 1000, reason: reason == .call ? .call : .other)
                }
            }
            phases[id] = .saving
            capture = Capture(kind: .note, language: .german, phase: .stopped(reason, at: now), id: id)
        case .micDenied:
            capture = Capture(kind: .note, language: .german, phase: .micDenied)

        // §5.7: the newest recording in that state.
        case .saving:
            phases[writer.write(minutesAgo: 1, seconds: 192)] = .saving
        // With `-HoldFnScreen settings`: Downloading the speech model (§5.7).
        case .waitingForModel:
            writer.write(minutesAgo: 1, seconds: 192)
            models = [.german: .notDownloaded, .english: .notDownloaded]
            parakeet = .downloading(0.4)
        // An automatic download waiting for Wi-Fi (D17); with `-HoldFnScreen settings`, Parakeet's row.
        case .waitingForWiFi:
            writer.write(minutesAgo: 1, seconds: 192)
            models = [.german: .notDownloaded, .english: .notDownloaded]
            parakeet = .notDownloaded
            waitsForWiFi = true
        case .waitingToTranscribe:
            writer.write(minutesAgo: 1, seconds: 192, kind: .imported) { $0.sourceName = "Neue Aufnahme 3.m4a" }
        case .transcribing:
            phases[writer.write(minutesAgo: 1, seconds: 1480)] = .transcribing(0.4)
        case .separatingSpeakers:
            phases[writer.write(minutesAgo: 1, seconds: 1480, kind: .conversation)] = .separatingSpeakers
        case .summarising:
            phases[writer.write(minutesAgo: 30, seconds: 1480, kind: .conversation, transcript: FixtureWriter.conversation)] =
                .summarising(.condensing(part: 2, of: 4))
        // A conversation Parakeet transcribed, with its speakers (D15).
        case .ready:
            // An older one summarised by Claude, for the footer (§5.4).
            writer.write(minutesAgo: 20, seconds: 192, transcript: FixtureWriter.note, summary: FixtureWriter.claudeSummary)
            writer.write(minutesAgo: 1, seconds: 1480, kind: .conversation, transcript: FixtureWriter.speakers,
                         summary: FixtureWriter.conversationSummary)
        // Parakeet's transcript of a conversation, without speakers: the speaker model was missing (D15).
        case .speakersSkipped:
            writer.write(minutesAgo: 1, seconds: 312, kind: .conversation, transcript: FixtureWriter.speakers.map {
                var line = $0
                line.speaker = ""
                return line
            }, parakeet: true) { $0.speakersError = Speakers.missing }
        case .noKey:
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note)
            choice = .claude
        case .summaryModelDownloading:
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note)
            choice = .onDevice
            summaryModel = .downloading(0.4)
        case .waitingToSummarise:
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note)
            (choice, keys, online) = (.claude, [.anthropic], false)
        case .keyRejected, .cloudRateLimited, .cloudDeclined:
            let error: SummaryError = switch fixture {
            case .keyRejected: CloudSummaryEngine.failure(status: 401, body: Data(), provider: .anthropic, model: CloudProvider.anthropic.models[0])
            case .cloudRateLimited: .provider(CloudSummaryEngine.busy(.anthropic))
            default: .declined("Claude")
            }
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note) { $0.summaryError = error.errorDescription }
            (choice, keys) = (.claude, [.anthropic])
        case .noSpeech:
            writer.write(minutesAgo: 1, seconds: 9, transcript: [])
        case .transcribeFailed:
            writer.write(minutesAgo: 1, seconds: 192) { $0.transcribeError = "The audio file couldn't be read." }
        case .noAI:
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note)
            // appleIntelligenceNotEnabled is every language's (D16); `-HoldFnScreen settings` shows it too.
            unavailable = [.german: AppleSummaryEngine.notEnabled, .english: AppleSummaryEngine.notEnabled]
        case .summaryFailed:
            writer.write(minutesAgo: 1, seconds: 192, transcript: FixtureWriter.note) {
                $0.summaryError = SummaryError.declined("Apple Intelligence").errorDescription
            }
        case .recovered:
            writer.write(minutesAgo: 1, seconds: 754, transcript: FixtureWriter.note) { $0.recovered = true }
        case .recentlyDeleted:
            writer.write(minutesAgo: 3 * 24 * 60, seconds: 95, transcript: FixtureWriter.note, deleted: true)

        case .empty, .library, .onboarding, .cloudConfirm:
            break
        // Settings › Your Mac with a Meetfacts paired (`-HoldFnScreen settings` / `mac`).
        case .macPaired:
            MacLinkStore.shared.showFixture()
            // Settings › Storage with the summary model downloaded.
            summaryModel = .downloaded
        // A recording transcribed by the Mac, a conversation with Meetfacts' speakers.
        case .macTranscribing:
            MacLinkStore.shared.showFixture()
            let id = writer.write(minutesAgo: 1, seconds: 1480, kind: .conversation)
            phases[id] = .transcribing(0.55)
            onMac[id] = "Studio"
        // A meeting Meetfacts recorded on the Mac, synced here as text.
        case .macSynced:
            MacLinkStore.shared.showFixture()
            LibrarySync.shared.showFixture()
            writer.write(minutesAgo: 25, seconds: 1480, kind: nil, transcript: FixtureWriter.speakers,
                         summary: {
                             var s = FixtureWriter.conversationSummary
                             s.engine = "Qwen3 8B on your Mac"
                             s.parts = 1
                             return s
                         }(), audio: false) { $0.files = ["mic": "mic.caf", "system": "system.caf"] }
        }
        engine.showFixture(capture: capture, phases: phases, models: models, parakeet: parakeet, waitsForWiFi: waitsForWiFi,
                           summaryUnavailable: unavailable, summaryChoice: choice, cloudKeys: keys, summaryModel: summaryModel,
                           isOnline: online, onMac: onMac)
        return engine
    }
}

/// Writes fixture folders as the engine would.
private struct FixtureWriter {
    let root: URL

    /// Today, yesterday and last week, in §5.2's states.
    func library() {
        write(minutesAgo: 70, seconds: 192, transcript: Self.note, summary: Self.noteSummary)
        write(minutesAgo: 190, seconds: 1480, kind: .conversation, transcript: Self.conversation, summary: Self.conversationSummary)
        write(minutesAgo: 26 * 60, seconds: 41, kind: .imported, language: .english, transcript: Self.parcel) {
            $0.sourceName = "Voice memo 18-02.m4a"
        }
        write(minutesAgo: 30 * 60, seconds: 312, transcript: Self.note) {
            $0.interrupted = .init(atMs: 312_000, reason: .call)
        }
        write(minutesAgo: 6 * 24 * 60, seconds: 754, transcript: Self.note, summary: Self.noteSummary) { $0.recovered = true }
    }

    /// One folder. `seconds` nil: still recording (no `ended`). `transcript`
    /// nil: not transcribed. Returns its id.
    @discardableResult
    func write(minutesAgo: Int, seconds: Int?, kind: Meta.Kind? = .note, language: Language = .german,
               transcript: [Transcript.Segment]? = nil, summary: MeetingSummary? = nil, live: Bool = false,
               deleted: Bool = false, parakeet: Bool = false, audio: Bool = true, edit: (inout Meta) -> Void = { _ in }) -> Recording.ID {
        let started = Date(timeIntervalSinceNow: -Double(minutesAgo * 60))
        var meta = Meta(started: started, kind: kind, locale: language.rawValue)
        if let seconds {
            meta.ended = started.addingTimeInterval(Double(seconds))
            meta.durationSeconds = seconds
        }
        if kind == .conversation, Ask.isEnabled {
            meta.consent = .init(confirmedAt: started.addingTimeInterval(-5), language: Ask.sie.rawValue, wording: Ask.sie.question)
        }
        if deleted { meta.deletedAt = Date(timeIntervalSinceNow: -3 * 24 * 3600) }
        edit(&meta)
        guard let dir = try? Store.create(in: deleted ? Store.deleted(in: root.deletingLastPathComponent()) : root, meta: meta)
        else { return "" }
        if audio { FileManager.default.createFile(atPath: dir.appending(path: "mic.caf").path, contents: Data(count: 4096)) }
        // Parakeet's when it has speakers, as only Parakeet's can.
        if let transcript {
            let written = parakeet || transcript.contains { !$0.speaker.isEmpty }
                ? Parakeet.transcript(transcript) : Transcriber.transcript(transcript, language: language)
            try? written.write(to: dir, title: dir.lastPathComponent)
        }
        try? summary?.write(to: dir, title: summary?.title ?? dir.lastPathComponent)
        return dir.lastPathComponent
    }

    static func lines(_ lines: [(Int, String)], speakers: [Int] = []) -> [Transcript.Segment] {
        lines.enumerated().map { index, line in
            let end = index + 1 < lines.count ? lines[index + 1].0 : line.0 + 8
            let speaker = index < speakers.count ? "Speaker \(speakers[index])" : ""
            return Transcript.Segment(speaker: speaker, start_ms: line.0 * 1000, end_ms: end * 1000, text: line.1)
        }
    }

    static let note = lines([
        (0, "Ich muss morgen noch das Angebot fertig machen, und dann die drei Beispiele für den Vortrag."),
        (42, "Statt Folien nehme ich drei Beispiele und fange mit der Frage aus dem Publikum an."),
        (95, "Die Beispiele schicke ich bis Freitag an Lena, damit sie noch etwas dazu sagen kann."),
        (150, "Und ich brauche einen Einstieg, der ohne Beamer funktioniert."),
    ])

    static let noteSummary = MeetingSummary(
        title: "Ideen für den Vortrag",
        overview: "Drei Beispiele statt Folien, Einstieg mit der Frage aus dem Publikum. Die Beispiele gehen bis Freitag an Lena.",
        keyPoints: ["Mit der Frage aus dem Publikum anfangen", "Der Einstieg muss ohne Beamer funktionieren"],
        decisions: ["Drei Beispiele statt Folien"],
        actionItems: [.init(task: "Beispiele bis Freitag an Lena schicken", owner: nil), .init(task: "Angebot fertig machen", owner: nil)],
        engine: "Apple Intelligence on this iPhone", generatedAt: Date(timeIntervalSinceNow: -3600), parts: 1)

    static let conversation = lines([
        (0, "Also, der Umzug ist jetzt für den 14. November geplant."),
        (31, "Lena fragt, ob der Transporter schon bestellt ist. Noch nicht, das mache ich diese Woche."),
        (304, "Die Küche bleibt in der alten Wohnung, der Vermieter übernimmt sie."),
        (911, "Lena kümmert sich um die Ummeldung, ich um den Nachsendeauftrag."),
        (1402, "Zum Schluss: Kartons holen wir am Samstag beim Baumarkt."),
    ])

    /// §5.4's conversation: Speaker 1 and Speaker 2 at their turns.
    static let speakers = lines([
        (0, "Also, der Umzug ist jetzt für den 14. November geplant."),
        (31, "Ist der Transporter schon bestellt?"),
        (36, "Noch nicht, das mache ich diese Woche."),
        (304, "Die Küche bleibt in der alten Wohnung, der Vermieter übernimmt sie."),
        (911, "Ich kümmere mich um die Ummeldung, du um den Nachsendeauftrag."),
        (1402, "Zum Schluss: Kartons holen wir am Samstag beim Baumarkt."),
    ], speakers: [1, 2, 1, 1, 2, 1])

    static let conversationSummary = MeetingSummary(
        title: "Gespräch mit Lena über den Umzug",
        overview: "Der Umzug ist für den 14. November geplant. Die Küche bleibt in der alten Wohnung; Transporter, Ummeldung und Nachsendeauftrag sind verteilt.",
        keyPoints: ["Umzug am 14. November", "Kartons am Samstag beim Baumarkt holen"],
        decisions: ["Die Küche bleibt in der alten Wohnung, der Vermieter übernimmt sie"],
        actionItems: [.init(task: "Transporter diese Woche bestellen", owner: nil),
                      .init(task: "Ummeldung erledigen", owner: "Lena"),
                      .init(task: "Nachsendeauftrag stellen", owner: nil)],
        engine: "Apple Intelligence on this iPhone", generatedAt: Date(timeIntervalSinceNow: -2 * 3600), parts: 2)

    static let claudeSummary = MeetingSummary(
        title: "Angebot und Vortrag",
        overview: "Das Angebot wird morgen fertig. Für den Vortrag drei Beispiele statt Folien; sie gehen bis Freitag an Lena.",
        keyPoints: ["Einstieg ohne Beamer", "Mit der Frage aus dem Publikum anfangen"],
        decisions: ["Drei Beispiele statt Folien"],
        actionItems: [.init(task: "Angebot fertig machen", owner: nil), .init(task: "Beispiele bis Freitag an Lena schicken", owner: nil)],
        engine: "Claude Opus 5.5 at Anthropic", generatedAt: Date(timeIntervalSinceNow: -20 * 60), parts: 1)

    static let parcel = lines([(0, "Pick up the parcel before seven, and call the bakery about Sunday.")])
}
