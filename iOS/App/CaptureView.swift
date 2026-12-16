import SwiftUI

/// The Capture sheet (§5.3): every state of the take in progress, or of the
/// one an interruption just stopped. Its words are §5.3's and §5.8's.
struct CaptureView: View {
    @Environment(Engine.self) private var engine
    /// Stop, or Done: open that recording. nil: Close, nothing to open.
    let close: (Recording.ID?) -> Void
    /// Record Again after a conversation: the consent sheet first (§4), while `Ask.isEnabled`.
    let askAgain: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var timeSize: CGFloat = 52
    /// The first 10 seconds of a conversation (§4).
    @State private var asking = false
    /// While the sheet slides away after Stop, the take as it was.
    @State private var last: Engine.Capture?

    var body: some View {
        NavigationStack {
            if let capture = engine.capture ?? last {
                content(capture)
                    .navigationTitle(capture.kind == .conversation ? "Conversation" : "Recording")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { toolbar(capture) }
                    .safeAreaBar(edge: .bottom) { bottom(capture) }
                    .scrollEdgeEffectStyle(.soft, for: .bottom)
                    .studioPage()
                    .task(id: since(capture)) { await ask(capture) }
            }
        }
        .onChange(of: engine.capture, initial: true) { _, new in if let new { last = new } }
    }

    private func content(_ c: Engine.Capture) -> some View {
        List {
            Section {
                hero(c).frame(maxWidth: .infinity)
            } footer: {
                if let kept = kept(c) { Text(kept).foregroundStyle(Studio.textSecondary).frame(maxWidth: .infinity) }
            }
            .listRowBackground(Color.clear)

            if c.isLive, c.noInput || c.minutesLeft != nil {
                Section {
                    if c.noInput { Warning("No sound from the microphone") }
                    if let minutes = c.minutesLeft { Warning("Space for about \(minutes) more minutes") }
                }
            }

            if asking, let ask = c.consent.flatMap({ Ask(rawValue: $0.language) }) {
                Section {
                    Text(quoted(ask.afterStart, german: ask != .english)).textSelection(.enabled)
                } header: {
                    Text("Ask")
                } footer: {
                    Text("Wait for the yes.").foregroundStyle(Studio.textSecondary)
                }
            }

            if case .recording = c.phase {
                Section {
                    if c.noLivePreview {
                        Text("No live preview right now. The transcript is made when you stop.")
                            .foregroundStyle(Studio.textSecondary)
                    } else if c.live.finalized.isEmpty, c.live.volatile.isEmpty {
                        Text("Words appear here as you speak.").foregroundStyle(Studio.textSecondary)
                    } else {
                        LiveWords(text: c.live)
                    }
                } header: {
                    Text("Live text")
                } footer: {
                    // Apple's, in Settings' language; the transcript is Parakeet's, in whatever was spoken (§5.3).
                    if !c.noLivePreview {
                        Text("A preview in \(c.language.name). The transcript is made from the recording when you stop.")
                            .foregroundStyle(Studio.textSecondary)
                    }
                }
            }
        }
    }

    /// The state, the time, the bars and the input, centred. No language: it
    /// isn't known until the transcript (D13).
    @ViewBuilder private func hero(_ c: Engine.Capture) -> some View {
        VStack(spacing: Studio.Space.s) {
            switch c.phase {
            case .starting:
                HStack(spacing: Studio.Space.s) {
                    ProgressView()
                    Text("Starting…").foregroundStyle(Studio.textSecondary)
                }
                time(Text(Format.duration(0)), live: false)
                LevelBars(levels: Array(repeating: 0, count: 6))
            case .recording(let since):
                // *Recording* only since the first buffer (§5.8): the dot and the word and the time.
                HStack(spacing: Studio.Space.s) {
                    RecordingDot(size: 10)
                    Text("Recording")
                }
                .font(.headline)
                .foregroundStyle(Studio.recordingInk)
                time(Text(timerInterval: since ... .distantFuture, countsDown: false), live: true)
                LevelBars(levels: c.levels)
            case .cantStart(let words):
                Problem(words).font(.headline)
            case .stopped(let reason, let at):
                Problem(Self.stopped(reason, at: at)).font(.headline).multilineTextAlignment(.center)
                if let seconds = recording(c)?.meta.durationSeconds {
                    time(Text(Format.duration(TimeInterval(seconds))), live: false)
                }
            case .micDenied:
                EmptyView()
            }
            if case .cantStart = c.phase {} else if !c.input.isEmpty {
                Text(c.input)
                    .font(.subheadline)
                    .foregroundStyle(Studio.textSecondary)
            }
        }
        .padding(.vertical, Studio.Space.l)
    }

