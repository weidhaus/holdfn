import AVFoundation
import Foundation
import NaturalLanguage
import os

/// UserDefaults keys of Settings (§5.5).
enum Prefs {
    static let appearance = "appearance"
    static let language = "language"
    static let summariseAutomatically = "summariseAutomatically"
    /// Settings › Last Shared File (§6.5): the last open and what came of it.
    static let lastOpen = "lastOpen"
    /// Settings › Summaries (D18, D19): `SummaryChoice`'s raw value; the cloud models; the
    /// date of each provider's one-time confirmation.
    static let summaryEngine = "summaryEngine"
    static let claudeModel = "claudeModel"
    static let openAIModel = "openAIModel"
    static let cloudConsent = "cloudConsent"

    /// The recording language Settings picked, else the iPhone's.
    static var defaultLanguage: Language {
        UserDefaults.standard.string(forKey: language).flatMap(Language.init) ?? .preferred
    }

    /// On unless Settings turned it off.
    static var summarisesAutomatically: Bool {
        UserDefaults.standard.object(forKey: summariseAutomatically) as? Bool ?? true
    }

    static var summaryChoice: SummaryChoice {
        UserDefaults.standard.string(forKey: summaryEngine).flatMap(SummaryChoice.init) ?? .automatic
    }

    /// The model picked for a provider, else its default.
    static func model(_ provider: CloudProvider) -> CloudModel {
        let id = UserDefaults.standard.string(forKey: provider == .anthropic ? claudeModel : openAIModel)
        return provider.models.first { $0.id == id } ?? provider.models[0]
    }

    /// When the one-time "Send transcripts to Anthropic?" was answered with Use Claude, else nil.
    static func confirmed(_ provider: CloudProvider) -> Date? {
        (UserDefaults.standard.dictionary(forKey: cloudConsent) ?? [:])[provider.rawValue] as? Date
    }

    static func confirm(_ provider: CloudProvider) {
        var answers = UserDefaults.standard.dictionary(forKey: cloudConsent) ?? [:]
        answers[provider.rawValue] = Date.now
        UserDefaults.standard.set(answers, forKey: cloudConsent)
    }
}

let storeLog = Logger(subsystem: "com.holdfn.HoldFn", category: "store")

/// `meta.json`: Meetfacts' keys (`started`, `ended`, `duration_seconds`,
/// `files`), so Meetfacts reads the folder as it is (§7), plus HoldFn's own.
/// HoldFn's keys are optional, so a folder Meetfacts wrote reads too.
struct Meta: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case note, conversation, imported
    }

    /// Where an interruption stopped the recording (§5.3): `call` when
    /// CXCallObserver reported a call that hadn't ended, else `other`.
    struct Interruption: Codable, Hashable, Sendable {
        enum Reason: String, Codable, Sendable { case call, other }
        var atMs: Int
        var reason: Reason

        enum CodingKeys: String, CodingKey {
            case atMs = "at_ms", reason
        }
    }

    /// The owner's tap on Everyone Agreed (§4): only that, not the others' yes,
    /// which is in the first seconds of the audio.
    struct Consent: Codable, Hashable, Sendable {
        var confirmedAt: Date
        var language: String
        var wording: String

        enum CodingKeys: String, CodingKey {
            case confirmedAt = "confirmed_at", language, wording
        }
    }

    var started: Date
    var ended: Date?
    var durationSeconds: Int?
    var files: [String: String] = ["mic": "mic.caf"]
    var kind: Kind?
    /// `de-DE` or `en-US`, `Language`'s raw values.
    var locale: String?
    var interrupted: Interruption?
    var consent: Consent?
    var recovered: Bool?
    var sourceName: String?
    /// When it went to Recently Deleted; removed 30 days later (§7).
    var deletedAt: Date?
    /// Why the last transcription or summary failed, so it isn't retried at
    /// every launch; Try Again clears it.
    var transcribeError: String?
    var summaryError: String?
    /// Why a conversation Parakeet transcribed has no speakers (D15): the
    /// model missing, the diarizer's error, one speaker heard. Separate
    /// Speakers and Transcribe Again clear it.
    var speakersError: String?
    /// An on-device summary started then and hasn't ended (§8.2): found by a
    /// later launch, it is Couldn't summarise instead of a second run.
    var summaryRunning: Date?

    enum CodingKeys: String, CodingKey {
        case started, ended, files, kind, locale, interrupted, consent, recovered
        case durationSeconds = "duration_seconds"
        case sourceName = "source_name"
        case deletedAt = "deleted_at"
        case transcribeError = "transcribe_error"
        case summaryError = "summary_error"
        case speakersError = "speakers_error"
        case summaryRunning = "summary_running"
    }
}

