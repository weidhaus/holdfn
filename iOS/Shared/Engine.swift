import AVFoundation
import BackgroundTasks
import Network
import Observation
import UIKit
import os

let engineLog = Logger(subsystem: "com.holdfn.HoldFn", category: "engine")

/// HoldFn's single source of truth, as Chronato's PhoneTracker: views read
/// it, only its methods change it. It records (Recorder), keeps the folders
/// (Store), and finishes each recording one at a time: AAC, the transcript
/// (Transcriber), the summary (Summarizer). The filesystem is the queue: what
/// a folder lacks is what is left to do, so a crash or a kill just retries.
/// Parakeet writes the transcript (D13), Apple's transcriber the live preview
/// and the fallback (§8.2).
///
/// One per process: the app's, which App Intents and the Live Activity's
/// buttons act on too (`shared`).
@MainActor @Observable
final class Engine {
    /// The take in progress, or the one an interruption just stopped (§5.3).
    struct Capture: Equatable {
        enum Phase: Equatable {
            /// Microphone not allowed: §5.3's alert, no sheet.
            case micDenied
            /// Until the first buffer arrives.
            case starting
            /// The words to show, and Close.
            case cantStart(String)
            /// Since the first buffer.
            case recording(since: Date)
            case stopped(StopReason, at: Date)
        }

        var kind: Meta.Kind
        /// The live preview's, and Apple's if it writes the transcript (§5.5).
        var language: Language
        var consent: Meta.Consent?
        var phase: Phase
        /// The recording's folder, once it exists.
        var id: Recording.ID?
        /// "iPhone Microphone".
        var input = ""
        /// Six level bars, newest last, 0…1.
        var levels = [Float](repeating: 0, count: 6)
        var live = LivePreview.Text()
        var noLivePreview = false
        /// No buffers for 2 seconds.
        var noInput = false
        /// "Space for about N more minutes", when under an hour.
        var minutesLeft: Int?

        var isLive: Bool {
            switch phase {
            case .starting, .recording: true
            default: false
            }
        }
    }

    /// Work in progress on one recording. The rest of §5.7 is read from its files.
    enum Phase: Equatable {
        case saving
        case transcribing(Double)
        /// A conversation, after Parakeet (D15).
        case separatingSpeakers
        case summarising(Summarizer.Stage)
    }

    /// Which transcriber writes a recording's transcript (§8.2).
    enum Route: Equatable {
        case parakeet
        case apple(Language)
        /// HoldFn or Meetfacts on the owner's Mac (`MacLinkStore`), then this
        /// iPhone's own route if the Mac can't be reached, unless Mac Only.
        case mac
    }

    /// A recording's state line and Recording screen (§5.7).
    enum Status: Equatable {
        case recording, saving, waitingForModel, waitingToTranscribe
        /// Mac Only, and no paired Mac can be reached.
        case waitingForMac
        case transcribing(Double)
        case separatingSpeakers
        case summarising(Summarizer.Stage)
        case ready, noSpeech
        case transcribeFailed(String)
    }

    /// The Summary tab (§5.4, §5.7).
    enum SummaryStatus: Equatable {
        case ready(MeetingSummary)
        case summarising(Summarizer.Stage)
        /// Queued: automatically, or Summarise was tapped.
        case pending
        /// Under 2 minutes, or Summarise Automatically off: a Summarise button,
        /// and the engine it would use (`by`).
        case offered(SummaryRoute)
        /// No summary engine: the reason, and Settings… (§5.7).
        case unavailable(String)
        /// The summary model the engine waits for is downloading.
        case downloadingModel(Double)
        /// Waiting to summarise: Claude or ChatGPT, offline.
        case waiting(String)
        case failed(String)
        /// No transcript yet, or no speech.
        case none
    }

    // MARK: State (views read, never write)

    /// Newest first.
    private(set) var recordings: [Recording] = []
    /// Recently Deleted (§7).
    private(set) var deleted: [Recording] = []
    private(set) var capture: Capture?
    private(set) var phases: [Recording.ID: Phase] = [:]
    /// Apple's speech model per language (§5.5).
    private(set) var models: [Language: SpeechModel.Status] = [:]
    /// Parakeet, downloaded once (§5.5, D14); nil until the first refresh.
    private(set) var parakeet: SpeechModel.Status?
    /// Its folder's size, for Settings.
    private(set) var parakeetBytes: Int64 = 0
    /// The speaker model (D15), apart from Parakeet: Settings' row says whether it's here.
    private(set) var hasSpeakerModel = false
    /// Parakeet or the speaker model is downloading.
    private(set) var fetchingParakeet = false
    /// Separate Speakers was tapped, or the speaker model arrived for a
    /// conversation that missed it (§5.4): queued, shown as Separating speakers.
    private(set) var separating: Set<Recording.ID> = []
    /// Mac Only, and the Mac couldn't be reached: tried again at the next foreground.
    private(set) var waitingForMac: Set<Recording.ID> = []
    /// The Mac transcribing a recording now, by name: "Transcribing on Studio…".
    private(set) var onMac: [Recording.ID: String] = [:]
    /// An automatic download waits for Wi-Fi (§8.2, D17): Settings and the
    /// Recording screen say so, with Download Now.
    private(set) var waitsForWiFi = false
    /// Why Apple Intelligence can't summarise a language, in §5.7's words.
    private(set) var summaryUnavailable: [Language: String] = [:]
    /// Settings › Summaries › Engine (§5.5).
    private(set) var summaryChoice = Prefs.summaryChoice
    /// The providers whose API key is in the Keychain (§7).
    private(set) var cloudKeys: Set<CloudProvider> = []
    /// The summary model (D18): Not downloaded, Downloading… 40 %, Downloaded;
    /// unavailable in a build without MLX.
    private(set) var summaryModel = Engine.summaryModelStatus
    /// Its last download failed or was left: "Download stopped".
    private(set) var summaryModelStopped = false
    /// From `NWPathMonitor`: a cloud summary waits for the network (§5.7).
    private(set) var isOnline = true
    /// Summarise was tapped (this session).
    private(set) var requested: Set<Recording.ID> = []
    /// Settings › Storage: the sum of the folders.
    private(set) var storageBytes: Int64 = 0
    /// Settings › Storage: the downloaded models, measured when the page opens.
    private(set) var speechModelBytes: Int64 = 0
    private(set) var summaryModelBytes: Int64 = 0
    /// Opened files HoldFn couldn't copy (§6.5): their names and why, for the alert.
    private(set) var couldNotOpen: [Store.Rejected] = []

    /// `Documents`; fixtures use a folder of their own.
    let base: URL
    /// Where a received file waits until it is a recording; the self-test
    /// passes one of its own.
    let inbox: URL
    /// Fictional data: no recording, no work, nothing read from or written to the real folders.
    let isFixture: Bool
    var root: URL { Store.recordings(in: base) }

    /// The process's engine for App Intents: the app's.
    static var shared: Engine { current ?? Engine() }
    private static var current: Engine?