    /// 52 pt light, monospaced digits, scaled with Dynamic Type, one line (§2, §5.10).
    private func time(_ text: Text, live: Bool) -> some View {
        text
            .font(.system(size: timeSize, weight: .light).monospacedDigit())
            .foregroundStyle(live ? Studio.textPrimary : Studio.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    /// Why it stopped (§5.3); the footer says what is kept.
    static func stopped(_ reason: StopReason, at: Date) -> String {
        switch reason {
        case .call: "Stopped by a call at \(Format.time(at))"
        case .otherApp: "Stopped: another app took the microphone."
        case .full: "Stopped: this iPhone is almost full."
        case .limit: "Stopped at 8 hours, the longest one recording can be."
        case .user: "Stopped"
        }
    }

    /// Never "saved": everything before is kept, and nothing after is recorded (§5.8).
    private func kept(_ c: Engine.Capture) -> String? {
        guard case .stopped(let reason, let at) = c.phase else { return nil }
        return reason == .full ? "Everything up to \(Format.time(at)) is kept." : "Everything before is kept."
    }

    @ToolbarContentBuilder private func toolbar(_ c: Engine.Capture) -> some ToolbarContent {
        if case .stopped = c.phase {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { engine.dismissCapture(); close(c.id) } }
        }
        if case .cantStart = c.phase {
            ToolbarItem(placement: .cancellationAction) { Button("Close") { engine.dismissCapture(); close(nil) } }
        }
    }

    /// Stop where the record button was; Record Again, a new recording, after an interruption.
    @ViewBuilder private func bottom(_ c: Engine.Capture) -> some View {
        Group {
            if c.isLive {
                Button {
                    if let id = engine.stop() { close(id) }
                } label: {
                    RecordGlyph(isRecording: true).frame(width: 72, height: 72)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("Stop")
            } else if case .stopped = c.phase {
                Button {
                    // The same kind. A conversation asks again: §4 asks before every
                    // recording of other people, so the new file starts with the yes.
                    // With the consent step off (`Ask.isEnabled`), it records at once.
                    if c.kind == .conversation, Ask.isEnabled {
                        engine.dismissCapture()
                        askAgain()
                    } else {
                        Task { await engine.record(c.kind, language: c.language) }
                    }
                } label: {
                    Label("Record Again", systemImage: "record.circle")
                }
                .buttonStyle(.glass)
                .controlSize(.large)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, Studio.Space.s)
    }

    private func recording(_ c: Engine.Capture) -> Recording? {
        engine.recordings.first { $0.id == c.id }
    }

    private func since(_ c: Engine.Capture) -> Date? {
        if case .recording(let since) = c.phase { since } else { nil }
    }

    /// "Ask: „Die Aufnahme läuft – sind alle einverstanden?" Wait for the yes."
    /// for the first 10 seconds of a conversation (§4).
    private func ask(_ c: Engine.Capture) async {
        guard c.kind == .conversation, let since = since(c) else { return asking = false }
        let left = since.addingTimeInterval(10).timeIntervalSinceNow
        asking = left > 0
        guard left > 0 else { return }
        try? await Task.sleep(for: .seconds(left))
        asking = false
    }
}

/// „…" in German, “…” in English.
func quoted(_ text: String, german: Bool) -> String {
    german ? "„\(text)“" : "“\(text)”"
}

/// Record a Conversation (§4): ask first, record second. Nothing records
/// before Everyone Agreed; then this same sheet becomes the Capture sheet,
/// titled "Conversation".
struct ConsentSheet: View {
    @Environment(Engine.self) private var engine
    let language: Language
    let close: (Recording.ID?) -> Void
    @State private var ask: Ask
    /// Once recording, this sheet stays the Capture sheet until it is gone.
    @State private var started = false

    init(language: Language, close: @escaping (Recording.ID?) -> Void) {
        self.language = language
        self.close = close
        _ask = State(initialValue: .default(for: language))
    }

    var body: some View {
        if started || engine.capture.map({ $0.phase != .micDenied }) == true {
            CaptureView(close: close) { started = false }
                .interactiveDismissDisabled(engine.capture?.isLive == true)
                .presentationDetents([.large])
                .onAppear { started = true }
        } else {
            // Large: at the medium detent the question's end and the footer
            // were below the fold, and inline the title is cut (below).
            form
                .presentationDetents([.large])
                .modifier(MicrophoneAlert())
        }
    }

    private var form: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: Studio.Space.xs) {
                        Text("HoldFn isn't recording yet.")
                            .font(.headline)
                            .foregroundStyle(Studio.textPrimary)
                        Text("In Germany, recording someone without their agreement is an offence (§ 201 StGB). Ask first.")
                            .foregroundStyle(Studio.textSecondary)
                    }
                }
                Section {
                    Picker("Wording", selection: $ask) {
                        ForEach(Ask.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    Text(quoted(ask.question, german: ask != .english))
                        .foregroundStyle(Studio.textPrimary)
                        .textSelection(.enabled)
                } header: {
                    Text("Ask")
                } footer: {
                    Text("If anyone says no, don't record.").foregroundStyle(Studio.textSecondary)
                }
            }
            .studioPage()
            .navigationTitle("Record a Conversation")
            // Inline, between Cancel and Everyone Agreed, it is cut to "Record a Co…" at 402 pt.
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // The symbol, as iOS 26 sheets show it; VoiceOver says Cancel.
                    Button("Cancel", systemImage: "xmark") { close(nil) }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Everyone Agreed") {
                        // Only the owner's tap; the others' yes is in the first seconds of the file (§4).
                        let consent = Meta.Consent(confirmedAt: .now, language: ask.rawValue, wording: ask.question)
                        Task { await engine.record(.conversation, language: language, consent: consent) }
                    }
                }
            }
        }
    }
}
