import AVFoundation
import SwiftUI

/// A Recording (§5.4): the title and where it came from, the player, then
/// the Summary and the Transcript; or, until there is a transcript, the
/// state it is in (§5.7). Copy, Share and More in the toolbar.
struct RecordingView: View {
    enum Tab: String { case summary, transcript }

    @Environment(Engine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let id: Recording.ID
    /// nil until the user picks one: Summary when one exists or is being written, else
    /// Transcript. `-HoldFnTab summary|transcript` picks one, for screenshots.
    @State private var tab = UserDefaults.standard.string(forKey: "HoldFnTab").flatMap(Tab.init)
    @State private var transcript: Transcript?
    @State private var player = Player()
    @State private var renaming: Recording?
    @State private var copies = 0

    var body: some View {
        if let recording = engine.recordings.first(where: { $0.id == id }) {
            page(recording)
        } else {
            ContentUnavailableView("No Recording", systemImage: "waveform",
                                   description: Text("It was deleted, or moved in Files."))
        }
    }

    private func page(_ r: Recording) -> some View {
        let status = engine.status(of: r)
        let summary = engine.summaryStatus(of: r)
        let shown = tab ?? Self.defaultTab(summary)
        let hasContent = status == .ready || { if case .summarising = status { true } else { false } }()
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Studio.Space.l) {
                header(r)
                if engine.capture?.isLive == true {
                    Text("Playback is off while recording.").font(.subheadline).foregroundStyle(Studio.textSecondary)
                } else if !r.hasAudio && r.meta.ended != nil {
                    Label("The audio stays on your Mac.", systemImage: "laptopcomputer")
                        .font(.subheadline).foregroundStyle(Studio.textSecondary)
                } else {
                    PlayerView(player: player, duration: r.duration)
                        .padding(.horizontal, Studio.Space.m)
                        .padding(.vertical, Studio.Space.s)
                        .studioCard()
                }
                if hasContent {
                    Picker("Show", selection: Binding { shown } set: { tab = $0 }) {
                        Text("Summary").tag(Tab.summary)
                        Text("Transcript").tag(Tab.transcript)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if shown == .summary {
                        SummarySection(recording: r, status: summary)
                            .padding(Studio.Space.l)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .studioCard()
                    } else {
                        // On the page itself, lazily: an hour's transcript is thousands of lines.
                        TranscriptSection(recording: r, transcript: transcript, player: player)
                    }
                } else {
                    StateSection(recording: r, status: status)
                        .padding(Studio.Space.l)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studioCard()
                }
            }
            .padding(.horizontal, Studio.Space.l)
            .padding(.bottom, Studio.Space.xxl)
            .frame(maxWidth: Studio.readingMeasure, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .studioPage()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar(r, shown: shown, summary: summary) }
        // Separate Speakers rewrites the transcript without changing the folder's meta.json.
        .task(id: [AnyHashable(r), AnyHashable(status == .separatingSpeakers)]) {
            player.load(r.audio)
            let dir = r.dir
            transcript = await Task.detached { try? Transcript.read(from: dir) }.value
        }
        .onChange(of: engine.capture?.isLive) { _, live in if live == true { player.pause() } }
        .onDisappear { player.pause() }
        .modifier(RenameAlert(recording: $renaming))
        .sensoryFeedback(.success, trigger: copies)
        // Couldn't transcribe, Couldn't summarise (§5.9), when it happens on screen.
        .sensoryFeedback(trigger: Self.failure(status, summary)) { old, new in old == nil && new != nil ? .error : nil }
    }

    /// Title 2 semibold; when, how long, the language (once the transcript
    /// says which, §5.8), where it came from.
    private func header(_ r: Recording) -> some View {
        var parts = [Format.dayAndTime(r.meta.started)]
        if r.meta.ended != nil { parts.append(Format.duration(r.duration)) }
        if r.hasTranscript { parts.append(r.language.name) }
        switch r.kind {
        case _ where r.fromMac: parts.append("Recorded on Mac")
        case .note: parts.append("Recorded on iPhone")
        case .conversation: parts.append("Conversation recorded on iPhone")
        case .imported: parts.append(r.meta.sourceName.map { "Imported from \($0)" } ?? "Imported")
        }
        switch r.meta.interrupted?.reason {
        case .call?: parts.append("Stopped by a call")
        case .other?: parts.append("Stopped by another app")
        case nil: break
        }
        return VStack(alignment: .leading, spacing: Studio.Space.xs) {
            Text(r.title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(Studio.textPrimary)
            Text(parts.joined(separator: " · "))
                .font(.subheadline)
                .foregroundStyle(Studio.textSecondary)
            if r.meta.recovered == true {
                Text("HoldFn stopped unexpectedly during this recording. The audio up to \(Format.time(r.meta.ended ?? r.meta.started)) is kept.")
                    .font(.subheadline)
                    .foregroundStyle(Studio.textSecondary)
                    .padding(.top, Studio.Space.xs)
            }
        }
        .padding(.top, Studio.Space.s)
    }

    @ToolbarContentBuilder
    private func toolbar(_ r: Recording, shown: Tab, summary: Engine.SummaryStatus) -> some ToolbarContent {
        let summaryText: String? = if case .ready(let s) = summary { s.plainText } else { nil }
        let transcriptText = transcript.flatMap { $0.segments.isEmpty ? nil : $0.plainText }
        let copyable = shown == .summary ? summaryText : transcriptText
        ToolbarItemGroup(placement: .topBarTrailing) {
            // The shown tab, as plain text.
            Button("Copy", systemImage: "doc.on.doc") {
                guard let copyable else { return }
                copy(copyable)
                copies += 1
            }
            .disabled(copyable == nil)

            Menu {
                if let summaryText {
                    ShareLink(item: summaryText, subject: Text(r.title)) { Label("Summary", systemImage: "text.alignleft") }
                }
                if let transcriptText {
                    ShareLink(item: transcriptText, subject: Text(r.title)) { Label("Transcript", systemImage: "text.quote") }
                }
                if r.hasAudio {
                    ShareLink(item: AudioToShare(recording: r), preview: SharePreview(r.title)) {
                        Label("Audio", systemImage: "waveform")
                    }
                }
                if !r.markdownFiles.isEmpty {
                    ShareLink(items: r.markdownFiles) { Label("Markdown", systemImage: "doc.text") }
                }
            } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            .disabled(engine.status(of: r) == .recording)

            Menu {
                Button("Rename…", systemImage: "pencil") { renaming = r }
                Menu("Transcribe Again…", systemImage: "waveform") { TranscribeAgainChoices(recording: r) }
                    .disabled(r.meta.ended == nil || !r.hasAudio || !TranscribeAgainChoices.any(engine))
                Button("Summarise Again", systemImage: "arrow.clockwise") { Task { await engine.summarise(r) } }
                    .disabled(!Self.canSummariseAgain(summary))
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) {
                    dismiss()
                    Task { await engine.delete(r) }
                }
                .disabled(engine.status(of: r) == .recording)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    static func defaultTab(_ summary: Engine.SummaryStatus) -> Tab {
        switch summary {
        case .ready, .summarising, .pending: .summary
        default: .transcript
        }
    }

    private static func canSummariseAgain(_ summary: Engine.SummaryStatus) -> Bool {
        switch summary {
        case .ready, .failed: true
        default: false
        }
    }

    private static func failure(_ status: Engine.Status, _ summary: Engine.SummaryStatus) -> String? {
        if case .transcribeFailed(let why) = status { return why }
        if case .failed(let why) = summary { return why }
        return nil
    }
}

/// Until there is a transcript (§5.7): what HoldFn is doing, or why not.
private struct StateSection: View {
    @Environment(Engine.self) private var engine
    let recording: Recording
    let status: Engine.Status

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            switch status {
            case .recording:
                HStack(spacing: Studio.Space.xs) {
                    RecordingDot()
                    Text("Recording")
                }
                .foregroundStyle(Studio.recordingInk)
            case .saving:
                HStack(spacing: Studio.Space.s) {
                    ProgressView()
                    Text("Saving…").foregroundStyle(Studio.textSecondary)
                }
            case .waitingForModel:
                // Neither Parakeet nor Apple's model is here (§5.7): Parakeet's progress.
                Text("Waiting for the speech model").foregroundStyle(Studio.textPrimary)
                switch engine.parakeet {
                case .downloading(let fraction)?:
                    ProgressView(value: fraction) {
                        Text("Downloading… \(Format.percent(fraction))").font(.subheadline).monospacedDigit()
                            .foregroundStyle(Studio.textSecondary)
                    }
                    footer("HoldFn is downloading its speech model, about 500 MB. Then it works offline.")
                case .preparing?:
                    HStack(spacing: Studio.Space.s) {
                        ProgressView()
                        Text("Preparing…").font(.subheadline).foregroundStyle(Studio.textSecondary)
                    }
                    footer("HoldFn is downloading its speech model, about 500 MB. Then it works offline.")
                // Downloads wait for Wi-Fi (D17); Download Now is the choice to use this network.
                default:
                    if engine.waitsForWiFi {
                        footer("HoldFn waits for Wi-Fi to download it, about 500 MB.")
                        Button { engine.downloadParakeet() } label: { CommandLabel("Download Now", "arrow.down.circle") }
                    } else {
                        footer("It downloads when this iPhone is online.")
                    }
                }
            case .waitingToTranscribe:
                Text("Waiting to transcribe").foregroundStyle(Studio.textPrimary)
                footer("Transcription continues when HoldFn is open.")
            case .waitingForMac:
                Text("Waiting for your Mac").foregroundStyle(Studio.textPrimary)
                footer("Your Mac transcribes it when it can be reached. Settings › Your Mac.")
            case .transcribing(let fraction):
                // Measured: the audio covered (§5.8).
                ProgressView(value: fraction) {
                    Text(engine.onMac[recording.id].map { "Transcribing on \($0)… \(Format.percent(fraction))" }
                         ?? "Transcribing… \(Format.percent(fraction))")
                        .monospacedDigit().foregroundStyle(Studio.textPrimary)
                }
            case .separatingSpeakers:
                // Not measured: no percentage (§5.8).
                HStack(spacing: Studio.Space.s) {
                    ProgressView()
                    Text("Separating speakers…").foregroundStyle(Studio.textPrimary)
                }
            case .noSpeech:
                Text("HoldFn didn't hear any speech in this recording.").foregroundStyle(Studio.textPrimary)
                Menu {
                    TranscribeAgainChoices(recording: recording)
                } label: {
                    CommandLabel("Transcribe Again…", "waveform")
                }
                .disabled(!TranscribeAgainChoices.any(engine))
            case .transcribeFailed(let why):
                Problem(why)
                Button { Task { await engine.transcribeAgain(recording) } } label: { CommandLabel("Try Again", "arrow.clockwise") }
            case .ready, .summarising:
                EmptyView()
            }
        }
        .padding(.top, Studio.Space.s)
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Studio.textSecondary)
    }
}

/// Transcribe Again… (§5.4): Automatically is Parakeet, once it is
/// downloaded; a language is Apple's transcriber in it, the remedy when
/// Parakeet got the language wrong.
private struct TranscribeAgainChoices: View {
    @Environment(Engine.self) private var engine
    let recording: Recording

