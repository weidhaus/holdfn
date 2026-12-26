import AppKit
import CoreImage
import Darwin
import Foundation
import Observation
import SystemConfiguration

/// HoldFn's side of HoldFn Link (`MacLink.swift`): the iPhone page's switch,
/// the pairing it shows as a QR code, and the server while it is on.
///
/// Off until the owner turns it on (`iphone_server` in the settings file).
/// The pairing (its id and key) is kept in `iphone-link.json` beside the
/// settings file, readable by this user only, and made again by Reset
/// Pairing, which shuts out every phone paired before.
@MainActor @Observable
final class LinkHost {
    static let shared = LinkHost()

    private(set) var isOn = Config.bool(LinkHost.configKey) ?? false
    private(set) var pairing: MacLink.Pairing?
    /// The last phone, and what it last did.
    private(set) var seen: LinkServer.Seen?
    /// Why the server isn't listening, in a sentence.
    private(set) var problem: String?
    /// The addresses in the QR code now.
    private(set) var hosts: [String] = []
    /// Tailscale on this Mac: its tailnet name goes into the QR code too.
    private(set) var tailscale: Tailscale = .notInstalled
    /// Looking up the addresses and Tailscale, off the main thread.
    private(set) var starting = false
    /// The other app's server on this Mac, while on: the QR code pairs it too.
    private(set) var sibling: MacLink.Pairing?

    @ObservationIgnored private var server: LinkServer?
    @ObservationIgnored private var transcribers: TranscriberHolder?
    /// Bumped by every start and stop, so a lookup that ends late is dropped.
    @ObservationIgnored private var generation = 0

    static let configKey = "iphone_server"

    /// The daemon's transcriber, once it has one. Starts the server if it was on.
    func attach(_ transcribers: TranscriberHolder) {
        self.transcribers = transcribers
        if isOn { start() }
    }

    func set(on: Bool) {
        isOn = on
        try? Config.set(Self.configKey, to: on)
        if on { start() } else { stop() }
    }

    /// Again, after Tailscale was turned on or the network changed.
    func refresh() {
        if isOn { start() }
    }

    /// A new id and key: every phone paired before is shut out.
    func resetPairing() {
        stop()
        try? FileManager.default.removeItem(at: Self.file)
        pairing = nil
        seen = nil
        if isOn { start() }
    }

    /// Settings › iPhone as a screenshot shows it: on, with a made-up pairing,
    /// addresses and phone, never this Mac's. Nothing listens.
    func showPreview(tailscale: Tailscale = .connected(name: "studio.example.ts.net")) {
        isOn = true
        problem = nil
        pairing = MacLink.Pairing.make(app: .holdfn, name: "Studio", hosts: [], port: MacLink.App.holdfn.defaultPort)
        self.tailscale = tailscale
        hosts = ["192.168.1.20", "100.84.1.2", "studio.local"] + (tailscale.name.map { [$0] } ?? [])
        seen = LinkServer.Seen(device: "iPhone", at: Date().addingTimeInterval(-300), job: "Transcribed a recording")
    }

    /// The QR code: the pairing with the addresses this Mac has now.
    var qrURL: URL? {
        guard var pairing else { return nil }
        pairing.hosts = hosts
        pairing.port = server?.port ?? pairing.port
        var other = sibling
        other?.hosts = hosts
        return pairing.url(with: other)
    }

    private func start() {
        stop()
        guard let transcribers else {
            problem = "HoldFn is starting."
            return
        }
        // Asked each time the server starts (Tailscale can be turned on since),
        // off the main thread: the Tailscale command can take seconds.
        let started = generation
        starting = true
        problem = nil
        Task {
            let (tailscale, addresses, name, sibling) = await Task.detached {
                (Tailscale.current(), Self.addresses(), Self.computerName(), MacLink.sibling(of: .holdfn))
            }.value
            guard started == generation, isOn else { return }
            starting = false
            self.sibling = sibling
            listen(transcribers, tailscale: tailscale, addresses: addresses, name: name)
        }
    }