/// The question to read out before a conversation (§4), and the line after
/// starting. German wording for German speakers (D8).
enum Ask: String, CaseIterable, Identifiable, Sendable {
    case sie, du, english

    /// The consent step (§4). Off: Record a Conversation (the button, Record
    /// Again) starts recording at the tap, with no consent sheet, no 10 s "Ask"
    /// prompt and no `consent` in `meta.json`; onboarding drops its "Other
    /// people" line; fixture conversations carry no consent record.
    /// Disabled by the owner on 2026-10-10; set to true to bring it back.
    /// Also update then the "disabled" notes in the spec (§4, D12) and
    /// iOS/README.md.
    static let isEnabled = false

    var id: String { rawValue }

    var name: String {
        switch self {
        case .sie: "Deutsch, Sie"
        case .du: "Deutsch, du"
        case .english: "English"
        }
    }

    var question: String {
        switch self {
        case .sie:
            "Bevor wir anfangen: Ich würde unser Gespräch gern aufnehmen, damit ich es später als Text und Zusammenfassung nachlesen kann. Die Aufnahme bleibt bei mir und geht an niemanden weiter. Sind Sie damit einverstanden?"
        case .du:
            "Bevor wir anfangen: Ich würde unser Gespräch gern aufnehmen, damit ich es später als Text und Zusammenfassung nachlesen kann. Die Aufnahme bleibt bei mir und geht an niemanden weiter. Bist du einverstanden?"
        case .english:
            "Before we start: I'd like to record this conversation so I can read it back later as text and a summary. The recording stays with me and isn't shared with anyone. Is that all right with you?"
        }
    }

    var afterStart: String {
        self == .english ? "We're recording now – is everyone OK with that?" : "Die Aufnahme läuft – sind alle einverstanden?"
    }

    /// The segment the sheet opens on: the recording's language.
    static func `default`(for language: Language) -> Ask { language == .german ? .sie : .english }
}

/// One recording folder, as the Library needs it. Transcripts can run to
/// megabytes, so only their first words are kept here.
struct Recording: Identifiable, Hashable, Sendable {
    let dir: URL
    var meta: Meta
    /// The user's name for it, `name.txt`.
    var name: String?
    var summary: MeetingSummary?
    /// The transcript's first words: nil without a transcript, empty when it
    /// holds no speech.
    var preview: String?

    var id: String { dir.lastPathComponent }
    var audio: URL { dir.appending(path: meta.files["mic"] ?? "mic.caf") }
    var kind: Meta.Kind { meta.kind ?? .note }
    var language: Language { meta.locale.flatMap(Language.init) ?? Prefs.defaultLanguage }
    var duration: TimeInterval { TimeInterval(meta.durationSeconds ?? 0) }
    var hasTranscript: Bool { preview != nil }
    /// A meeting synced from Meetfacts on the Mac comes without its audio.
    var hasAudio: Bool { FileManager.default.fileExists(atPath: audio.path) }
    /// Meetfacts on the Mac made it: its meta.json has no `kind`, which
    /// HoldFn always writes.
    var fromMac: Bool { meta.kind == nil && !hasAudio }

    /// The user's name, else the summary's title, else the time (§5.2).
    var title: String {
        name ?? summary?.title ?? "Recording \(meta.started.clockTime)"
    }

    /// Finished and never transcribed, or a failure Try Again cleared.
    var needsTranscript: Bool { meta.ended != nil && preview == nil && meta.transcribeError == nil }

    /// Automatically for 2 minutes or more (§1, §5.5), else when asked for.
    func wantsSummary(automatically: Bool, requested: Bool) -> Bool {
        guard let preview, !preview.isEmpty, summary == nil, meta.summaryError == nil else { return false }
        // A meeting from the Mac is summarised there, or when asked here.
        return requested || (automatically && !fromMac && duration >= Summarizer.automaticFrom)
    }
}