    /// No Parakeet and no Apple transcriber (the Simulator): nothing to offer.
    static func any(_ engine: Engine) -> Bool {
        engine.parakeet == .downloaded || !languages(engine).isEmpty
    }

    private static func languages(_ engine: Engine) -> [Language] {
        Language.allCases.filter { engine.models[$0] != .unavailable }
    }

    var body: some View {
        if engine.parakeet == .downloaded {
            Button("Automatically") { Task { await engine.transcribeAgain(recording) } }
        }
        ForEach(Self.languages(engine)) { language in
            Button(language.name) { Task { await engine.transcribeAgain(recording, language: language) } }
        }
    }
}

/// The Summary tab (§5.4, §5.7).
private struct SummarySection: View {
    @Environment(Engine.self) private var engine
    let recording: Recording
    let status: Engine.SummaryStatus
    @State private var showsSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.m) {
            switch status {
            case .ready(let summary):
                content(summary)
            case .summarising(let stage):
                HStack(spacing: Studio.Space.s) {
                    ProgressView()
                    Text(Self.words(stage)).foregroundStyle(Studio.textSecondary)
                }
            case .pending:
                Text("Waiting to summarise").foregroundStyle(Studio.textSecondary)
            case .offered(let route):
                Button { Task { await engine.summarise(recording) } } label: {
                    CommandLabel("Summarise", route == .apple ? "apple.intelligence" : "text.alignleft")
                }
                footer(Engine.by(route))
            case .unavailable(let why):
                // No summary engine (§5.7): what's missing, and where to fix it.
                Text(why).foregroundStyle(Studio.textSecondary)
                Button { showsSettings = true } label: { CommandLabel("Settings…", "gear") }
            case .downloadingModel(let fraction):
                ProgressView(value: fraction) {
                    Text("Downloading the summary model… \(Format.percent(fraction))").monospacedDigit().foregroundStyle(Studio.textSecondary)
                }
            case .waiting(let why):
                Text("Waiting to summarise").foregroundStyle(Studio.textSecondary)
                footer(why)
            case .failed(let why):
                Problem(why)
                Button { Task { await engine.summarise(recording) } } label: { CommandLabel("Try Again", "arrow.clockwise") }
            case .none:
                EmptyView()
            }
        }
        .sheet(isPresented: $showsSettings) { SettingsView() }
    }

    /// Overview, Key points, Decisions (omitted when empty), Action items, and
    /// the real provenance (§5.4).
    private func content(_ s: MeetingSummary) -> some View {
        VStack(alignment: .leading, spacing: Studio.Space.m) {
            if !s.overview.isEmpty { Text(s.overview) }
            list("Key points", s.keyPoints)
            list("Decisions", s.decisions)
            list("Action items", s.actionItems.map(\.line))
            footer(Self.provenance(s))
        }
        .foregroundStyle(Studio.textPrimary)
        .textSelection(.enabled)
    }

    @ViewBuilder private func list(_ heading: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: Studio.Space.xs) {
                Text(heading).font(.headline).padding(.top, Studio.Space.xs)
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: Studio.Space.s) {
                        Text("•").accessibilityHidden(true)
                        Text(item)
                    }
                }
            }
        }
    }

    private func footer(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Studio.textSecondary).padding(.top, Studio.Space.s)
    }

    /// "Summarised by Apple Intelligence on this iPhone, from the whole transcript in 2 parts · 14:24".
    static func provenance(_ s: MeetingSummary) -> String {
        let parts = (s.parts ?? 1) > 1 ? ", from the whole transcript in \(s.parts ?? 1) parts" : ""
        return "Summarised by \(s.engine)\(parts) · \(Format.when(s.generatedAt))"
    }

    /// Progress only where it is counted: "part 2 of 4" (§5.8).
    static func words(_ stage: Summarizer.Stage) -> String {
        if case .condensing(let part, let of) = stage { return "Summarising — part \(part) of \(of)" }
        return "Summarising…"
    }
}