    @ObservationIgnored private let recorder = Recorder()
    @ObservationIgnored private let finisher = Finisher()
    @ObservationIgnored private var live: LivePreview?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    @ObservationIgnored private var tapped = Date()
    @ObservationIgnored private var lastBuffer: Date?
    @ObservationIgnored private var takeWentBackground = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var attempted: Set<String> = []
    @ObservationIgnored private var downloading: Set<Language> = []
    @ObservationIgnored private var triedDownload: Set<Language> = []
    @ObservationIgnored private var triedParakeet = false
    /// The running Parakeet or speaker model download, for Separate Speakers to wait on.
    @ObservationIgnored private var fetch: Task<Void, Never>?
    /// Of `separating`, the ones Separate Speakers was tapped for: only those may download.
    @ObservationIgnored private var separateTapped: Set<Recording.ID> = []
    /// An on-device summary uses the GPU: cancelled when HoldFn leaves the foreground (§8.2).
    @ObservationIgnored private var onDeviceRunning = false
    /// The network now, from `NWPathMonitor`; nil until its first path.
    @ObservationIgnored private var path: NWPath?
    /// An automatic download: stopped when the network stops being Wi-Fi.
    @ObservationIgnored private var automaticFetch: Task<Void, Never>?
    /// Transcribe Again… in a language (§5.4): Apple's in it, until it ran.
    @ObservationIgnored private var again: [Recording.ID: Language] = [:]
    @ObservationIgnored private var refreshing = false
    /// A file received since the running refresh began (§6.5): its import
    /// follows at the end of that refresh, not at the next open.
    @ObservationIgnored private var needsImport = false
    /// Recovery leaves what this process started alone.
    @ObservationIgnored private let launched = Date()