extension Date {
    /// "14:20", "00:40": 24 hours, zero-padded, so a time never reads as a
    /// duration (§2); "2:20 PM" where the iPhone uses 12 hours.
    var clockTime: String { Self.clock.string(from: self) }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        let twelve = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current)?.contains("a") == true
        f.dateFormat = twelve ? "h:mm a" : "HH:mm"
        return f
    }()
}

/// The recordings on disk (§7): `Documents/Recordings/<yyyy.MM.dd-HHmm>/`, one
/// folder each in Meetfacts' session layout, and `Documents/Recently Deleted/`.
/// The Library is rebuilt from the folders, so a folder changed in Files
/// never breaks it.
enum Store {
    static let recordingsFolder = "Recordings"
    static let deletedFolder = "Recently Deleted"
    static let keptDeleted: TimeInterval = 30 * 24 * 3600

    /// Below this, a recording stops and keeps everything (§5.3).
    static let stopBelow: Int64 = 200_000_000
    /// LPCM at 16 kHz, 16-bit mono: about 115 MB an hour.
    static let bytesPerHour: Int64 = 115_000_000

    static func recordings(in base: URL) -> URL { base.appending(path: recordingsFolder, directoryHint: .isDirectory) }
    static func deleted(in base: URL) -> URL { base.appending(path: deletedFolder, directoryHint: .isDirectory) }

    // MARK: Reading

    /// Newest first. Folder names are zero-padded timestamps, so name order is
    /// time order, also for a folder whose meta.json is unreadable.
    static func list(_ root: URL) -> [Recording] {
        let dirs = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return dirs
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .compactMap(load)
            .sorted { $0.id > $1.id }
    }

    static func load(_ dir: URL) -> Recording? {
        guard var meta = readMeta(dir) else { return nil }
        let preview = (try? Transcript.read(from: dir)).map { preview(of: $0) }
        // Meetfacts on the Mac writes no language: the transcript tells (kept in memory only).
        if meta.locale == nil, meta.kind == nil, let preview { meta.locale = guessLanguage(preview)?.rawValue }
        return Recording(dir: dir, meta: meta, name: name(in: dir), summary: summary(in: dir), preview: preview)
    }

    /// German or English, from the words; nil for anything else or too little.
    static func guessLanguage(_ text: String) -> Language? {
        let recogniser = NLLanguageRecognizer()
        recogniser.languageConstraints = [.german, .english]
        recogniser.processString(text)
        switch recogniser.dominantLanguage {
        case .german?: return .german
        case .english?: return .english
        default: return nil
        }
    }

    static func readMeta(_ dir: URL) -> Meta? {
        guard let data = try? Data(contentsOf: dir.appending(path: "meta.json")) else { return nil }
        return try? decoder.decode(Meta.self, from: data)
    }

    static func writeMeta(_ meta: Meta, to dir: URL) throws {
        try encoder.encode(meta).write(to: dir.appending(path: "meta.json"), options: .atomic)
    }

    static func summary(in dir: URL) -> MeetingSummary? {
        guard let data = try? Data(contentsOf: dir.appending(path: "summary.json")) else { return nil }
        return try? decoder.decode(MeetingSummary.self, from: data)
    }