/// The Transcript tab: each line with its time, a button that plays from
/// there; a speaker's label above each turn (§5.4).
private struct TranscriptSection: View {
    @Environment(Engine.self) private var engine
    let recording: Recording
    let transcript: Transcript?
    let player: Player
    /// Room for "24:31", or "1:02:31" in a recording of an hour or more.
    @ScaledMetric(relativeTo: .subheadline) private var short: CGFloat = 44
    @ScaledMetric(relativeTo: .subheadline) private var long: CGFloat = 62

    var body: some View {
        let width = recording.duration >= 3600 ? long : short
        let segments = transcript?.segments ?? []
        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
            let seconds = TimeInterval(segment.start_ms) / 1000
            if !segment.speaker.isEmpty, index == 0 || segments[index - 1].speaker != segment.speaker {
                Text(segment.speaker)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Studio.textSecondary)
                    .padding(.top, index == 0 ? 0 : Studio.Space.s)
            }
            HStack(alignment: .firstTextBaseline, spacing: Studio.Space.m) {
                Button(Transcript.clock(segment.start_ms)) { player.play(from: seconds) }
                    .buttonStyle(.plain)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Studio.textSecondary)
                    .frame(width: width, alignment: .leading)
                    .accessibilityLabel("Play from \(Format.spoken(seconds))")
                Text(segment.text)
                    .foregroundStyle(Studio.textPrimary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        Text(Self.provenance(transcript, recording))
            .font(.subheadline)
            .foregroundStyle(Studio.textSecondary)
            .padding(.top, Studio.Space.s)
        // A conversation without speakers says why, and can get them (D15).
        if let why = Speakers.note(kind: recording.kind, transcript: transcript, error: recording.meta.speakersError) {
            Text(why).font(.subheadline).foregroundStyle(Studio.textSecondary)
            Button { engine.separateSpeakers(recording) } label: { CommandLabel("Separate Speakers", "person.2.wave.2") }
        }
    }