    init(base: URL = .documentsDirectory, inbox: URL = Store.inbox, isFixture: Bool = false) {
        self.base = base
        self.inbox = inbox
        self.isFixture = isFixture
        recorder.onInterruption = { [weak self] reason, frames in self?.stopped(by: reason, frames: frames) }
        finisher.onExpiration = { [weak self] in self?.work?.cancel() }
        finisher.onRun = { [weak self] in self?.drain() }
        // The live text is the transcript only for a take that stayed in the
        // foreground (§8.2): whether results continue while locked is S-4's question.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.capture?.isLive == true { self?.takeWentBackground = true }
                self?.releaseIfIdle()
            }
        }
        _ = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil,
                                                   queue: .main) { _ in
            Task { await Parakeet.shared.release() }
        }
        // Before the background, where GPU work isn't allowed: the summary runs again at the next foreground.
        _ = NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil,
                                                   queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if self?.onDeviceRunning == true { self?.work?.cancel() }
            }
        }
        // No take exists yet, so a "Recording" Live Activity is one a crash or
        // a kill left ticking (§5.8). Stopped ones keep saying what happened.
        if !isFixture { LiveActivitySync.endLeftovers() }
        // Automatic downloads follow the network (D17): its changes, no polling.
        if !isFixture {
            Task { [weak self] in
                for await path in NWPathMonitor() {
                    guard let self else { return }
                    self.networkChanged(path)
                }
            }
        }
        Self.current = self
    }

    // MARK: Launch and foreground

    /// At launch and every foreground (§7): recover crashed takes, empty
    /// Recently Deleted of what is 30 days old, import what is in the inbox,
    /// rebuild the Library from the folders, then work through what is left.
    /// An opened file is received in `open`, not here (WEI-378).
    func refresh() async {
        guard !isFixture, !refreshing else { return }
        refreshing = true
        needsImport = false
        let base = base, root = root, launched = launched, inbox = inbox
        await Task.detached {
            Store.recoverAll(in: root, before: launched)
            Store.purgeDeleted(base: base)
            // A copy the system left in Documents/Inbox whose open never
            // reached HoldFn: nobody else will take it.
            Store.receive([], base: base, into: inbox)
        }.value
        await Store.importInbox(from: inbox, into: root, language: Prefs.defaultLanguage)
        await reload()
        markStoppedSummaries()
        triedDownload = []
        triedParakeet = false
        for language in Language.allCases where !downloading.contains(language) {
            models[language] = await SpeechModel.status(language)
        }
        if !fetchingParakeet { await refreshParakeet() }
        if waitsForWiFi { fetchParakeetIfMissing() }
        AppleSummaryEngine.logAvailability()
        summaryUnavailable = [:]
        for language in Language.allCases {
            summaryUnavailable[language] = AppleSummaryEngine.unavailableReason(for: language)
        }
        summaryChoice = Prefs.summaryChoice
        cloudKeys = Set(CloudProvider.allCases.filter { Keychain.hasKey($0.account) })
        if case .downloading = summaryModel {} else { summaryModel = Self.summaryModelStatus }
        drain()
        refreshing = false
        // A file received while it ran: once more, so its import doesn't wait
        // for the next open.
        if needsImport { await refresh() }
    }

    /// Open in HoldFn (§6.5): a file from the share sheet or Files, copied
    /// into the import inbox and imported, then transcribed while HoldFn is open.
    func open(_ url: URL) async {
        guard !isFixture else { return }
        let base = base, inbox = inbox
        // Written before the copy is tried, so an open that arrives and then
        // fails, or is killed, still says it arrived: no line here after a
        // share is how the owner tells an open that never reached HoldFn from
        // one HoldFn couldn't take (WEI-378).
        note(url.lastPathComponent, "arrived")
        // Copied here, in the scope the open arrived with, and not at the next
        // refresh: a share sheet hands over the sender's temporary export with
        // a one-shot in-place grant, and neither need outlive a launch refresh
        // — which is what a queued copy waited for (WEI-378).
        let rejected = await Task.detached { Store.receive([url], base: base, into: inbox) }.value
        note(url.lastPathComponent, rejected.first?.reason ?? "received")
        couldNotOpen += rejected
        needsImport = true
        await refresh()
    }

    /// Settings › Last Shared File (§6.5): the last open and what came of it,
    /// so a share that fails on a device says why on the device — without the
    /// Mac the unified log wants (WEI-378).
    private func note(_ name: String, _ outcome: String) {
        let at = Date.now.formatted(date: .abbreviated, time: .standard)
        UserDefaults.standard.set("\(name) — \(outcome) · \(at)", forKey: Prefs.lastOpen)
    }

    func dismissCouldNotOpen() { couldNotOpen = [] }

    /// The Library, Recently Deleted and their size, from the folders.
    func reload() async {
        let base = base
        let (list, gone, size) = await Task.detached {
            let root = Store.recordings(in: base), deleted = Store.deleted(in: base)
            return (Store.list(root), Store.list(deleted), Store.size(of: root) + Store.size(of: deleted))
        }.value
        recordings = list
        deleted = gone
        storageBytes = size
    }

    private func reload(_ recording: Recording) async {
        let dir = recording.dir
        let fresh = await Task.detached { Store.load(dir) }.value
        if let index = recordings.firstIndex(where: { $0.id == recording.id }) {
            if let fresh { recordings[index] = fresh } else { recordings.remove(at: index) }
        }
    }

    // MARK: Recording

    /// Starts a recording (§5.3): the Capture sheet follows `capture`. A
    /// conversation brings the consent record (§4), while `Ask.isEnabled`.
    /// Never called by HoldFn itself, only from someone's tap, the control or Siri.
    func record(_ kind: Meta.Kind = .note, language: Language? = nil, consent: Meta.Consent? = nil) async {
        guard !isFixture, capture?.isLive != true, Self.mayStart(kind, consent: consent) else { return }
        let language = language ?? Prefs.defaultLanguage
        capture = Capture(kind: kind, language: language, consent: consent, phase: .starting)
        tapped = .now
        lastBuffer = nil
        takeWentBackground = appIsInBackground

        var allowed = AVAudioApplication.shared.recordPermission == .granted
        if AVAudioApplication.shared.recordPermission == .undetermined {
            allowed = await AVAudioApplication.requestRecordPermission()
            // Stop while the system asked: nothing to start.
            guard capture?.phase == .starting else { return }
        }
        guard allowed else {
            capture?.phase = .micDenied
            return
        }
        if let free = Store.freeSpace(), free < Store.stopBelow {
            return cantStart("This iPhone is almost full.")
        }

        let dir: URL
        do {
            dir = try Store.create(in: root, meta: Meta(started: .now, kind: kind, locale: language.rawValue, consent: consent))
        } catch {
            return cantStart(error.localizedDescription)
        }
        let id = dir.lastPathComponent
        capture?.id = id
        let preview = LivePreview(language: language) { [weak self] text in
            Task { @MainActor in if self?.capture?.id == id { self?.capture?.live = text } }
        } onFailure: { [weak self] in
            Task { @MainActor in if self?.capture?.id == id, self?.capture?.isLive == true { self?.capture?.noLivePreview = true } }
        }
        do {
            try recorder.start(writingTo: dir.appending(path: "mic.caf")) { [weak self] buffer, level in
                preview.feed(buffer)
                Task { @MainActor in self?.received(level, for: id) }
            }
        } catch {
            preview.cancel()
            try? FileManager.default.removeItem(at: dir)
            return cantStart(recorder.hasActiveCall ? "HoldFn can't record during a call." : "Another app is using the microphone.")
        }
        live = preview
        capture?.input = recorder.inputName
        engineLog.info("recording \(id, privacy: .public): \(kind.rawValue, privacy: .public), \(language.rawValue, privacy: .public)")
        // Stop finds Parakeet warm (acceptance 5); Apple's model comes for the live preview.
        if parakeet == .downloaded, !appIsInBackground {
            Task {
                do { try await Parakeet.shared.load() } catch { await refreshParakeet() }
            }
        }
        if models[language] == .notDownloaded { downloadModel(language) }
        watch()
        await reload()
    }

    /// Stop (§5.3): closes the file and returns the recording to open.
    @discardableResult
    func stop() -> Recording.ID? {
        guard let capture, capture.isLive else { return nil }
        self.capture = nil
        guard let id = capture.id else { return nil }
        finish(id, capture, reason: .user, frames: recorder.stop())
        return id
    }

    /// S-3's fallback (acceptance 10): a take that couldn't start in the
    /// background, and not because of a call, may start in the foreground.
    var mayStartInForeground: Bool {
        if case .cantStart? = capture?.phase { appIsInBackground && !recorder.hasActiveCall } else { false }
    }

    /// Done, Close, or the alert dismissed.
    func dismissCapture() {
        guard capture?.isLive != true else { return }
        capture = nil
    }

    private func cantStart(_ words: String) {
        capture?.phase = .cantStart(words)
        engineLog.info("can't start: \(words, privacy: .public)")
    }

    /// The first buffer makes it *Recording* (§5.8); every one moves the bars.
    private func received(_ level: Float, for id: Recording.ID) {
        guard var c = capture, c.isLive, c.id == id else { return }
        lastBuffer = .now
        if c.phase == .starting {
            let since = Date.now
            c.phase = .recording(since: since)
            LiveActivitySync.start(.init(phase: .recording, started: since, input: c.input))
        }
        c.levels.removeFirst()
        c.levels.append(level)
        c.noInput = false
        capture = c
    }

    /// Twice a second while recording: No input, the 8-hour limit; every 5
    /// seconds the free space (§5.3).
    private func watch() {
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                self?.tick(checksSpace: ticks % 10 == 0)
                ticks += 1
            }
        }
    }

    private func tick(checksSpace: Bool) {
        guard let c = capture, c.isLive else { return }
        let silent = Date.now.timeIntervalSince(lastBuffer ?? tapped) > 2
        if c.noInput != silent { capture?.noInput = silent }
        if recorder.framesWritten >= Recorder.limitFrames { return stopped(by: .limit) }
        if checksSpace, let free = Store.freeSpace() {
            if free < Store.stopBelow { return stopped(by: .full) }
            let minutes = Store.minutesLeft(free: free)
            if c.minutesLeft != minutes { capture?.minutesLeft = minutes }
        }
    }

    /// Anything but Stop: the file is kept, the sheet says why; never records again by itself.
    private func stopped(by reason: StopReason, frames: Int64? = nil) {
        guard let c = capture, c.isLive, let id = c.id else { return }
        finish(id, c, reason: reason, frames: frames ?? recorder.stop())
        capture?.phase = .stopped(reason, at: .now)
    }

    /// Closes the take (§7): meta.json first, before the app can be suspended;
    /// then the transcript, when the live preview covered the take; then AAC
    /// in place; then the queue.
    private func finish(_ id: Recording.ID, _ c: Capture, reason: StopReason, frames: Int64) {
        watchdog?.cancel()
        watchdog = nil
        let dir = root.appending(path: id, directoryHint: .isDirectory)
        let seconds = Double(frames) / Double(Recorder.framesPerSecond)
        if var meta = Store.readMeta(dir) {
            meta.ended = .now
            meta.durationSeconds = Int(seconds.rounded())
            if reason == .call || reason == .otherApp {
                meta.interrupted = .init(atMs: Int(seconds * 1000), reason: reason == .call ? .call : .other)
            }
            do { try Store.writeMeta(meta, to: dir) } catch {
                engineLog.error("meta.json for \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        if case .recording(let since) = c.phase, reason == .call || reason == .otherApp {
            LiveActivitySync.end(.init(phase: reason == .call ? .stoppedByCall : .stoppedByOtherApp, started: since,
                                       stopped: .now, input: c.input))
        } else {
            LiveActivitySync.end(nil)
        }
        engineLog.info("stopped \(id, privacy: .public): \(reason.rawValue, privacy: .public), \(Int(seconds)) s")

        phases[id] = .saving
        let title = Store.load(dir)?.title ?? id
        let preview = live
        live = nil
        let usesLive = Self.liveIsTranscript(reason: reason, wentBackground: takeWentBackground, previewFailed: c.noLivePreview,
                                             parakeetDownloaded: parakeet == .downloaded)
        fetchParakeetIfMissing()
        // A Stop tap may start finishing in the background (§8.2), when there
        // is more to do than the live text: the file again, or a summary.
        // Also a Stop from the Live Activity, with HoldFn in the background:
        // whether the system accepts that one is S-3b's question.
        if reason == .user,
           !usesLive || (seconds >= Summarizer.automaticFrom && Prefs.summarisesAutomatically) {
            finisher.begin(subtitle: title)
        }
        let language = c.language
        Task {
            if usesLive, let segments = await preview?.finish() {
                let transcript = Transcriber.transcript(segments, language: language)
                await Task.detached { try? transcript.write(to: dir, title: title) }.value
                await reload()
            } else {
                preview?.cancel()
            }
            await Task.detached { _ = Transcode.toAAC(dir.appending(path: "mic.caf")) }.value
            phases[id] = nil
            await reload()
            drain()
        }
    }

    /// A conversation only after Everyone Agreed (§4): its record comes along.
    /// With the consent step off (`Ask.isEnabled`), at the tap, without one.
    nonisolated static func mayStart(_ kind: Meta.Kind, consent: Meta.Consent?) -> Bool {
        kind != .conversation || consent != nil || !Ask.isEnabled
    }

    /// §8.2's third rule: until Parakeet is downloaded, the live analyzer's
    /// finalised results are the transcript when they cover the whole file
    /// without a gap: a foreground take, no interruption, a live preview throughout.
    nonisolated static func liveIsTranscript(reason: StopReason, wentBackground: Bool, previewFailed: Bool,
                                             parakeetDownloaded: Bool) -> Bool {
        !parakeetDownloaded && reason != .call && reason != .otherApp && !wentBackground && !previewFailed
    }

    /// §8.2's rules for the file: Transcribe Again in a language is Apple's in
    /// it (`again`); else Parakeet once it is downloaded; else Apple's in the
    /// recording's language once its model is here; nil: wait for one.
    nonisolated static func route(again: Bool, language: Language, parakeet: Bool, apple: SpeechModel.Status?) -> Route? {
        if parakeet, !again { return .parakeet }
        return apple == .downloaded ? .apple(language) : nil
    }

    // MARK: The queue

    private enum Job {
        case transcribe(Recording, Route), summarise(Recording, SummaryRoute), separate(Recording)
    }

    /// One at a time, newest first, while HoldFn is open or finishing after a Stop tap.
    private func drain() {
        guard !isFixture, work == nil else { return }
        attempted = []
        work = Task {
            while !Task.isCancelled, canWork, let job = nextJob() {
                switch job {
                case .transcribe(let recording, let route): await runTranscription(recording, route)
                case .summarise(let recording, let route): await runSummary(recording, route)
                case .separate(let recording): await runSeparation(recording)
                }
            }
            work = nil
            // A take still saving (the live text, AAC) isn't in the queue yet:
            // finish() drains again once it is, so the finishing task stays for it.
            guard !phases.values.contains(.saving) else { return }
            releaseIfIdle()
            // New transcripts and summaries to the Mac, the Mac's meetings here.
            if !appIsInBackground { Task { await syncWithMac() } }
            // In the background before the finishing task launched: it runs the queue when it does.
            if canWork || !finisher.isPending { finisher.end() }
        }
    }

    private var canWork: Bool { !appIsInBackground || finisher.isRunning }

    /// Settings › Your Mac › Sync (`LibrarySync`): reloads when meetings came in.
    func syncWithMac(force: Bool = false) async {
        guard !isFixture else { return }
        if await LibrarySync.shared.run(root: root, deleted: Store.deleted(in: base), force: force) { await reload() }
    }

    private func nextJob() -> Job? {
        let automatically = Prefs.summarisesAutomatically
        for recording in recordings where phases[recording.id] == nil {
            if recording.needsTranscript {
                guard !attempted.contains("t" + recording.id) else { continue }
                // Transcribe Again in a language is this iPhone's (Apple's in it).
                if MacLinkStore.shared.transcribesOnMac, again[recording.id] == nil {
                    attempted.insert("t" + recording.id)
                    return .transcribe(recording, .mac)
                }
                fetchParakeetIfMissing()
                let language = again[recording.id] ?? recording.language
                if let route = Self.route(again: again[recording.id] != nil, language: language,
                                          parakeet: parakeet == .downloaded, apple: models[language]) {
                    attempted.insert("t" + recording.id)
                    return .transcribe(recording, route)
                }
                if models[language] == .notDownloaded, !triedDownload.contains(language) { downloadModel(language) }
                continue
            }
            if separating.contains(recording.id), recording.hasTranscript {
                return .separate(recording)
            }
            if case .success(let route) = summaryRoute(for: recording), !attempted.contains("s" + recording.id),
               recording.wantsSummary(automatically: automatically && mayAutoSummarise(recording, route),
                                      requested: requested.contains(recording.id)) {
                // The summary model only while HoldFn is open (GPU, §8.2); Claude and ChatGPT only online.
                if route == .onDevice, appIsInBackground { continue }
                if case .cloud = route, !isOnline { continue }
                attempted.insert("s" + recording.id)
                return .summarise(recording, route)
            }
        }
        return nil
    }

    private func runTranscription(_ recording: Recording, _ route: Route) async {
        let id = recording.id
        phases[id] = .transcribing(0)
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor in self?.progress(id, .transcribing(fraction)) }
        }
        do {
            var route = route
            if route == .mac {
                do {
                    let transcript = try await macTranscript(recording, progress: report)
                    try transcript.write(to: recording.dir, title: recording.title)
                    waitingForMac.remove(id)
                    engineLog.info("transcribed \(id, privacy: .public) on the Mac: \(transcript.segments.count) segments")
                    phases[id] = nil
                    await reload(recording)
                    return
                } catch where MacLinkStore.shared.mode != .only && !Task.isCancelled {
                    // When Available: this iPhone, as if there were no Mac.
                    transcriberLog.info("Mac didn't transcribe \(id, privacy: .public), this iPhone instead: \(error.localizedDescription, privacy: .public)")
                    let language = recording.language
                    guard let local = Self.route(again: false, language: language, parakeet: parakeet == .downloaded,
                                                 apple: models[language]) else {
                        fetchParakeetIfMissing()
                        phases[id] = nil
                        await reload(recording)
                        return
                    }
                    route = local
                    phases[id] = .transcribing(0)
                } catch is MacLink.Unreachable {
                    // Mac Only: it waits for the Mac, with no error on the recording.
                    waitingForMac.insert(id)
                    throw CancellationError()
                }
            }
            let transcript: Transcript
            switch route {
            case .mac:
                throw MacLink.Failure("No Mac transcribed it.")
            case .parakeet:
                do {
                    transcript = try await parakeetTranscript(recording, progress: report)
                } catch let failure where !(Task.isCancelled || failure is CancellationError || appIsInBackground) {
                    // Rule 2's fallback: Apple's, in the recording's language, in the same job.
                    transcriberLog.error("parakeet failed on \(id, privacy: .public), Apple's instead: \(failure.localizedDescription, privacy: .public)")
                    // A model that didn't load is deleted (Parakeet's `loaded`): Not downloaded.
                    await refreshParakeet()
                    phases[id] = .transcribing(0)
                    do {
                        transcript = try await Transcriber.transcribe(recording.audio, language: recording.language, progress: report)
                    } catch let apple as Transcriber.Failure {
                        // No Apple transcriber for it on this iPhone, or not yet: Parakeet's
                        // reason is the one to show, with Try Again, not a silent wait.
                        if case .modelMissing = apple { downloadModel(recording.language) }
                        throw failure
                    }
                }
            case .apple(let language):
                transcript = try await Transcriber.transcribe(recording.audio, language: language, progress: report)
            }
            try transcript.write(to: recording.dir, title: recording.title)
            again[id] = nil
            engineLog.info("transcribed \(id, privacy: .public) (\(transcript.engine, privacy: .public)): \(transcript.segments.count) segments")
        } catch {
            failed(recording, error, transcript: true)
        }
        phases[id] = nil
        await reload(recording)
    }

    /// Parakeet's transcript; its language, recognised from the text, into
    /// meta.json (the Library's, and the summary's, §8.2); a conversation's
    /// speakers, or none and why not (`speakers_error`) if separating them
    /// fails (Meetfacts' rule).
    private func parakeetTranscript(_ recording: Recording, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        var segments = try await Parakeet.shared.transcribe(recording.audio, progress: progress)
        var speakersError: String?
        if recording.kind == .conversation, !segments.isEmpty {
            (segments, speakersError) = try await speakers(of: segments, recording)
        }
        let language = Language.recognised(in: segments.map(\.text).joined(separator: " "))
        if var meta = Store.readMeta(recording.dir), meta.locale != (language?.rawValue ?? meta.locale) || meta.speakersError != speakersError {
            meta.locale = language?.rawValue ?? meta.locale
            meta.speakersError = speakersError
            try Store.writeMeta(meta, to: recording.dir)
        }
        return Parakeet.transcript(segments)
    }

    /// A conversation's speakers (D15), or the segments as they were and why.
    /// Only a cancellation throws: the job then waits for the next foreground.
    private func speakers(of segments: [Transcript.Segment], _ recording: Recording) async throws -> ([Transcript.Segment], String?) {
        progress(recording.id, .separatingSpeakers)
        do {
            return Speakers.outcome(segments, labelled: Parakeet.label(segments, turns: try await Parakeet.shared.speakers(recording.audio)))
        } catch where !Task.isCancelled {
            transcriberLog.error("speakers of \(recording.id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return (segments, Speakers.reason(error, modelPresent: Parakeet.hasSpeakerModel))
        }
    }

    /// Separate Speakers (§5.4): the saved transcript's lines, labelled; no
    /// transcription again. The speaker model first if it's missing, on any
    /// network: the tap is the owner's choice (D17).
    private func runSeparation(_ recording: Recording) async {
        let id = recording.id
        separating.remove(id)
        // Only a tap downloads; one the model's arrival queued never does, so a model
        // that doesn't load can't loop through downloads (`queueMissingSpeakers`).
        let tapped = separateTapped.remove(id) != nil
        phases[id] = .separatingSpeakers
        do {
            var transcript = try Transcript.read(from: recording.dir)
            var reason: String?
            if !Parakeet.hasSpeakerModel {
                await fetch?.value
                if !Parakeet.hasSpeakerModel { reason = tapped ? await fetchSpeakerModel() : Speakers.missing }
            }
            if reason == nil { (transcript.segments, reason) = try await speakers(of: transcript.segments, recording) }
            // A model that doesn't load: the tap is the choice to download it again, then once more.
            if tapped, reason == Speakers.unloadable {
                Parakeet.deleteSpeakerModel()
                reason = await fetchSpeakerModel()
                if reason == nil { (transcript.segments, reason) = try await speakers(of: transcript.segments, recording) }
            }
            try transcript.write(to: recording.dir, title: recording.title)
            if var meta = Store.readMeta(recording.dir) {
                meta.speakersError = reason
                try Store.writeMeta(meta, to: recording.dir)
            }
            engineLog.info("speakers of \(id, privacy: .public): \(reason ?? "separated", privacy: .public)")
            // The speaker model's arrival may have queued it again meanwhile.
            separating.remove(id)
        } catch {
            if Task.isCancelled || error is CancellationError {
                separating.insert(id)
                if tapped { separateTapped.insert(id) }
            }
            engineLog.error("separating \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
        phases[id] = nil
        await reload(recording)
    }

    private func runSummary(_ recording: Recording, _ route: SummaryRoute) async {
        let id = recording.id
        var route = route
        phases[id] = .summarising(.starting)
        if route == .mac, let pairing = MacLinkStore.shared.summariser {
            do {
                let transcript = try Data(contentsOf: recording.dir.appendingPathComponent("transcript.json"))
                let summary = try await macSummary(transcript, recording: recording, pairing: pairing)
                try summary.write(to: recording.dir, title: recording.name ?? summary.title ?? recording.title)
                requested.remove(id)
                phases[id] = nil
                await reload(recording)
                return
            } catch {
                engineLog.info("Mac didn't summarise \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
                // Mac Only, or no engine here: it waits for the Mac (unreachable) or says why.
                if MacLinkStore.shared.mode == .only || Task.isCancelled {
                    failed(recording, error is MacLink.Unreachable ? CancellationError() : error, transcript: false)
                    phases[id] = nil
                    await reload(recording)
                    return
                }
                // The summary model only in the foreground (§8.2); Claude and ChatGPT only online.
                guard case .success(let local) = localSummaryRoute(for: recording),
                      !(local == .onDevice && appIsInBackground), local == .apple || local == .onDevice || isOnline else {
                    failed(recording, error is MacLink.Unreachable ? CancellationError() : error, transcript: false)
                    phases[id] = nil
                    await reload(recording)
                    return
                }
                route = local
                phases[id] = .summarising(.starting)
            }
        }
        do {
            let text = try Transcript.read(from: recording.dir).plainText
            let engine: any SummaryEngine
            switch route {
            case .mac:
                throw SummaryError.unavailable("Pair a Mac with Meetfacts in Settings › Your Mac.")
            case .apple:
                engine = AppleSummaryEngine()
            case .onDevice:
                // Parakeet's half gigabyte goes first; a kill from here on is found by the next launch.
                await Parakeet.shared.release()
                markRunning(recording, true)
                onDeviceRunning = true
                engine = try await LocalSummaryEngine.load()
            case .cloud(let provider):
                guard let key = Keychain.key(provider.account) else { throw SummaryError.unavailable("Add your \(provider.company) API key in Settings › Summaries.") }
                engine = CloudSummaryEngine(provider: provider, model: Prefs.model(provider), key: key)
            }
            let summary = try await Summarizer.summarize(text: text, language: recording.language, engine: engine) { [weak self] stage in
                Task { @MainActor in self?.progress(id, .summarising(stage)) }
            }
            try summary.write(to: recording.dir, title: recording.name ?? summary.title ?? recording.title)
            requested.remove(id)
        } catch {
            failed(recording, error, transcript: false)
        }
        if route == .onDevice {
            onDeviceRunning = false
            LocalSummaryEngine.released()
            markRunning(recording, false)
        }
        phases[id] = nil
        await reload(recording)
    }

    nonisolated static var summaryModelStatus: SpeechModel.Status {
        SummaryModel.isSupported ? (SummaryModel.isDownloaded ? .downloaded : .notDownloaded) : .unavailable
    }

    /// `summary_running`, while the summary model runs (§8.2).
    private func markRunning(_ recording: Recording, _ running: Bool) {
        guard var meta = Store.readMeta(recording.dir) else { return }
        meta.summaryRunning = running ? .now : nil
        try? Store.writeMeta(meta, to: recording.dir)
    }

    /// At launch: an on-device summary an earlier process started and never
    /// ended was killed, likely for memory. Couldn't summarise, not a second
    /// run that could be killed at every launch; Try Again runs it.
    private func markStoppedSummaries() {
        for recording in recordings {
            guard let started = recording.meta.summaryRunning, started < launched, var meta = Store.readMeta(recording.dir) else { continue }
            meta.summaryRunning = nil
            if recording.summary == nil { meta.summaryError = SummaryError.stopped.errorDescription }
            try? Store.writeMeta(meta, to: recording.dir)
            engineLog.error("summary of \(recording.id, privacy: .public) stopped by a kill")
        }
    }

    /// Which engine a summary of `recording` gets now, or why none (§8.2).
    private func summaryRoute(for recording: Recording) -> Result<SummaryRoute, SummaryError> {
        // Your Mac, and Automatic: Meetfacts on the Mac first, when it is paired.
        if summaryChoice == .automatic || summaryChoice == .mac, MacLinkStore.shared.summariser != nil { return .success(.mac) }
        return localSummaryRoute(for: recording)
    }

    /// This iPhone's own engine for it, as if there were no Mac.
    private func localSummaryRoute(for recording: Recording) -> Result<SummaryRoute, SummaryError> {
        Summarizer.route(summaryChoice, appleReason: summaryUnavailable[recording.language],
                         model: summaryModel, keys: cloudKeys)
    }

    /// Summarise Automatically may use `route` for `recording`: Claude and ChatGPT only for
    /// recordings started after their one-time confirmation, so choosing one never sends the
    /// recordings already there; those keep a Summarise button (D19). Fixtures count as confirmed.
    private func mayAutoSummarise(_ recording: Recording, _ route: SummaryRoute) -> Bool {
        guard case .cloud(let provider) = route else { return true }
        return Self.sendsAutomatically(started: recording.meta.started,
                                       confirmed: isFixture ? .distantPast : Prefs.confirmed(provider))
    }

    nonisolated static func sendsAutomatically(started: Date, confirmed: Date?) -> Bool {
        confirmed.map { started >= $0 } ?? false
    }

    /// The Summarise button's footer: who gets the transcript.
    static func by(_ route: SummaryRoute) -> String {
        switch route {
        case .apple: "By Apple Intelligence on this iPhone."
        case .onDevice: "By \(SummaryModel.name) on this iPhone."
        case .mac: "By Meetfacts on \(MacLinkStore.shared.summariser?.name ?? "your Mac")."
        case .cloud(let provider): "By \(Prefs.model(provider).name) at \(provider.company). The transcript goes to \(provider.company)."
        }
    }

    private func progress(_ id: Recording.ID, _ phase: Phase) {
        guard phases[id] != nil else { return }
        // Parakeet's last progress may arrive after it finished.
        if case .transcribing = phase, phases[id] == .separatingSpeakers { return }
        phases[id] = phase
        switch phase {
        case .transcribing(let fraction): finisher.report("Transcribing", fraction)
        case .separatingSpeakers: finisher.report("Separating speakers", 1)
        case .summarising(.starting): finisher.report("Summarising", 0)
        case .summarising(.condensing(let part, let of)): finisher.report("Summarising", Double(part - 1) / Double(of))
        case .summarising(.writing): finisher.report("Summarising", 0.9)
        case .saving: break
        }
    }

    /// A failure is the recording's only when HoldFn was open and nothing cut
    /// it short; otherwise it waits for the next foreground. The audio stays, always.
    private func failed(_ recording: Recording, _ error: Error, transcript: Bool) {
        let transient = Task.isCancelled || error is CancellationError || (error as? SummaryError) == .rateLimited
            || appIsInBackground || CloudSummaryEngine.isOffline(error)
            || { if case Transcriber.Failure.modelMissing = error { true } else { false } }()
        engineLog.error("\(transcript ? "transcription" : "summary", privacy: .public) of \(recording.id, privacy: .public)\(transient ? " deferred" : " failed", privacy: .public): \(error.localizedDescription, privacy: .public)")
        guard !transient, var meta = Store.readMeta(recording.dir) else { return }
        if transcript {
            meta.transcribeError = error.localizedDescription
        } else {
            meta.summaryError = error.localizedDescription
        }
        try? Store.writeMeta(meta, to: recording.dir)
    }

    // MARK: Your Mac

    /// The recording transcribed by a paired Mac (`MacLinkStore`): each that
    /// may transcribe, the last seen first. A conversation's speakers are
    /// the Mac's when it labels them (Meetfacts), else this iPhone's, as
    /// after Parakeet. Throws `MacLink.Unreachable` when none answered.
    private func macTranscript(_ recording: Recording, progress: @escaping @Sendable (Double) -> Void) async throws -> Transcript {
        let store = MacLinkStore.shared
        var lastError: Error = MacLink.Unreachable(name: "Your Mac")
        defer { onMac[recording.id] = nil }
        for pairing in store.transcribers {
            let result: MacLink.Transcript
            onMac[recording.id] = pairing.name
            do {
                result = try await LinkClient.transcribe(recording.audio, speakers: recording.kind == .conversation,
                                                         language: nil, pairing: pairing, device: MacLinkStore.device, progress: progress)
            } catch let away as MacLink.Unreachable {
                store.noteUnreachable(pairing, away)
                lastError = away
                continue
            }
            var segments = result.segments.map { Transcript.Segment(speaker: $0.speaker, start_ms: $0.start_ms, end_ms: $0.end_ms, text: $0.text) }
            var speakersError: String?
            if recording.kind == .conversation, !segments.isEmpty, result.speakers != true {
                (segments, speakersError) = try await speakers(of: segments, recording)
            }
            let language = Language.recognised(in: segments.map(\.text).joined(separator: " "))
            if var meta = Store.readMeta(recording.dir), meta.locale != (language?.rawValue ?? meta.locale) || meta.speakersError != speakersError {
                meta.locale = language?.rawValue ?? meta.locale
                meta.speakersError = speakersError
                try Store.writeMeta(meta, to: recording.dir)
            }
            return Transcript(engine: result.engine, model: "\(result.model) on \(pairing.name)",
                              created_at: Date.now.formatted(.iso8601), segments: segments)
        }
        throw lastError
    }

    /// A summary written by Meetfacts on the Mac, in its own engine's name.
    private func macSummary(_ transcript: Data, recording: Recording, pairing: MacLink.Pairing) async throws -> MeetingSummary {
        let id = recording.id
        let (json, model) = try await LinkClient.summarise(transcript, language: recording.language.rawValue, pairing: pairing,
                                                          device: MacLinkStore.device) { [weak self] stage in
            Task { @MainActor in self?.progress(id, .summarising(stage == "writing" ? .writing : .starting)) }
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var summary = try decoder.decode(MeetingSummary.self, from: json)
        summary.engine = "\(model) on \(pairing.name)"
        summary.generatedAt = .now
        guard !summary.isEmpty else { throw SummaryError.unavailable("Your Mac's summary came back empty.") }
        return summary
    }

    // MARK: Speech model

    /// Parakeet's download (D14): onboarding's and Settings' Download and
    /// Download Now, on any network; `automatically` (after the first Stop
    /// that finds it missing, or for a recording waiting for it, once per
    /// foreground) only on Wi-Fi, else it waits for Wi-Fi (D17).
    func downloadParakeet(automatically: Bool = false) {
        guard !isFixture, !fetchingParakeet else { return }
        guard mayDownload(automatically: automatically) else {
            if !waitsForWiFi { transcriberLog.info("speech model download waits for Wi-Fi") }
            waitsForWiFi = true
            return
        }
        waitsForWiFi = false
        fetchingParakeet = true
        triedParakeet = true
        // Only the speaker model missing: Parakeet stays Downloaded and keeps transcribing.
        let shows = parakeet != .downloaded
        if shows { parakeet = .downloading(0) }
        let task = Task {
            do {
                try await Parakeet.shared.download { status in
                    Task { @MainActor in if shows, self.fetchingParakeet { self.parakeet = status } }
                }
            } catch _ where Task.isCancelled {
                transcriberLog.info("speech model download stopped off Wi-Fi")
            } catch {
                transcriberLog.error("speech model download: \(error.localizedDescription, privacy: .public)")
            }
            automaticFetch = nil
            fetch = nil
            fetchingParakeet = false
            await refreshParakeet(downloaded: true)
            // Stopped off Wi-Fi, or a tapped one failed off Wi-Fi: the automatic
            // rule again, which waits for Wi-Fi and then resumes from the partial
            // files. Only while it may not start, so it can't loop on Wi-Fi.
            if Task.isCancelled || !mayDownload(automatically: true) {
                triedParakeet = false
                fetchParakeetIfMissing()
            }
            drain()
        }
        fetch = task
        if automatically { automaticFetch = task }
    }

    /// Settings' speaker model row: its 21 MB alone, on any network (D17).
    func downloadSpeakerModel() {
        guard !isFixture, !fetchingParakeet else { return }
        fetchingParakeet = true
        // `fetch`, so Separate Speakers waits for it instead of starting a second download.
        fetch = Task {
            _ = await fetchSpeakerModel()
            fetch = nil
            drain()
        }
    }

    /// The speaker model alone; why it isn't here after, or nil.
    private func fetchSpeakerModel() async -> String? {
        fetchingParakeet = true
        var reason: String?
        do {
            try await Parakeet.shared.downloadSpeakers()
        } catch {
            transcriberLog.error("speaker model download: \(error.localizedDescription, privacy: .public)")
            reason = "The speaker model didn't download: \(error.localizedDescription)"
        }
        fetchingParakeet = false
        await refreshParakeet(downloaded: true)
        return Parakeet.hasSpeakerModel ? nil : reason ?? Speakers.missing
    }

    /// The speaker model arrived, or came again (D15): conversations that missed
    /// it or couldn't load it get their speakers, read from disk, so one
    /// transcribed meanwhile counts. Queued like this, a separation never downloads.
    private func queueMissingSpeakers() {
        for recording in recordings where recording.kind == .conversation
            && [Speakers.missing, Speakers.unloadable].contains(Store.readMeta(recording.dir)?.speakersError) {
            separating.insert(recording.id)
        }
    }

    private func fetchParakeetIfMissing() {
        guard !triedParakeet, parakeet == .notDownloaded || parakeet == .downloaded && !Parakeet.hasSpeakerModel else { return }
        downloadParakeet(automatically: true)
    }

    /// Wi-Fi came or went (D17): a download waiting for it starts while HoldFn
    /// is open; an automatic one stops when the network stops being Wi-Fi.
    private func networkChanged(_ path: NWPath) {
        self.path = path
        let online = path.status == .satisfied
        if online != isOnline {
            isOnline = online
            // A cloud summary that waited for the network.
            if online { drain() }
        }
        if !mayDownload(automatically: true) {
            automaticFetch?.cancel()
        } else if waitsForWiFi, !appIsInBackground {
            fetchParakeetIfMissing()
        }
    }

    private func mayDownload(automatically: Bool) -> Bool {
        Self.mayDownload(automatically: automatically, satisfied: path?.status == .satisfied,
                         expensive: path?.isExpensive ?? true, constrained: path?.isConstrained ?? true)
    }

    /// D17: Download, tapped, on any network; automatically only on Wi-Fi or
    /// another network that isn't expensive (cellular, a hotspot), and not in
    /// Low Data Mode.
    nonisolated static func mayDownload(automatically: Bool, satisfied: Bool, expensive: Bool, constrained: Bool) -> Bool {
        !automatically || satisfied && !expensive && !constrained
    }

    /// After a download (`downloaded`), conversations that missed the speaker model
    /// are queued even if it was there before: fetched again after a failed load, or
    /// skipped while FluidAudio was online.
    private func refreshParakeet(downloaded: Bool = false) async {
        parakeet = Parakeet.isDownloaded ? .downloaded : .notDownloaded
        let had = hasSpeakerModel
        hasSpeakerModel = Parakeet.hasSpeakerModel
        if hasSpeakerModel, !had || downloaded { queueMissingSpeakers() }
        parakeetBytes = await Task.detached { Store.size(of: Parakeet.folder) }.value
    }

    /// Parakeet's half a gigabyte goes when HoldFn is in the background with
    /// nothing left to do (§8.2); a memory warning releases it too.
    private func releaseIfIdle() {
        guard appIsInBackground, work == nil, capture?.isLive != true else { return }
        Task { await Parakeet.shared.release() }
    }

    /// Apple's model: Settings' and onboarding's Download; also started when a
    /// take starts without it, and when a recording waits for it.
    func downloadModel(_ language: Language) {
        guard !isFixture, !downloading.contains(language) else { return }
        downloading.insert(language)
        triedDownload.insert(language)
        models[language] = .downloading(0)
        Task {
            do {
                try await SpeechModel.download(language) { fraction in
                    Task { @MainActor in
                        if self.downloading.contains(language) { self.models[language] = .downloading(fraction) }
                    }
                }
            } catch {
                engineLog.error("speech model \(language.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            downloading.remove(language)
            models[language] = await SpeechModel.status(language)
            drain()
        }
    }

    // MARK: Reading state

    func status(of recording: Recording) -> Status {
        if capture?.isLive == true, capture?.id == recording.id { return .recording }
        switch phases[recording.id] {
        case .transcribing(let fraction)?: return .transcribing(fraction)
        case .separatingSpeakers?: return .separatingSpeakers
        case .summarising(let stage)?: return .summarising(stage)
        case .saving? where recording.preview == nil: return .saving
        default: break
        }
        if separating.contains(recording.id), recording.preview != nil { return .separatingSpeakers }
        if let preview = recording.preview { return preview.isEmpty ? .noSpeech : .ready }
        if let error = recording.meta.transcribeError { return .transcribeFailed(error) }
        if recording.meta.ended == nil { return .saving }
        if waitingForMac.contains(recording.id), MacLinkStore.shared.mode == .only { return .waitingForMac }
        if MacLinkStore.shared.transcribesOnMac, again[recording.id] == nil { return .waitingToTranscribe }
        let language = again[recording.id] ?? recording.language
        let route = Self.route(again: again[recording.id] != nil, language: language,
                               parakeet: parakeet == .downloaded, apple: models[language])
        return route == nil ? .waitingForModel : .waitingToTranscribe
    }

    func summaryStatus(of recording: Recording) -> SummaryStatus {
        if let summary = recording.summary { return .ready(summary) }
        if case .summarising(let stage)? = phases[recording.id] { return .summarising(stage) }
        guard let preview = recording.preview, !preview.isEmpty else { return .none }
        if let error = recording.meta.summaryError { return .failed(error) }
        switch summaryRoute(for: recording) {
        case .failure(let why):
            if case .downloading(let fraction) = summaryModel, summaryChoice == .automatic || summaryChoice == .onDevice {
                return .downloadingModel(fraction)
            }
            return .unavailable(why.errorDescription ?? "")
        case .success(let route):
            guard recording.wantsSummary(automatically: Prefs.summarisesAutomatically && mayAutoSummarise(recording, route),
                                         requested: requested.contains(recording.id)) else {
                return .offered(route)
            }
            if case .cloud(let provider) = route, !isOnline {
                return .waiting("Summarises when this iPhone is online. Then the transcript goes to \(provider.company).")
            }
            return .pending
        }
    }

    // MARK: Actions on a recording

    func rename(_ recording: Recording, to name: String) async {
        do { try Store.rename(recording.dir, to: name) } catch { engineLog.error("rename: \(error.localizedDescription, privacy: .public)") }
        await reload(recording)
    }

    /// To Recently Deleted (§7).
    func delete(_ recording: Recording) async {
        do { try Store.moveToDeleted(recording.dir, base: base) } catch { engineLog.error("delete: \(error.localizedDescription, privacy: .public)") }
        await reload()
    }

    func restore(_ recording: Recording) async {
        do { try Store.restore(recording.dir, base: base) } catch { engineLog.error("restore: \(error.localizedDescription, privacy: .public)") }
        await reload()
        drain()
    }

    /// Delete Now, after "This can't be undone." (§7).
    func deleteNow(_ recording: Recording) async {
        do { try Store.deleteNow(recording.dir) } catch { engineLog.error("delete now: \(error.localizedDescription, privacy: .public)") }
        await reload()
    }

    /// Transcribe Again… (Automatically: nil; a language: Apple's in it,
    /// remembered until it runs, §8.2), and Try Again after Couldn't transcribe.
    func transcribeAgain(_ recording: Recording, language: Language? = nil) async {
        again[recording.id] = language
        do { try Store.reset(recording.dir, transcript: true, locale: language) } catch { engineLog.error("reset: \(error.localizedDescription, privacy: .public)") }
        await reload(recording)
        drain()
    }

    /// Summarise, Summarise Again, and Try Again after Couldn't summarise.
    func summarise(_ recording: Recording) async {
        do { try Store.reset(recording.dir, transcript: false) } catch { engineLog.error("reset: \(error.localizedDescription, privacy: .public)") }
        requested.insert(recording.id)
        await reload(recording)
        drain()
    }

    /// Separate Speakers (§5.4), on a conversation without them.
    func separateSpeakers(_ recording: Recording) {
        separating.insert(recording.id)
        separateTapped.insert(recording.id)
        drain()
    }

    /// Settings › Summaries › Engine, after the one-time confirmation for a cloud engine.
    func choose(_ choice: SummaryChoice) {
        summaryChoice = choice
        guard !isFixture else { return }
        UserDefaults.standard.set(choice.rawValue, forKey: Prefs.summaryEngine)
        drain()
    }

    /// Save, or Remove Key (nil), in the Keychain only (§7).
    func setKey(_ key: String?, for provider: CloudProvider) {
        guard !isFixture else { return }
        do { try Keychain.setKey(key?.trimmingCharacters(in: .whitespacesAndNewlines), account: provider.account) } catch {
            summaryLog.error("keychain: \(error.localizedDescription, privacy: .public)")
        }
        cloudKeys = Set(CloudProvider.allCases.filter { Keychain.hasKey($0.account) })
        drain()
    }

    /// Settings' Download (D18): on any network, never by itself; left or
    /// failed, "Download stopped", and the next tap starts the weights again.
    func downloadSummaryModel() {
        guard !isFixture, summaryModel == .notDownloaded else { return }
        summaryModelStopped = false
        summaryModel = .downloading(0)
        Task {
            do {
                try await SummaryModel.download { fraction in
                    Task { @MainActor in if case .downloading = self.summaryModel { self.summaryModel = .downloading(fraction) } }
                }
            } catch {
                summaryLog.error("summary model download: \(error.localizedDescription, privacy: .public)")
            }
            summaryModel = Self.summaryModelStatus
            summaryModelStopped = summaryModel != .downloaded
            drain()
        }
    }

    /// Settings › Storage: what the models take now.
    func measureModels() async {
        guard !isFixture else { return }
        let (speech, summary) = await Task.detached {
            (Store.size(of: Parakeet.folder), Store.size(of: SummaryModel.folder))
        }.value
        speechModelBytes = speech
        summaryModelBytes = summary
    }

    /// Settings › Storage › Delete: the summary model's 2.3 GB, not while it
    /// downloads or summarises. Download in Settings › Summaries brings it back.
    func deleteSummaryModel() async {
        guard !isFixture, !onDeviceRunning else { return }
        if case .downloading = summaryModel { return }
        let folder = SummaryModel.folder
        await Task.detached { try? FileManager.default.removeItem(at: folder) }.value
        summaryModel = Self.summaryModelStatus
        summaryModelStopped = false
        await measureModels()
    }

    /// Share › Audio (§5.4): an `.m4a` named after the recording, exported when shared.
    func audioToShare(_ recording: Recording) async throws -> URL {
        let name = recording.title.replacingOccurrences(of: "/", with: "-")
        // The share sheet sends a copy; the last export goes with the next one.
        let folder = FileManager.default.temporaryDirectory.appending(path: "Share", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(name).m4a")
        try await Transcode.exportM4A(from: recording.audio, to: url)
        return url
    }

    // MARK: Fixtures

    /// What no file can say, for `-HoldFnFixture` (§8.1).
    func showFixture(capture: Capture?, phases: [Recording.ID: Phase] = [:], models: [Language: SpeechModel.Status],
                     parakeet: SpeechModel.Status, waitsForWiFi: Bool = false, summaryUnavailable: [Language: String] = [:],
                     summaryChoice: SummaryChoice = .automatic, cloudKeys: Set<CloudProvider> = [],
                     summaryModel: SpeechModel.Status = Engine.summaryModelStatus, isOnline: Bool = true,
                     onMac: [Recording.ID: String] = [:]) {
        guard isFixture else { return }
        self.onMac = onMac
        recordings = Store.list(root)
        deleted = Store.list(Store.deleted(in: base))
        storageBytes = Store.size(of: root) + Store.size(of: Store.deleted(in: base))
        speechModelBytes = parakeet == .downloaded ? 506_000_000 : 0
        summaryModelBytes = summaryModel == .downloaded ? 2_270_000_000 : 0
        self.capture = capture
        self.phases = phases
        self.models = models
        self.parakeet = parakeet
        parakeetBytes = parakeet == .downloaded ? 483_000_000 : 0
        self.waitsForWiFi = waitsForWiFi
        self.summaryUnavailable = summaryUnavailable
        hasSpeakerModel = parakeet == .downloaded
        self.summaryChoice = summaryChoice
        self.cloudKeys = cloudKeys
        self.summaryModel = summaryModel
        self.isOnline = isOnline
    }
}

/// `UIApplication.shared` doesn't exist in the widget extension, which
/// compiles Shared/ but never runs the engine.
@MainActor private var appIsInBackground: Bool {
    #if WIDGET_EXTENSION
    false
    #else
    UIApplication.shared.applicationState == .background
    #endif
}

/// The continued-processing task a Stop tap starts (§8.2): HoldFn keeps
/// transcribing and summarising with the system's progress if the user
/// leaves. Accepted or not is S-3b's question; when it isn't, the work waits
/// for the next foreground.
@MainActor
final class Finisher {
    var onExpiration: (() -> Void)?
    /// The task launched: the queue can run.
    var onRun: (() -> Void)?
    private var task: BGContinuedProcessingTask?
    private var wanted = false

    var isRunning: Bool { task != nil }
    /// Submitted, not launched yet.
    var isPending: Bool { wanted && task == nil }

    func begin(subtitle: String) {
        guard !wanted else { return }
        wanted = true
        // One identifier per request: the scheduler kills an app that registers one twice.
        let id = "com.holdfn.HoldFn.finish.\(UUID().uuidString)"
        let registered = BGTaskScheduler.shared.register(forTaskWithIdentifier: id, using: .main) { [weak self] task in
            MainActor.assumeIsolated { self?.adopt(task) }
        }
        guard registered else {
            engineLog.error("finishing task not registered")
            return
        }
        let request = BGContinuedProcessingTaskRequest(identifier: id, title: "Transcribing", subtitle: subtitle)
        request.strategy = .fail
        if #available(iOS 27.0, *) {
            BGTaskScheduler.shared.submitTaskRequest(request) { [weak self] error in
                guard let error else { return }
                engineLog.info("finishing task not accepted: \(error.localizedDescription, privacy: .public)")
                Task { @MainActor in self?.notAccepted() }
            }
        } else {
            do { try BGTaskScheduler.shared.submit(request) } catch {
                engineLog.info("finishing task not accepted: \(error.localizedDescription, privacy: .public)")
                notAccepted()
            }
        }
    }

    func report(_ title: String, _ fraction: Double) {
        guard let task else { return }
        if task.title != title { task.updateTitle(title, subtitle: task.subtitle) }
        task.progress.completedUnitCount = Int64(min(1, max(0, fraction)) * 100)
    }

    /// The queue is empty.
    func end() {
        wanted = false
        task?.progress.completedUnitCount = 100
        task?.setTaskCompleted(success: true)
        task = nil
    }

    private func adopt(_ task: BGTask) {
        guard wanted, let task = task as? BGContinuedProcessingTask else {
            task.setTaskCompleted(success: true)
            return
        }
        task.progress.totalUnitCount = 100
        // Not main-actor isolated: the system calls it on a queue of its own.
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in self?.expired() }
        }
        self.task = task
        engineLog.info("finishing task running")
        onRun?()
    }

    /// The work waits for the next foreground.
    private func notAccepted() {
        if task == nil { wanted = false }
    }

    private func expired() {
        engineLog.info("finishing task expired; the rest waits for the next foreground")
        task?.setTaskCompleted(success: false)
        task = nil
        wanted = false
        onExpiration?()
    }
}