    static func name(in dir: URL) -> String? {
        guard let text = try? String(contentsOf: dir.appending(path: "name.txt"), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The Library's line: the first words, about two lines' worth.
    static func preview(of transcript: Transcript) -> String {
        let text = transcript.segments.map(\.text).joined(separator: " ")
        return text.count > 160 ? String(text.prefix(160)) : text
    }

    // MARK: Writing

    /// A new folder for `meta`, named after its start (`-2`, `-3` on a clash),
    /// with meta.json written first, so recovery knows its kind and language.
    static func create(in root: URL, meta: Meta) throws -> URL {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let dir = uniqueFolder(in: root, named: folderFormat.string(from: meta.started))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try writeMeta(meta, to: dir)
        return dir
    }

    /// An empty name removes `name.txt`: the recording goes back to its summary's title or its time.
    static func rename(_ dir: URL, to name: String) throws {
        let url = dir.appending(path: "name.txt")
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if wanted.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try Data(wanted.utf8).write(to: url, options: .atomic)
        }
    }

    /// Removes what Transcribe Again or Summarise Again replaces, and the
    /// failure that stopped it, so the queue picks it up again.
    static func reset(_ dir: URL, transcript: Bool, locale: Language? = nil) throws {
        guard var meta = readMeta(dir) else { return }
        let files = transcript ? ["transcript.json", "transcript.md", "summary.json", "summary.md"] : ["summary.json", "summary.md"]
        for file in files { try? FileManager.default.removeItem(at: dir.appending(path: file)) }
        if transcript {
            meta.transcribeError = nil
            meta.speakersError = nil
        }
        meta.summaryError = nil
        if let locale { meta.locale = locale.rawValue }
        try writeMeta(meta, to: dir)
    }

    /// Delete: to Recently Deleted, no confirmation, because it can be undone (§5.2).
    static func moveToDeleted(_ dir: URL, base: URL, now: Date = .now) throws {
        if var meta = readMeta(dir) {
            meta.deletedAt = now
            try writeMeta(meta, to: dir)
        }
        try move(dir, to: deleted(in: base))
    }

    static func restore(_ dir: URL, base: URL) throws {
        if var meta = readMeta(dir) {
            meta.deletedAt = nil
            try writeMeta(meta, to: dir)
        }
        try move(dir, to: recordings(in: base))
    }

    /// Delete Now, and the 30-day purge: the one place a recording is removed for good.
    static func deleteNow(_ dir: URL) throws {
        try FileManager.default.removeItem(at: dir)
    }

    /// At launch: Recently Deleted keeps a recording for 30 days (§7).
    static func purgeDeleted(base: URL, now: Date = .now) {
        for recording in list(deleted(in: base)) {
            let since = recording.meta.deletedAt ?? recording.meta.started
            if now.timeIntervalSince(since) > keptDeleted {
                try? deleteNow(recording.dir)
                storeLog.info("purged \(recording.id, privacy: .public) from Recently Deleted")
            }
        }
    }

    // MARK: Recovery

    /// At launch (§7): a folder with audio and no `ended` is finished from the
    /// file and marked recovered; one whose meta.json is missing gets one, as
    /// Meetfacts' `recoverMeta` does. A folder with no audio at all is the
    /// shell of a start that never got a buffer and is removed. Only folders
    /// started before `launched`: anything later is this process's own take.
    static func recoverAll(in root: URL, before launched: Date) {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles])) ?? []
        for dir in dirs where dir.hasDirectoryPath {
            recover(dir, before: launched)
        }
    }

    static func recover(_ dir: URL, before launched: Date = .distantFuture) {
        let fm = FileManager.default
        let existing = readMeta(dir)
        let created = (try? fm.attributesOfItem(atPath: dir.path)[.creationDate] as? Date) ?? .now
        guard (existing?.started ?? created) < launched else { return }
        let audio = dir.appending(path: existing?.files["mic"] ?? "mic.caf")
        // A kill during compression leaves its temporary file and the LPCM: compress again.
        let temp = Transcode.temp(for: audio)
        if fm.fileExists(atPath: temp.path) {
            try? fm.removeItem(at: temp)
            if existing?.ended != nil { Transcode.toAAC(audio) }
        }
        guard existing?.ended == nil else { return }
        let size = (try? audio.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else {
            // Only HoldFn's own shell: meta.json and nothing else of value.
            if existing != nil, ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).allSatisfy({ ["meta.json", "mic.caf"].contains($0) }) {
                try? fm.removeItem(at: dir)
                storeLog.info("removed \(dir.lastPathComponent, privacy: .public): it never got audio")
            }
            return
        }
        var meta = existing ?? Meta(started: date(fromFolderName: dir.lastPathComponent) ?? created)
        let seconds = (try? AVAudioFile(forReading: audio)).map { Double($0.length) / $0.fileFormat.sampleRate }
            ?? (try? fm.attributesOfItem(atPath: audio.path)[.modificationDate] as? Date).map { $0.timeIntervalSince(meta.started) }
            ?? 0
        meta.durationSeconds = Int(max(0, seconds))
        meta.ended = meta.started.addingTimeInterval(max(0, seconds))
        meta.recovered = true
        do {
            try writeMeta(meta, to: dir)
            storeLog.info("recovered \(dir.lastPathComponent, privacy: .public): \(Int(seconds)) s of audio")
            // As after a clean stop (§7): AAC in place, once meta.json is on disk.
            if audio.pathExtension == "caf" { Transcode.toAAC(audio) }
        } catch {
            storeLog.error("could not recover \(dir.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Import (§6.5)

    /// Where an opened file waits until it is a recording: Application
    /// Support, so Files never shows it half imported.
    static var inbox: URL { .applicationSupportDirectory.appending(path: "Inbox", directoryHint: .isDirectory) }

    /// An opened file HoldFn couldn't take (§6.5): its name and why, so the
    /// alert and Settings › Last Shared File say it on the iPhone itself.
    /// A share that fails on a device is otherwise a line in the unified log,
    /// which wants a Mac to read (WEI-378).
    struct Rejected: Equatable, Sendable, CustomStringConvertible {
        var name: String
        var reason: String

        var description: String { "\(name) — \(reason)" }
    }

    /// Open in HoldFn (§6.5): copies each opened file into `inbox`, so its
    /// import survives a kill; then any copy the system left in
    /// `Documents/Inbox` without the open reaching HoldFn. The system's copies
    /// are HoldFn's to remove once copied; a file opened in place is the
    /// owner's and stays where it is. Returns the opened files it couldn't
    /// copy, each with why.
    @discardableResult
    static func receive(_ opened: [URL], base: URL, into inbox: URL = inbox) -> [Rejected] {
        let fm = FileManager.default
        let systemInbox = base.appending(path: "Inbox", directoryHint: .isDirectory)
        let failed = opened.compactMap { url in
            receive(url, systemInbox: systemInbox, into: inbox).map { Rejected(name: url.lastPathComponent, reason: $0) }
        }
        // Listed after the opened ones, which leave it as they are copied.
        let left = (try? fm.contentsOfDirectory(at: systemInbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        for url in left { _ = receive(url, systemInbox: systemInbox, into: inbox) }
        // Files shows Documents: no empty Inbox folder beside Recordings.
        if (try? fm.contentsOfDirectory(atPath: systemInbox.path))?.isEmpty == true { try? fm.removeItem(at: systemInbox) }
        return failed
    }

    /// Why the file couldn't be taken, or nil once it is in the inbox.
    private static func receive(_ url: URL, systemInbox: URL, into inbox: URL) -> String? {
        let fm = FileManager.default
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        // The directory, not the file, resolved: the file may be gone.
        let systemCopy = url.deletingLastPathComponent().resolvingSymlinksInPath().path == systemInbox.resolvingSymlinksInPath().path
        // A system copy the sweep already took (a cold launch's open arrives while it runs).
        if systemCopy, !fm.fileExists(atPath: url.path) { return nil }
        // Copied whole to the temporary folder, then moved in: the inbox never holds half a file.
        let staged = fm.temporaryDirectory.appending(path: "receive-\(UUID().uuidString)")
        var coordination: NSError?
        var failure: Error?
        // Coordinated, so a file in iCloud Drive is downloaded before it is read.
        NSFileCoordinator().coordinate(readingItemAt: url, error: &coordination) { readable in
            do { try fm.copyItem(at: readable, to: staged) } catch { failure = error }
        }
        // A coordinated read can fail on a URL in the sender's own container —
        // a share sheet's temporary export (WEI-378). The plain copy inside the
        // same scope is worth one try before the file is reported unopenable;
        // the first error is the one kept, being the more telling of the two.
        if let first = coordination ?? failure {
            try? fm.removeItem(at: staged)
            do {
                try fm.copyItem(at: url, to: staged)
                coordination = nil
                failure = nil
                storeLog.info("coordinated read failed, copied \(url.lastPathComponent, privacy: .public) directly")
            } catch {
                failure = first
            }
        }
        do {
            if let error = coordination ?? failure { throw error }
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
            try fm.moveItem(at: staged, to: unique(url.lastPathComponent, in: inbox))
            if systemCopy { try? fm.removeItem(at: url) }
            storeLog.info("received \(url.lastPathComponent, privacy: .public)")
            return nil
        } catch {
            try? fm.removeItem(at: staged)
            storeLog.error("could not receive \(url.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            // The scope is named when it was refused: a share sheet's in-place
            // grant is the one thing a Files open doesn't need, and the answer
            // this says out loud is the next step on WEI-378.
            return scoped ? error.localizedDescription : "\(error.localizedDescription) (no access to the file)"
        }
    }

    /// Moves each file in the inbox into a recording of its own: kind
    /// imported, Settings' language, audio as `mic.m4a` (AAC, any source
    /// AVFoundation can read). A file that can't be read is kept in its
    /// recording with the reason, never dropped.
    static func importInbox(from inbox: URL = inbox, into root: URL, language: Language) async {
        guard let files = try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil,
                                                                       options: [.skipsHiddenFiles]),
              !files.isEmpty
        else { return }
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            await importFile(file, into: root, language: language)
        }
    }

    /// The folder appears only once its audio is there, finished: a kill or
    /// a suspension mid-export leaves the Inbox file for the next open, and
    /// nothing for recovery. Only a file without an audio track is unreadable.
    static func importFile(_ file: URL, into root: URL, language: Language) async {
        let fm = FileManager.default
        let asset = AVURLAsset(url: file)
        let created = try? await asset.load(.creationDate)?.load(.dateValue)
        let modified = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        var meta = Meta(started: created ?? modified ?? .now, files: ["mic": "mic.m4a"], kind: .imported,
                        locale: language.rawValue, sourceName: file.lastPathComponent)
        let readable = (try? await asset.loadTracks(withMediaType: .audio))?.isEmpty == false
        let temp = fm.temporaryDirectory.appending(path: "import-\(UUID().uuidString).m4a")
        defer { try? fm.removeItem(at: temp) }
        do {
            if readable {
                try await Transcode.exportM4A(from: file, to: temp)
                let seconds = try await asset.load(.duration).seconds
                meta.durationSeconds = Int(seconds.isFinite ? seconds : 0)
            } else {
                // Kept beside the reason rather than lost.
                meta.files["mic"] = file.lastPathComponent
                meta.transcribeError = "HoldFn can't read this file."
                storeLog.error("import \(file.lastPathComponent, privacy: .public): no audio track")
            }
            meta.ended = meta.started.addingTimeInterval(TimeInterval(meta.durationSeconds ?? 0))
            let dir = try create(in: root, meta: meta)
            do {
                if readable {
                    try fm.moveItem(at: temp, to: dir.appending(path: "mic.m4a"))
                } else {
                    try fm.copyItem(at: file, to: dir.appending(path: file.lastPathComponent))
                }
            } catch {
                try? fm.removeItem(at: dir)
                throw error
            }
            try fm.removeItem(at: file)
            storeLog.info("imported \(file.lastPathComponent, privacy: .public) as \(dir.lastPathComponent, privacy: .public)")
        } catch {
            storeLog.error("import \(file.lastPathComponent, privacy: .public) waits for the next open: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: Space

    /// The sum of the folders, for Settings › Storage.
    static func size(of root: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true else { continue }
            total += Int64(values.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    /// Free space for this app's important writes (required reason E174.1 / 85F4.1).
    static func freeSpace() -> Int64? {
        try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
    }

    /// "Space for about N more minutes" when the space left before the stop
    /// is under an hour (§5.3); nil while there is more.
    static func minutesLeft(free: Int64) -> Int? {
        let left = free - stopBelow
        guard left < bytesPerHour else { return nil }
        return max(0, Int(60 * left / bytesPerHour))
    }

    // MARK: Helpers

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// Meetfacts' folder names: `2026.10.09-1420`.
    static let folderFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy.MM.dd-HHmm"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func date(fromFolderName name: String) -> Date? {
        folderFormat.date(from: name.split(separator: "-").prefix(2).joined(separator: "-"))
    }

    private static func uniqueFolder(in root: URL, named base: String) -> URL {
        var candidate = root.appending(path: base, directoryHint: .isDirectory)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = root.appending(path: "\(base)-\(n)", directoryHint: .isDirectory)
            n += 1
        }
        return candidate
    }

    /// "Memo.m4a", else "Memo 2.m4a", "Memo 3.m4a".
    private static func unique(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }

    private static func move(_ dir: URL, to parent: URL) throws {
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: dir, to: uniqueFolder(in: parent, named: dir.lastPathComponent))
    }
}