    /// The real provenance (§5.4): "Transcribed by Parakeet on this iPhone ·
    /// Deutsch · 2 speakers".
    static func provenance(_ transcript: Transcript?, _ recording: Recording) -> String {
        let engine = transcript?.engine == Parakeet.engineName ? "Parakeet" : "Apple"
        // Your Mac's (HoldFn Link): "Parakeet v3 on Studio".
        let mac = transcript.flatMap { $0.engine.hasSuffix("-mac") ? $0.model : nil }
        let by = recording.fromMac ? "Transcribed by Meetfacts on your Mac"
            : mac.map { "Transcribed by \($0)" } ?? "Transcribed by \(engine) on this iPhone"
        var parts = [by, recording.language.name]
        let speakers = Set((transcript?.segments ?? []).map(\.speaker).filter { !$0.isEmpty }).count
        if speakers > 1 { parts.append("\(speakers) speakers") }
        return parts.joined(separator: " · ")
    }
}

/// The player (§5.4): play, the position, the time played and left, back and
/// forward 15 seconds. At accessibility text sizes the controls go below the
/// slider, so it keeps its width.
private struct PlayerView: View {
    let player: Player
    let duration: TimeInterval
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Ticks only while playing; nothing moves at rest (§5.9).
        TimelineView(.animation(minimumInterval: 0.25, paused: !player.isPlaying)) { _ in
            let now = min(player.position, duration)
            if typeSize.isAccessibilitySize {
                VStack(spacing: Studio.Space.s) {
                    slider(now)
                    HStack {
                        play
                        Spacer()
                        times(now)
                        Spacer()
                        skips
                    }
                }
            } else {
                HStack(spacing: Studio.Space.m) {
                    play
                    slider(now)
                    times(now)
                    skips
                }
            }
        }
        .padding(.vertical, Studio.Space.xs)
    }

    private var play: some View {
        Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") { player.toggle() }
            .labelStyle(.iconOnly)
            .font(.title2)
            .frame(minWidth: 32)
    }

    private func slider(_ now: TimeInterval) -> some View {
        Slider(value: Binding { now } set: { player.seek(to: $0) }, in: 0 ... max(duration, 1))
            // Not Ocean: the white knob sits on the played part (§2: white never on Ocean).
            .tint(Studio.controlBorder)
            .accessibilityLabel("Position")
            .accessibilityValue(Format.spoken(now))
    }

    private func times(_ now: TimeInterval) -> some View {
        HStack(spacing: Studio.Space.s) {
            Text(Format.duration(now))
            Text("−" + Format.duration(duration - now))
        }
        .font(.caption.monospacedDigit())
        .foregroundStyle(Studio.textSecondary)
        .lineLimit(1)
        .fixedSize()
        .accessibilityHidden(true)
    }

    private var skips: some View {
        HStack(spacing: Studio.Space.m) {
            Button("Back 15 seconds", systemImage: "gobackward.15") { player.skip(-15) }
            Button("Forward 15 seconds", systemImage: "goforward.15") { player.skip(15) }
        }
        .labelStyle(.iconOnly)
    }
}