    private func listen(_ transcribers: TranscriberHolder, tailscale: Tailscale, addresses: [String], name: String) {
        self.tailscale = tailscale
        hosts = addresses + (tailscale.name.map { [$0] } ?? [])
        let pairing = Self.loadPairing() ?? Self.save(MacLink.Pairing.make(
            app: .holdfn, name: name, hosts: hosts, port: MacLink.App.holdfn.defaultPort))
        self.pairing = pairing
        var current = pairing
        current.hosts = hosts
        let server = LinkServer(pairing: current, work: HoldFnLinkWork(transcribers: transcribers),
                                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
        server.onChange = { [weak self, weak server] in
            MainActor.assumeIsolated { self?.seen = server?.seen }
        }
        do {
            try server.start()
            self.server = server
            problem = nil
        } catch {
            problem = "HoldFn couldn't listen for your iPhone: \(error.localizedDescription)"
        }
    }

    private func stop() {
        generation += 1
        starting = false
        server?.stop()
        server = nil
    }

    // MARK: The pairing file

    static var file: URL { Config.path.deletingLastPathComponent().appendingPathComponent("iphone-link.json") }

    private static func loadPairing() -> MacLink.Pairing? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(MacLink.Pairing.self, from: data)
    }

    private static func save(_ pairing: MacLink.Pairing) -> MacLink.Pairing {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(pairing)
            FileManager.default.createFile(atPath: file.path, contents: data, attributes: [.posixPermissions: 0o600])
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            logStamped("iPhone pairing not saved: \(error.localizedDescription)")
        }
        return pairing
    }

    // MARK: Addresses

    /// IPv4 addresses a phone could reach: the LAN's (en*, bridge*) and a
    /// VPN's such as Tailscale (utun*, 100.64.0.0/10), and the `.local` name.
    /// Never loopback or link-local.
    nonisolated static func addresses() -> [String] {
        var found: [String] = []
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return found }
        defer { freeifaddrs(list) }
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let name = String(cString: entry.ifa_name)
            guard ["en", "bridge", "utun"].contains(where: name.hasPrefix) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if ip.hasPrefix("169.254.") { continue }
            if name.hasPrefix("utun") && !isCGNAT(ip) { continue }
            if !found.contains(ip) { found.append(ip) }
        }
        // SystemConfiguration, not Host.current().names: that one resolves
        // every name over the network and can stall for many seconds.
        if let local = SCDynamicStoreCopyLocalHostName(nil) as String?, !local.isEmpty { found.append("\(local).local") }
        return Array(found.prefix(5))
    }

    /// "Constantin's Mac Studio", as Sharing in System Settings names it.
    nonisolated static func computerName() -> String {
        (SCDynamicStoreCopyComputerName(nil, nil) as String?).flatMap { $0.isEmpty ? nil : $0 } ?? "Mac"
    }

    /// Tailscale's range, 100.64.0.0/10.
    nonisolated static func isCGNAT(_ ip: String) -> Bool {
        let parts = ip.split(separator: ".").compactMap { Int($0) }
        return parts.count == 4 && parts[0] == 100 && (64...127).contains(parts[1])
    }

    // MARK: QR code

    /// Black on white, as scanners expect, scaled without smoothing.
    static func qrImage(_ url: URL, points: CGFloat) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scale = (points * 2) / output.extent.width
        let scaled = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: NSSize(width: points, height: points))
        image.addRepresentation(rep)
        return image
    }
}

/// What HoldFn does for a phone: transcription with the model chosen on the
/// Mac, the owner's Vocabulary applied. No speakers and no summaries: those
/// are Meetfacts'.
struct HoldFnLinkWork: LinkWork {
    let transcribers: TranscriberHolder

    func abilities() async -> ([MacLink.Ability], String) {
        ([.transcribe], Self.name(transcribers.modelID))
    }

    /// The chosen model; a stored `parakeet-tdt-0.6b-v3` (the folder's name) is
    /// the registry's `parakeet-tdt-0.6b`.
    static func model(_ id: String) -> TranscriptionModel? {
        ModelRegistry.find(id) ?? (id == "parakeet-tdt-0.6b-v3" ? ModelRegistry.find("parakeet-tdt-0.6b") : nil)
    }

    /// "Parakeet Multilingual", as the phone shows it, never the raw id.
    static func name(_ id: String) -> String {
        model(id)?.displayName ?? OMLX.name(in: id) ?? id
    }

    func transcribe(_ file: URL, speakers: Bool, language: String?,
                    progress: @escaping @Sendable (Double) -> Void) async throws -> MacLink.Transcript {
        let id = transcribers.modelID
        var name = Self.name(id)
        let vocabulary = VocabularyCorrector()
        var segments: [MacLink.Transcript.Segment]
        if let model = Self.model(id), model.engine == .parakeet {
            segments = try await Self.lines(file, by: ParakeetTranscriber(model: model), progress: progress)
        } else {
            let samples = try AudioFileLoader.load16kMono(path: file.path)
            progress(0.1)
            let transcriber = transcribers.current
            let fallback = transcriber is OMLXTranscriber ? OMLXFallback.model : nil
            let chosen: @Sendable () async throws -> [MacLink.Transcript.Segment] = {
                // With a fallback, only the request itself decides that oMLX failed.
                do { try await transcriber.warmUp() } catch where fallback != nil {}
                let text = try await transcriber.transcribe(samples).trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? [] : [.init(speaker: "", start_ms: 0, end_ms: samples.count / 16, text: text)]
            }
            if let model = fallback {
                // No status check: nobody waits at a cursor, so a busy oMLX gets its time.
                let heard = try await OMLXFallback.run(chosen, status: {}, backup: {
                    try await Self.lines(file, by: ParakeetTranscriber(model: model, mayDownload: false), progress: progress)
                })
                segments = heard.value
                if heard.usedParakeet { name = model.displayName }
            } else {
                segments = try await chosen()
            }
        }
        if let vocabulary {
            segments = segments.map { .init(speaker: $0.speaker, start_ms: $0.start_ms, end_ms: $0.end_ms, text: vocabulary.correct($0.text)) }
        }
        progress(1)
        return MacLink.Transcript(engine: "holdfn-mac", model: name, segments: segments)
    }

    /// In timed lines, by a copy of the model made for this job, so dictation
    /// on the Mac never waits behind a phone's hour-long recording.
    private static func lines(
        _ file: URL, by parakeet: ParakeetTranscriber, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> [MacLink.Transcript.Segment] {
        let segments = try await parakeet.transcribeFile(file, progress: progress)
        await parakeet.release()
        return segments
    }

    func summarise(_ transcript: Data, language: String?, stage: @escaping @Sendable (String) -> Void) async throws -> (Data, String) {
        throw MacLink.Failure("HoldFn on your Mac doesn't write summaries. Meetfacts does.")
    }
}

/// Meetfacts' `ParakeetEngine.segments`, as HoldFn for iPhone has it: a line
/// ends at a sentence end, before a silence over a second, or at 60 words.
enum LinkLines {
    struct Word: Sendable {
        let text: String
        let start: TimeInterval
        let end: TimeInterval
    }

    static func segments(from words: [Word]) -> [MacLink.Transcript.Segment] {
        var out: [MacLink.Transcript.Segment] = []
        var current: [Word] = []
        func flush() {
            guard let first = current.first, let last = current.last else { return }
            out.append(.init(speaker: "", start_ms: Int((first.start * 1000).rounded()), end_ms: Int((last.end * 1000).rounded()),
                             text: current.map(\.text).joined(separator: " ")))
            current = []
        }
        for word in words {
            if let last = current.last, word.start - last.end > 1 { flush() }
            current.append(word)
            let ordinal = word.text.count > 1 && word.text.hasSuffix(".") && word.text.dropLast().allSatisfy(\.isNumber)
            if !ordinal && [".", "?", "!"].contains(where: { word.text.hasSuffix($0) }) || current.count >= 60 { flush() }
        }
        flush()
        return out
    }
}