/// Plays a recording's audio (§5.4, §8.2): the session's `.playback`
/// category, set here; the recorder sets `.record` itself. Off while a
/// recording runs.
@MainActor @Observable
final class Player {
    private(set) var isPlaying = false
    /// Where playback is, or was paused.
    var position: TimeInterval {
        _ = tick
        return audio?.currentTime ?? stored
    }

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private let delegate = Delegate()
    private var stored: TimeInterval = 0
    /// Bumped by seeks, so the view reads the new position while paused.
    private var tick = 0

    init() {
        delegate.finished = { [weak self] in
            self?.isPlaying = false
            self?.stored = 0
            self?.audio?.currentTime = 0
            self?.tick += 1
            self?.release()
        }
    }

    /// A different file: stops and starts over. The file is opened on first play.
    func load(_ url: URL) {
        guard url != self.url else { return }
        pause()
        audio = nil
        stored = 0
        self.url = url
    }

    func toggle() { isPlaying ? pause() : play() }

    func play(from seconds: TimeInterval? = nil) {
        guard let audio = opened() else { return }
        if let seconds { audio.currentTime = seconds }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            engineLog.error("playback session: \(error.localizedDescription, privacy: .public)")
        }
        isPlaying = audio.play()
    }

    func pause() {
        guard isPlaying else { return }
        audio?.pause()
        isPlaying = false
        tick += 1
        release()
    }

    /// Other apps' audio resumes; never while a recording holds the session.
    private func release() {
        guard Engine.shared.capture?.isLive != true else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func seek(to seconds: TimeInterval) {
        stored = max(0, seconds)
        opened()?.currentTime = stored
        tick += 1
    }

    func skip(_ seconds: TimeInterval) { seek(to: position + seconds) }

    private func opened() -> AVAudioPlayer? {
        if audio == nil, let url {
            do {
                let player = try AVAudioPlayer(contentsOf: url)
                player.delegate = delegate
                player.currentTime = stored
                audio = player
            } catch {
                engineLog.error("player: \(error.localizedDescription, privacy: .public)")
            }
        }
        return audio
    }

    /// AVAudioPlayer's delegate is an NSObject; it reports the end on the main actor.
    @MainActor private final class Delegate: NSObject, AVAudioPlayerDelegate {
        var finished: (() -> Void)?

        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            Task { @MainActor in self.finished?() }
        }
    }
}
