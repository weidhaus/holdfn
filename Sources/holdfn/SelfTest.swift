import AppKit
import ArgumentParser
import CoreGraphics
import CoreAudio
import AVFoundation
import FluidAudio
import Foundation

/// Tiny assertion accumulator: prints one line per check and remembers how
/// many failed, so `run()` can set the exit code.
final class Checks {
    private(set) var failures = 0

    func expect<T: Equatable>(_ actual: T, _ expected: T, _ label: String) {
        let ok = actual == expected
        if !ok { failures += 1 }
        print("\(ok ? "✓" : "✗") \(label)")
        if !ok { print("    expected: \(expected)\n    actual:   \(actual)") }
    }
}

/// Hidden self-check for the pure text path between the model and the cursor:
/// stop-phrase matching, filler removal, and Whisper's non-speech token
/// stripping. No microphone, model, or accessibility permission needed — these
/// are the parts that can silently corrupt the text holdfn types for you.
///
/// A SwiftPM test target would be the usual home for this, but XCTest and
/// swift-testing ship with Xcode, not the Command Line Tools, so a subcommand
/// is what actually runs everywhere the binary does.
struct SelfTest: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "selftest",
        abstract: "Check the text pipeline against known cases (debug).",
        shouldDisplay: false
    )

    /// oMLX model ids and server addresses. Both are resolved before
    /// anything is known to be reachable — at startup, from the config file —
    /// so getting either wrong stops holdfn with "unknown model" or points
    /// dictation at nowhere.
    private func omlxIdentifiers(_ c: Checks) {
        print("\nOMLX.address")
        func text(_ typed: String) -> String { OMLX.address(typed)?.absoluteString ?? "nil" }
        // The supplied scheme is https off this machine. This request body is
        // the recording, so the address somebody types without thinking must
        // not be the cleartext one. Loopback stays http because oMLX serves
        // plain HTTP there and the bytes never reach a wire.
        c.expect(text("192.168.1.5:8000"), "https://192.168.1.5:8000", "a bare host off this Mac gains https")
        c.expect(text("mac-studio.local:8000"), "https://mac-studio.local:8000", "bonjour name, same")
        c.expect(text("https://box.example:443"), "https://box.example:443", "an explicit scheme is kept")
        c.expect(text("http://box.example:8000"), "http://box.example:8000", "including an explicit http")
        c.expect(text("  127.0.0.1:8000  "), "http://127.0.0.1:8000", "loopback keeps http, space is trimmed")
        c.expect(text("localhost:8000"), "http://localhost:8000", "and so does localhost by name")
        c.expect(text(""), "nil", "empty is not an address")
        c.expect(text(":8000"), "nil", "a port with no host is not an address")

        // Refused outright. Every one of these is something Foundation will
        // accept and then use to send the recording somewhere other than
        // where the typed text reads.
        c.expect(text("ftp://box.example:8000"), "nil", "a scheme holdfn does not speak is not an address")
        c.expect(text("file:///etc/hosts"), "nil", "and neither is a local file")
        c.expect(
            text("https://box.example@elsewhere.test:8000"), "nil",
            "userinfo puts the real host after the @, so it is refused")
        c.expect(text("https://user:pw@box.example:8000"), "nil", "a password in the address, same")
        c.expect(text("https://box.example:8000?model=x"), "nil", "a query never reaches the request")
        c.expect(text("https://box.example:8000#frag"), "nil", "nor does a fragment")
        c.expect(text("https://box.example:0"), "nil", "port 0 is not a server")
        c.expect(text("https://box.example:99999"), "nil", "nor is a port past 65535")

        // Accepted, in one spelling.
        c.expect(
            text("HTTPS://box.example:8000"), "https://box.example:8000",
            "an upper-case scheme is the same scheme")
        c.expect(
            text("http://box.example:8000/"), "http://box.example:8000",
            "a trailing slash is trimmed, because appending(path:) would double it")
        c.expect(
            text("http://127.0.0.1:8000/v1/"), "http://127.0.0.1:8000",
            "so is /v1, which other apps want and every request here adds itself")
        c.expect(text("https://box.example/omlx"), "https://box.example/omlx", "any other path is kept")
        c.expect(OMLX.address("[::1]:8000")?.scheme, "http", "a bracketed IPv6 loopback keeps http")
        c.expect(OMLX.isLoopback("::1"), true, "and ::1 is loopback with brackets or without")

        // Typing http:// anyway is allowed — the user is the controller for
        // this transfer — but the settings pane has to say what it costs.
        print("\nOMLX.insecureWarning")
        func warned(_ typed: String) -> Bool {
            OMLX.address(typed).flatMap(OMLX.insecureWarning(for:)) != nil
        }
        c.expect(warned("http://box.example:8000"), true, "explicit http off this Mac is warned about")
        c.expect(warned("http://127.0.0.1:8000"), false, "loopback is not, because nothing leaves the Mac")
        c.expect(warned("http://localhost:8000"), false, "nor localhost by name")
        c.expect(warned("https://box.example"), false, "nor an https server")
        c.expect(warned("box.example:8000"), false, "and a bare host resolved to https needs no warning")

        // A TLS failure is a server that is there. Saying "nothing is
        // listening" sends somebody after the wrong fault.
        c.expect(
            OMLX.Trouble.untrusted.localizedDescription.contains("certificate"), true,
            "an unverifiable certificate is reported as one")
        c.expect(
            OMLX.Trouble.untrusted.localizedDescription
                == OMLX.Trouble.unreachable.localizedDescription,
            false, "and not as the unreachable case, whose remedy is different")
        // The commonest way to meet this case is a LAN server that only
        // speaks cleartext, so the message must cover that and name the
        // remedy for it rather than only blaming a certificate.
        c.expect(
            OMLX.Trouble.untrusted.localizedDescription.contains("does not speak HTTPS"),
            true, "a server with no TLS at all is covered by the same message")
        c.expect(
            OMLX.Trouble.untrusted.localizedDescription.contains("http://"), true,
            "and the explicit-cleartext remedy is named, since https is now the default")

        print("\nOMLX model ids")
        c.expect(OMLX.id(for: "whisper-large-v3"), "omlx:whisper-large-v3", "a served name gains the prefix")
        c.expect(OMLX.name(in: "omlx:whisper-large-v3"), "whisper-large-v3", "and comes back out of it")
        c.expect(OMLX.name(in: "parakeet-tdt-0.6b"), nil, "one of holdfn's own is not oMLX's")
        c.expect(OMLX.name(in: "omlx:"), nil, "a prefix with no name is not a model")
        c.expect(
            ModelRegistry.find("omlx:whisper-large-v3")?.engine, .omlx,
            "the registry resolves an oMLX id without asking the server")
        c.expect(
            ModelRegistry.find("parakeet-tdt-0.6b")?.engine, .parakeet,
            "and still resolves holdfn's own")
        c.expect(ModelRegistry.find("nonsense")?.id, nil, "an unknown id is still unknown")
    }

    /// Where the settings window looks to say whether a model is already
    /// here. Both paths belong to the libraries that do the downloading, so a
    /// wrong one reports every model as missing and offers a download that
    /// finishes instantly.
    private func modelWeights(_ c: Checks) {
        print("\nTranscriptionModel.weightsURL")
        func tail(_ id: String) -> String {
            guard let url = ModelRegistry.find(id)?.weightsURL else { return "nil" }
            return url.pathComponents.suffix(3).joined(separator: "/")
        }
        c.expect(tail("parakeet-tdt-0.6b"), "FluidAudio/Models/parakeet-tdt-0.6b-v3", "parakeet v3")
        c.expect(tail("parakeet-tdt-0.6b-v2"), "FluidAudio/Models/parakeet-tdt-0.6b-v2", "parakeet v2")
        c.expect(
            tail("whisper-base.en"), "argmaxinc/whisperkit-coreml/openai_whisper-base.en",
            "whisper by its WhisperKit id")
        c.expect(tail("omlx:whatever"), "nil", "a served model has no weights on this Mac")

        print("\nTranscriptionModel.clearCandidates")
        let parakeet = TranscriptionModel(
            id: "parakeet-tdt-0.6b", displayName: "Parakeet Multilingual", engine: .parakeet,
            whisperKitID: nil, sizeMB: 483, languages: ["multi"], recommended: true)
        let whisper = TranscriptionModel(
            id: "whisper-base.en", displayName: "Whisper Base (English)", engine: .whisperKit,
            whisperKitID: "openai_whisper-base.en", sizeMB: 145, languages: ["en"], recommended: false)
        let served = TranscriptionModel(
            id: "omlx:parakeet", displayName: "parakeet", engine: .omlx,
            whisperKitID: nil, sizeMB: 0, languages: ["multi"], recommended: false)
        let all = [parakeet, whisper, served]
        let onDisk = Set(["parakeet-tdt-0.6b", "whisper-base.en"])
        c.expect(
            TranscriptionModel.clearCandidates(all, active: nil) { onDisk.contains($0.id) }.map(\.id),
            ["parakeet-tdt-0.6b", "whisper-base.en"],
            "every download is a candidate, and a served model never is — its disk is not HoldFn's")
        c.expect(
            TranscriptionModel.clearCandidates(all, active: "parakeet-tdt-0.6b") { onDisk.contains($0.id) }.map(\.id),
            ["whisper-base.en"],
            "the model dictation runs on keeps its weights")
        c.expect(
            TranscriptionModel.clearCandidates(all, active: "omlx:parakeet") { onDisk.contains($0.id) }.map(\.id),
            ["parakeet-tdt-0.6b", "whisper-base.en"],
            "oMLX transcribing makes every download clearable — the case the bulk Clear exists for")
        c.expect(
            TranscriptionModel.clearCandidates(all, active: nil) { _ in false }.map(\.id),
            [], "nothing downloaded, nothing to clear")
        c.expect(
            TranscriptionModel.clearCandidates(all, active: "parakeet-tdt-0.6b", keeping: ["whisper-base.en"]) {
                onDisk.contains($0.id)
            }.map(\.id),
            [], "the model downloading or loading now is kept too — its folder exists from the first byte")
        c.expect(
            TranscriptionModel.clearCandidates(all, active: nil, keeping: [nil, "parakeet-tdt-0.6b"]) {
                onDisk.contains($0.id)
            }.map(\.id),
            ["whisper-base.en"], "with nothing loaded, the model the settings name is kept")
        c.expect(ModelStatus.sizeLabel(483), "483 MB", "megabytes")
        c.expect(ModelStatus.sizeLabel(1620), "1.6 GB", "gigabytes, one decimal")
        c.expect(ModelStatus.sizeLabel(1000), "1.0 GB", "and the boundary between them")

        print("\nParakeetTranscriber.copyFromMeetfacts")
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("holdfn-share-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let theirs = tmp.appendingPathComponent("Meetfacts/Models")
        let copy = theirs.appendingPathComponent("parakeet-tdt-0.6b-v3")
        let ours = tmp.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3")
        for bundle in ["Preprocessor", "Encoder", "Decoder", "JointDecisionv3"] {
            try? fm.createDirectory(at: copy.appendingPathComponent("\(bundle).mlmodelc"), withIntermediateDirectories: true)
        }
        fm.createFile(atPath: copy.appendingPathComponent("meetfacts-import.json").path, contents: meetfactsReceipt())
        func take() -> Bool { ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs) }
        c.expect(take(), false, "a Meetfacts copy without the vocabulary is not taken")
        fm.createFile(atPath: copy.appendingPathComponent("parakeet_vocab.json").path, contents: Data("{}".utf8))
        try? fm.removeItem(at: copy.appendingPathComponent("meetfacts-import.json"))
        c.expect(take(), false, "nor one Meetfacts never imported")
        fm.createFile(atPath: copy.appendingPathComponent("meetfacts-import.json").path, contents: meetfactsReceipt())
        c.expect(take(), true, "Meetfacts' imported copy is taken instead of a download")
        c.expect(fm.fileExists(atPath: ours.appendingPathComponent("parakeet_vocab.json").path), true, "with its files")
        c.expect(fm.fileExists(atPath: ours.appendingPathComponent("meetfacts-import.json").path), false,
                 "but not Meetfacts' receipt")
        c.expect((try? fm.contentsOfDirectory(atPath: ours.deletingLastPathComponent().path)) ?? [],
                 ["parakeet-tdt-0.6b-v3"], "and no half copy is left beside it")
        c.expect(fm.fileExists(atPath: copy.appendingPathComponent("meetfacts-import.json").path), true,
                 "Meetfacts' own copy stays as it was")
    }

    /// Run only the sections whose name contains this.
    ///
    /// Several sections below ask CoreAudio about real hardware, which hangs
    /// on a machine that has none — a headless CI runner, a sandboxed shell.
    /// Without a way to pick, the pure checks after them cannot be run at all
    /// in those places.
    @Option(name: .long, help: "Run only sections whose name contains this (debug).")
    var only: String?

    /// Also run the checks that read and write this Mac's real keychain.
    ///
    /// Off by default, and `--only` does not imply it. Where there is no login
    /// keychain — a headless runner, a non-GUI shell, an unsigned `.build`
    /// binary — `SecItemAdd` does not fail, it blocks forever behind a
    /// "Keychain Not Found" modal offering to reset the keychain to defaults.
    /// A plain `selftest` must never be able to put that on somebody's screen,
    /// so the keychain is opt-in and skipped out loud otherwise.
    @Flag(name: .long, help: "Also run the checks that touch the real keychain (debug).")
    var keychain = false

    /// Also call Apple's on-device model, for real, to time Rephrase and see
    /// what it writes. Off by default: it is slow, needs Apple Intelligence,
    /// and is a measurement rather than a check.
    @Flag(name: .long, help: "Also run Rephrase through Apple's on-device model (debug).")
    var model = false

    /// Announce a skipped keychain block, or say it may run.
    private func keychainOptIn(_ what: String) -> Bool {
        if keychain { return true }
        print("\(what) — skipped: needs --keychain, because SecItemAdd blocks forever")
        print("  where there is no login keychain and puts a modal on the screen.")
        return false
    }

    private var sections: [(String, (Checks) throws -> Void)] {
        [
            ("stopPhrase", stopPhrase),
            ("hotkeys", hotkeys),
            ("audioDevices", audioDevices),
            ("transcriptRecall", transcriptRecall),
            ("config", config),
            ("hotkeyStateMachine", hotkeyStateMachine),
            ("takeGeneration", takeGeneration),
            ("textCleaner", textCleaner),
            ("textInjector", textInjector),
            ("whisperSanitize", whisperSanitize),
            ("audioFormat", audioFormat),
            ("captureLogic", captureLogic),
            ("health", health),
            ("uxShell", uxShell),
            ("uxTake", uxTake),
            ("vocabulary", vocabulary),
            ("snippets", snippets),
            ("britishSpelling", britishSpelling),
            ("keyCombos", keyCombos),
            ("link", link),
            ("linkPreviews", linkPreviews),
            ("feedback", feedback),
            ("feedbackPreviews", feedbackPreviews),
            ("parakeetInput", parakeetInput),
            ("installerOutput", installerOutput),
            ("signing", signing),
            ("releaseGate", releaseGate),
            ("appleSiliconOnly", appleSiliconOnly),
            ("loginItemPlist", loginItemPlist),
            ("brand", brand),
            ("updaterRelaunchOwnership", updaterRelaunchOwnership),
            ("licence", licenceGate),
            ("keychainVault", keychainVault),
            ("trial", trial),
            ("omlxIdentifiers", omlxIdentifiers),
            ("omlxKey", omlxKey),
            ("siblingHost", siblingHost),
            ("modelWeights", modelWeights),
            ("hotkeyRecording", hotkeyRecording),
            ("r7Text", r7Text),
            ("r7Storage", r7Storage),
            ("rephrase", rephrase),
            ("commandMode", commandMode),
            ("r8Take", r8Take),
            ("r8Shell", r8Shell),
            ("r9Daemon", r9Daemon),
            ("r9Shell", r9Shell),
            ("r10", r10),
            ("settings", settings),
            ("translate", translate),
        ]
    }

    func run() throws {
        let c = Checks()
        var ran = 0
        // No section may touch the person's own last transcript: the recall
        // checks and any take that types save to a scratch copy instead.
        let recall = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdfn-selftest-recall-\(UUID().uuidString)")
        setenv("HOLDFN_LAST_TRANSCRIPT", recall.appendingPathComponent("last-transcript.txt").path, 1)
        defer {
            unsetenv("HOLDFN_LAST_TRANSCRIPT")
            try? FileManager.default.removeItem(at: recall)
        }
        for (name, body) in sections {
            if let only, !name.localizedCaseInsensitiveContains(only) { continue }
            try body(c)
            ran += 1
        }

        print()
        if ran == 0 {
            print("✗ no section matched \(only ?? "")")
            throw ExitCode(1)
        }
        if c.failures > 0 {
            print("✗ \(c.failures) check(s) failed")
            throw ExitCode(1)
        }
        print("✓ all checks passed")
    }

    // MARK: - The release gate

    /// The two refusals `bundle` makes in a Release build.
    ///
    /// These run in every configuration, even though the gate in
    /// `BundleCommand.run()` is behind `#if !DEBUG` — which is the whole
    /// reason `releaseBlocker` is a plain static instead of inline code. WEI-88
    /// closed as done with the gate written and nothing calling it, and the bug
    /// in its title (`bundle --identity -` exiting 0) stayed live on the
    /// integration branch for weeks. Every check below fails loudly if one of
    /// the refusals stops refusing.
    ///
    /// What this cannot prove: that `run()` still consults the predicate in a
    /// Release build. Nothing inside `#if !DEBUG` is reachable from here. That
    /// one needs `swift build -c release` and
    /// `holdfn bundle --identity - ; echo $?` on a Mac — see docs/development.md,
    /// "Shipping a release".
    private func releaseGate(_ c: Checks) {
        let real = "Developer ID Application: Someone (5SB3S8ESR3)"

        /// The first stderr line, or "allowed" when the build may ship.
        func refusal(_ identity: String, unset: [String] = []) -> String {
            guard
                let blocker = BundleCommand.releaseBlocker(
                    identity: identity, polarIdentifiersUnset: unset)
            else { return "allowed" }
            return String(blocker.split(separator: "\n")[0])
        }

        /// The second stderr line — the one that has to name the problem.
        func detail(_ identity: String, unset: [String] = []) -> String {
            let lines =
                BundleCommand.releaseBlocker(identity: identity, polarIdentifiersUnset: unset)?
                .split(separator: "\n") ?? []
            return lines.count > 1 ? String(lines[1]) : "no second line"
        }

        print("\nBundleCommand.releaseBlocker — the signing identity")
        c.expect(
            refusal("-"), "✗ refusing to bundle a release build: - cannot be notarized",
            "ad-hoc signing is refused, not warned about — the WEI-88 bug itself")
        c.expect(
            refusal("holdfn-dev"),
            "✗ refusing to bundle a release build: holdfn-dev cannot be notarized",
            "and so is the self-signed development certificate")
        c.expect(refusal(real), "allowed", "a real Developer ID is what the gate is holding out for")
        c.expect(
            detail("-"), "  need a Developer ID Application identity — pass --identity",
            "and the refusal says what to do about it")

        print("\nBundleCommand.releaseBlocker — placeholder Polar ids")
        c.expect(
            refusal(real, unset: ["organizationID"]),
            "✗ refusing to bundle a release build: PolarConfig.isConfigured is false",
            "a perfect certificate does not excuse an unfilled product id")
        c.expect(
            detail(real, unset: ["bundleBenefitID", "organizationID"]),
            "  still a placeholder: bundleBenefitID, organizationID",
            "and the refusal names every id, so nobody has to go and diff PolarConfig")
        c.expect(
            refusal("-", unset: ["organizationID"]),
            "✗ refusing to bundle a release build: PolarConfig.isConfigured is false",
            "both wrong at once reports the id first — the one a retry cannot fix")

        print("\nBundleCommand.releaseBlocker — against this build's own config")
        // Deliberately phrased as an equivalence, not "today it refuses":
        // this check has to keep passing on the day the real Polar ids land.
        c.expect(
            BundleCommand.releaseBlocker(
                identity: real, polarIdentifiersUnset: PolarConfig.unconfiguredIdentifierNames)
                == nil,
            PolarConfig.isConfigured,
            "the shipped config decides, and decides the same way isConfigured does")
        c.expect(
            PolarConfig.unconfiguredIdentifierNames.isEmpty, PolarConfig.isConfigured,
            "which holds only because the name list is empty exactly when configured")

        // Everything above only asks whether an id is *still a placeholder*,
        // so it passes on any four distinct uuids. That is not a hypothetical
        // gap: a direct commit to main (holdfn ec7d6b1, meetfacts f054670)
        // filled these constants with Polar's three *product* ids, the gate
        // said configured, and HoldFn 1.2.1 shipped and was published with
        // them. A licence key's `benefit_id` is never a product id, so every
        // activation and every revalidation would have failed shut.
        //
        // Shape checks cannot separate the two — product ids are also
        // distinct, lowercase, canonical uuids. Only the values themselves
        // can, so the values are pinned here. They are read live from Polar
        // and recorded on WEI-330's `polar-ids` document, and the bundle id
        // is independently corroborated: the owner's real licence key
        // (WEI-50) carries exactly this `benefit_id`.
        //
        // These are account facts, not configuration. If Polar ever remints a
        // benefit, this check is the thing that must be updated deliberately —
        // which is the point. Changing an id should cost a conversation.
        print("\nPolarConfig — the ids are the benefit ids, not the product ids")
        c.expect(
            PolarConfig.organizationID, "68af9b98-96d5-4910-b446-5ee0973559ac",
            "the Weidhaus Polar organisation")
        c.expect(
            PolarConfig.holdfnBenefitID, "72c5ab63-cf67-4e45-985e-f8d8c43f5c2d",
            "HoldFn's licence-key benefit, Polar key prefix HOLDFN")
        c.expect(
            PolarConfig.meetfactsBenefitID, "0c024f3a-c6ea-4e1d-a028-7a7c7b049591",
            "Meetfacts' licence-key benefit, prefix MEETFACTS — not HoldFn's, "
                + "which is the swap the API's reverse ordering invites")
        c.expect(
            PolarConfig.bundleBenefitID, "cb807c53-3b2d-445d-a5ca-7dd6ecf8dc7b",
            "the two-app bundle benefit, prefix AVIARY — the id on the owner's own key")

        // The bundle must unlock this app too. This is the one line of the
        // four-id edit that is per-app rather than shared, so it is the one a
        // copy-paste between the two repos silently gets wrong.
        c.expect(
            PolarConfig.acceptedBenefitIDs,
            [PolarConfig.holdfnBenefitID, PolarConfig.bundleBenefitID],
            "HoldFn accepts its own benefit and the bundle, and nothing else")
    }

    // MARK: - The licence gate

    /// A transport that answers from a script and remembers what it was
    /// asked, so every branch of the gate is reachable with no network, no
    /// Polar account and no real key. Keyed by the endpoint's last path
    /// component — "activate" or "validate".
    private struct Stub: PolarTransport {
        var answers: [String: PolarResponse]
        var recorder: Recorder? = nil

        func post(_ url: URL, body: Data) async -> PolarResponse {
            let name = url.lastPathComponent
            recorder?.store(name, body)
            return answers[name] ?? .unreachable("no stub for \(name)")
        }
    }

    /// A stub that lets something else happen mid-request, which is the only
    /// way to reach the window `refreshIfDue` spends on the network.
    private struct RacingStub: PolarTransport {
        var answers: [String: PolarResponse]
        let duringCall: @Sendable () -> Void

        func post(_ url: URL, body: Data) async -> PolarResponse {
            duringCall()
            return answers[url.lastPathComponent] ?? .unreachable("no stub")
        }
    }

    /// What actually went on the wire. The point of this is requirement 9:
    /// the key, the organisation, the activation, the app and a device label,
    /// and demonstrably nothing else.
    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var bodies: [String: Data] = [:]

        func store(_ name: String, _ data: Data) {
            lock.lock()
            defer { lock.unlock() }
            bodies[name] = data
        }

        var endpoints: [String] {
            lock.lock()
            defer { lock.unlock() }
            return bodies.keys.sorted()
        }

        func fields(_ name: String) -> [String] {
            lock.lock()
            defer { lock.unlock() }
            guard let data = bodies[name],
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { return [] }
            return object.keys.sorted()
        }

        func meta(_ name: String) -> [String] {
            lock.lock()
            defer { lock.unlock() }
            guard let data = bodies[name],
                let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                let meta = object["meta"] as? [String: Any]
            else { return [] }
            return meta.keys.sorted()
        }
    }

    /// The vault, without the keychain.
    ///
    /// `SecItemAdd` blocks forever wherever there is no login keychain — a
    /// CI runner, a sandboxed shell, an unsigned `.build/debug` invocation —
    /// so the gate is checked against this, and the keychain round trip is
    /// checked once, separately, where it can be skipped.
    private final class MemoryVault: LicenceVault, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: Data?

        func read() -> LicenceRecord? {
            lock.lock()
            defer { lock.unlock() }
            return stored.flatMap(LicenceEnvelope.open)
        }

        @discardableResult
        func write(_ record: LicenceRecord) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            stored = LicenceEnvelope.seal(record)
            return stored != nil
        }

        func clear() {
            lock.lock()
            defer { lock.unlock() }
            stored = nil
        }
    }

    private static let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private static let aDay: TimeInterval = 86_400
    private static let testKey = "TEST-KEY-0001-0001"

    private static func stamp(_ date: Date) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func activatedBody(_ id: String = "ACT-0001") -> PolarResponse {
        let object: [String: Any] = [
            "id": id, "license_key_id": "LK-1", "label": "Test Mac",
            "created_at": stamp(t0), "meta": ["app": "holdfn", "version": "0.0.0"],
        ]
        return .json(200, json(object))
    }

    private static func grantedBody(
        benefit: String = PolarConfig.holdfnBenefitID,
        created: Date = t0,
        expires: Date? = nil,
        lastValidatedAt: Date? = nil
    ) -> PolarResponse {
        var object: [String: Any] = [
            "status": "granted",
            "benefit_id": benefit,
            "created_at": stamp(created),
            "customer": ["name": "Test Buyer", "email": "test@example.com"],
        ]
        if let expires { object["expires_at"] = stamp(expires) }
        if let lastValidatedAt { object["last_validated_at"] = stamp(lastValidatedAt) }
        return .json(200, json(object))
    }

    /// A refusal shaped the way Polar actually shapes one: JSON, with an error
    /// object in it. Anything that does not look like this is a middlebox.
    private static func refusalBody(_ status: Int) -> PolarResponse {
        .json(status, json(["error": "ResourceNotFound", "detail": "License key not found."]))
    }

    /// A vault that will not keep anything, and remembers what was already in it.
    ///
    /// `SecItemAdd` fails for reasons that have nothing to do with the licence —
    /// a locked keychain, a declined prompt — and every one of them used to be
    /// reported to the user as a successful activation.
    private final class FailingVault: LicenceVault, @unchecked Sendable {
        private let lock = NSLock()
        private var stored: LicenceRecord?

        init(holding record: LicenceRecord? = nil) { stored = record }

        func read() -> LicenceRecord? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }

        @discardableResult
        func write(_ record: LicenceRecord) -> Bool { false }

        func clear() {
            lock.lock()
            defer { lock.unlock() }
            stored = nil
        }
    }

    private static func json(_ object: [String: Any]) -> Data {
        (try? JSONSerialization.data(withJSONObject: object)) ?? Data()
    }

    private func activateWithStub(
        _ answers: [String: PolarResponse], into vault: LicenceVault,
        recorder: Recorder? = nil, now: Date = SelfTest.t0
    ) -> Result<LicenceRecord, LicenceStore.ActivationFailure> {
        let stub = Stub(answers: answers, recorder: recorder)
        let key = SelfTest.testKey
        let outcome = try? runBlocking {
            await LicenceStore.activate(
                key: key, label: "Test Mac", version: "0.0.0",
                transport: stub, vault: vault, configured: true, now: now)
        }
        return outcome ?? .failure(.unreachable("the activation never returned"))
    }

    private func validateWithStub(_ response: PolarResponse, recorder: Recorder? = nil)
        -> PolarValidateResult
    {
        let stub = Stub(answers: ["validate": response], recorder: recorder)
        let key = SelfTest.testKey
        let outcome = try? runBlocking {
            await PolarClient(transport: stub).validate(key: key, activationID: "ACT-0001")
        }
        return outcome ?? .unreachable("the validation never returned")
    }

    /// A record in the state a working, freshly activated licence leaves.
    private func grantedRecord(
        benefit: String = PolarConfig.holdfnBenefitID, created: Date = SelfTest.t0,
        expires: Date? = nil, now: Date = SelfTest.t0
    ) -> LicenceRecord {
        let validation = PolarClient.validation(
            from: {
                guard case .http(_, _, let body) = SelfTest.grantedBody(
                    benefit: benefit, created: created, expires: expires)
                else { return Data() }
                return body
            }())!
        return LicenceRecord.make(
            key: SelfTest.testKey, activationID: "ACT-0001", validation: validation,
            label: "Test Mac", now: now)
    }

    /// Activation, validation and everything either of them can answer.
    ///
    /// The whole gate is exercised against a stubbed transport, because the
    /// cases that matter — a revocation, an activation limit, Polar being
    /// down, a body that will not parse, a clock somebody wound back — are
    /// exactly the ones nobody can produce on demand against the real API.
    private func licenceGate(_ c: Checks) {
        let t0 = SelfTest.t0
        let day = SelfTest.aDay
        let vault = MemoryVault()

        print("\nPolar activation")
        let recorder = Recorder()
        switch activateWithStub(
            ["activate": SelfTest.activatedBody(), "validate": SelfTest.grantedBody()],
            into: vault, recorder: recorder)
        {
        case .success(let record):
            c.expect(record.activationID, "ACT-0001", "the activation id Polar returned is stored")
            c.expect(record.customerEmail, "test@example.com", "the customer comes from validate")
            c.expect(record.customerName, "Test Buyer", "name and email are what the app shows")
            c.expect(record.lastOutcome, .granted, "and the licence is granted")
            c.expect(
                record.label, "Test Mac",
                "the label this Mac sent is stored, so the pane can show what Polar was told")
            c.expect(
                Entitlement.resolve(record: record, trialStarted: nil, now: t0), .pro,
                "a granted key is Pro")
        case .failure(let problem):
            c.expect(problem.message, "a granted licence", "a granted key activates")
        }

        // Requirement 9, checked rather than asserted in a comment.
        c.expect(recorder.endpoints, ["activate", "validate"], "two calls, and only two")
        c.expect(
            recorder.fields("activate"), ["key", "label", "meta", "organization_id"],
            "activate sends the key, a device label, the organisation and meta — nothing else")
        c.expect(
            recorder.meta("activate"), ["app", "version"],
            "and meta is the app name and version, nothing else")
        c.expect(
            recorder.fields("validate"), ["activation_id", "key", "organization_id"],
            "validate sends the key, the organisation and the activation — nothing else")
        c.expect(
            recorder.fields("validate").contains("increment_usage"), false,
            "and never a usage increment")

        print("\nPolar refusals")
        switch activateWithStub(["activate": SelfTest.refusalBody(403)], into: vault) {
        case .success: c.expect("activated", "refused", "a 403 on activate is refused")
        case .failure(let problem):
            c.expect(
                problem, .refused(LicenceMessage.activationRefused),
                "a 403 on activate is a refusal, not an outage")
            c.expect(
                problem.message.contains("ten Macs, which is the limit"), true,
                "and the message names the ten-Mac limit, which is the likely case")
            c.expect(
                problem.message.contains("Polar does not say which"), true,
                "without asserting a cause a 403 cannot tell us")
        }

        switch activateWithStub(["activate": SelfTest.refusalBody(404)], into: vault) {
        case .success: c.expect("activated", "refused", "a 404 on activate is refused")
        case .failure(let problem):
            c.expect(
                problem.message.contains("does not recognise that key"), true,
                "a 404 on activate says the key is not known, not that it is used up")
        }

        print("\nA refusal has to be Polar's")
        // api.polar.sh is behind Cloudflare, which answers 403 with an HTML
        // block page for WAF rules, rate limiting and IP reputation — and a
        // TLS-inspecting corporate proxy answers 403 or 404 for "not on the
        // allowlist". A status code is not authenticated, so none of those is
        // Polar saying anything about a licence.
        for status in [403, 404] {
            switch activateWithStub(["activate": .html(status)], into: vault) {
            case .success:
                c.expect("activated", "an outage", "an HTML \(status) is not an activation")
            case .failure(let problem):
                c.expect(
                    problem, .unreachable(
                        LicenceStore.couldNotReach(PolarClient.notFromPolar(status))),
                    "an HTML \(status) on activate is an outage, not a refusal")
            }
        }
        c.expect(
            PolarClient.isPolarRefusal(
                contentType: "application/json",
                body: Data(#"{"error":"NotPermitted"}"#.utf8)), true,
            "a JSON body with an error object is Polar refusing")
        c.expect(
            PolarClient.isPolarRefusal(
                contentType: "text/html", body: Data("<html>error 1020</html>".utf8)), false,
            "a Cloudflare block page is not")
        c.expect(
            PolarClient.isPolarRefusal(contentType: "application/json", body: Data()), false,
            "and neither is a JSON content type with nothing in it")

        switch activateWithStub(
            ["activate": .unreachable("nodename nor servname provided")], into: vault)
        {
        case .success: c.expect("activated", "refused", "an unreachable Polar does not activate")
        case .failure(let problem):
            c.expect(
                problem, .unreachable(
                    LicenceStore.couldNotReach("nodename nor servname provided")),
                "a DNS failure on activate is an outage, not a bad key")
            c.expect(
                problem.message.contains("Nothing has changed"), true,
                "and says so")
        }

        let unconfigured = try? runBlocking {
            await LicenceStore.activate(
                key: SelfTest.testKey, transport: Stub(answers: [:]), vault: vault,
                configured: false)
        }
        c.expect(
            unconfigured == .failure(.refused(LicenceMessage.notConfigured)), true,
            "a build with placeholder Polar ids refuses locally instead of blaming the key")

        print("\nRevocation")
        let confirmed = t0 + 3 * day  // past PolarConfig.refusalConfirmationHours
        var revoked = grantedRecord()
        revoked.apply(validateWithStub(SelfTest.refusalBody(404)), now: t0)
        c.expect(revoked.lastOutcome, .revoked, "a 404 on validate is a revocation")
        c.expect(
            Entitlement.resolve(record: revoked, trialStarted: nil, now: confirmed), .free,
            "and Pro is removed once it has been seen for longer than an hour of bad networking")
        c.expect(
            LicenceStore.diagnostics(for: revoked, now: confirmed).first?.contains("revoked")
                ?? false, true,
            "the message names revocation")
        c.expect(
            LicenceStore.diagnostics(for: revoked, now: confirmed).first?
                .contains("activation was removed") ?? false, true,
            "and the other thing a 404 means, since one code covers both")

        // The other half of the same fix. One bad answer must not be enough,
        // because the answer may not have come from Polar at all.
        c.expect(
            Entitlement.resolve(record: revoked, trialStarted: nil, now: t0 + 3_600), .pro,
            "an hour after a single refusal Pro is still on, pending confirmation")
        c.expect(
            LicenceStore.diagnostics(for: revoked, now: t0 + 3_600).first?
                .contains("keeps working while") ?? false, true,
            "and the message says that rather than announcing a revocation it cannot be sure of")
        c.expect(
            revoked.isDueForCheck(now: t0 + 3_600), true,
            "an outstanding refusal is re-checked at the next launch, not next week")
        var recovered = revoked
        recovered.apply(validateWithStub(SelfTest.grantedBody()), now: t0 + 3_600)
        c.expect(recovered.refusedSince, nil, "a good answer clears the refusal outright")
        c.expect(
            Entitlement.resolve(record: recovered, trialStarted: nil, now: t0 + 3_600), .pro,
            "so a false refusal costs nothing at all")

        var afterOutage = revoked
        afterOutage.apply(validateWithStub(.unreachable("offline")), now: t0 + 2 * day)
        c.expect(
            afterOutage.lastOutcome, .revoked,
            "an outage after a revocation does not hand Pro back")
        c.expect(
            Entitlement.resolve(record: afterOutage, trialStarted: nil, now: confirmed), .free,
            "and cannot stretch the confirmation window either")

        var forbidden = grantedRecord()
        forbidden.apply(validateWithStub(SelfTest.refusalBody(403)), now: t0)
        c.expect(forbidden.lastOutcome, .notActivated, "a 403 on validate is a lost activation")
        c.expect(
            Entitlement.resolve(record: forbidden, trialStarted: nil, now: confirmed), .free,
            "and Pro is removed")

        print("\nFail soft")
        // Requirement 3. Only an explicit 404 or 403 revokes Pro: an outage
        // at Polar must never take Pro away from somebody who paid.
        let outages: [(String, PolarResponse)] = [
            ("a 500", .json(500, Data("upstream boom".utf8))),
            ("a 502", .json(502, Data())),
            ("a timeout", .unreachable("The request timed out.")),
            ("a DNS failure", .unreachable("A server with the specified hostname could not be found.")),
            ("a malformed body", .json(200, Data("{not json".utf8))),
            ("an empty body", .json(200, Data())),
            ("a 400 we should never see", .json(400, Data())),
            // The ones that used to revoke Pro on a single response.
            ("a Cloudflare 403 block page", .html(403, Data("error 1020".utf8))),
            ("a proxy's HTML 404", .html(404)),
            ("a 403 with no content type at all", .http(status: 403, contentType: nil, body: Data())),
            ("a 403 carrying JSON that is not an error", .json(403, Data(#"{"ok":true}"#.utf8))),
        ]
        let good = grantedRecord()
        for (label, response) in outages {
            var record = good
            record.apply(validateWithStub(response), now: t0 + day)
            c.expect(
                Entitlement.resolve(record: record, trialStarted: nil, now: t0 + day), .pro,
                "\(label) leaves the entitlement alone")
            c.expect(
                record.lastValidated, good.lastValidated,
                "\(label) does not move the last-good date")
            // Asserted separately from the entitlement, because the refusal
            // confirmation window would otherwise hide a wrong answer here: a
            // response recorded as a refusal still grants Pro for 48 hours, so
            // checking only the entitlement cannot tell "treated as an outage"
            // apart from "treated as a refusal we have not acted on yet".
            c.expect(
                record.refusedSince, nil,
                "\(label) is not recorded as a refusal at all")
        }
        c.expect(
            validateWithStub(.json(400, Data())),
            .bug("Polar rejected the request body (400). We send no usage increment."),
            "a 400 is reported as our bug, because we never send increment_usage")

        print("\nOffline grace")
        var offline = good
        offline.apply(validateWithStub(.unreachable("offline")), now: t0 + day)
        c.expect(
            Entitlement.resolve(record: offline, trialStarted: nil, now: t0 + 7 * day), .pro,
            "no network and a valid cached licence is still Pro")
        c.expect(
            Entitlement.resolve(record: offline, trialStarted: nil, now: t0 + 29 * day), .pro,
            "29 days after the last successful check, still Pro")
        c.expect(
            Entitlement.resolve(record: offline, trialStarted: nil, now: t0 + 31 * day), .free,
            "31 days after it, not")
        c.expect(
            LicenceStore.diagnostics(for: offline, now: t0 + 31 * day).first?
                .contains(LicenceMessage.day(offline.lastValidated)) ?? false, true,
            "and the message names the date of the last successful check, rather than going quiet")
        c.expect(
            LicenceStore.diagnostics(for: offline, now: t0 + 20 * day).first?
                .contains("another 10 days") ?? false, true,
            "inside the window it says how much is left")

        print("\nThe cliff is visible before it arrives")
        // The pane says how many days are left to anybody who opens it. This is
        // for the menu bar, which is where somebody with no reason to open the
        // pane will see it.
        c.expect(
            LicenceStore.offlineWarning(for: offline, now: t0 + 22 * day), nil,
            "eight days out, the menu bar says nothing")
        c.expect(
            LicenceStore.offlineWarning(for: offline, now: t0 + 24 * day)?
                .contains("another 6 days") ?? false, true,
            "six days out, it says how long is left")
        c.expect(
            LicenceStore.offlineWarning(for: offline, now: t0 + 31 * day), nil,
            "and past the cliff there is nothing to warn about — Pro is already off")
        c.expect(
            LicenceStore.offlineWarning(for: good, now: t0), nil,
            "a licence checked today is not a warning")

        print("\nDegrading loudly")
        // Pro must not switch off in silence — but the re-check is not where
        // that is said. Pro is decided per run, so it goes off at the next
        // launch, and that launch says so once (`ProEnded`, checked in
        // uxTake). Said here as well, it was "Pro is off" over a run that
        // still had it, and then again.
        let cliff = MemoryVault()
        var nearlyOut = good
        nearlyOut.apply(validateWithStub(.unreachable("offline")), now: t0 + 29 * day)
        cliff.write(nearlyOut)
        let fellOut = try? runBlocking {
            await LicenceStore.refreshIfDue(
                transport: Stub(answers: ["validate": .unreachable("still offline")]),
                vault: cliff, now: t0 + 31 * day, trialStarted: nil)
        }
        c.expect(fellOut, .free, "falling out of grace does take Pro off")

        print("\nClock handling")
        var wound = offline
        wound.observe(t0 + 31 * day)
        c.expect(wound.offlineDays(now: t0 - 60 * day), 31, "the anchor remembers the furthest point reached")
        c.expect(
            Entitlement.resolve(record: wound, trialStarted: nil, now: t0 - 60 * day), .free,
            "winding the clock back 60 days does not extend the grace window")
        var early = offline
        early.observe(t0 + 10 * day)
        c.expect(
            Entitlement.resolve(record: early, trialStarted: nil, now: t0 - 60 * day), .pro,
            "and a Mac inside the window keeps Pro whatever its clock says")
        c.expect(
            Elapsed.days(from: t0, to: t0 + 30 * day), 30,
            "days are counted in real time, so a span across a DST change is not a day out")
        // The check above is a real-time span, so it reads 30 whatever the
        // timezone is — it cannot actually fail if `Elapsed.days` regressed to
        // counting day boundaries. This pair can. Berlin's clocks go back on
        // 2025-10-26, so 29 x 24h from a 14:00 local start lands at 13:00
        // local: 28 whole calendar days plus 23 hours. Counting boundaries
        // therefore reports "2 days left" where the truth is 1, which is the
        // number the licence pane was showing (WEI-46).
        //
        // The zone is pinned rather than inherited so this fails on a build
        // machine in any timezone on any date, and it lives here rather than in
        // the trial section because that one returns early in a release build
        // and without a login keychain — where `make test` runs, it would never
        // have executed. Nothing here touches storage, so it always runs.
        // Meetfacts asserts the same pair; the two must not drift apart again.
        // Scoped in a `do` so the `defer` restores the zone here rather than at
        // the end of this function, which would leave every later check in it
        // running in Berlin.
        do {
            let zone = NSTimeZone.default
            NSTimeZone.default = TimeZone(identifier: "Europe/Berlin") ?? zone
            defer { NSTimeZone.default = zone }
            // 2025-10-25T12:00:00Z, the day before Berlin's clocks go back.
            let acrossDST = Date(timeIntervalSince1970: 1_761_393_600)
            let readAt = acrossDST.addingTimeInterval(29 * 86_400)
            c.expect(
                Trial.daysLeft(from: acrossDST, now: readAt), 1,
                "a trial spanning a DST change still counts real days")
            c.expect(
                Entitlement.resolve(record: nil, trialStarted: acrossDST, now: readAt),
                .trial(daysLeft: 1), "and the entitlement agrees, not just the counter")
        }

        // The forward direction, which is the one that used to be unrepairable:
        // the anchor only ever moved up, so a dead RTC battery or a restored VM
        // snapshot left the gap between the anchor and the last validation stuck
        // at the size of the jump, and no number of successful validations
        // brought Pro back.
        let threeYears = 1_095 * day
        var jumped = good
        jumped.observe(t0 + threeYears)
        c.expect(
            jumped.grantsPro(now: t0 + threeYears), false,
            "a clock three years ahead does end the grace window")
        jumped.apply(validateWithStub(SelfTest.grantedBody()), now: t0 + 10 * day)
        c.expect(
            jumped.clockAnchor, jumped.lastValidated,
            "but one successful validation resets the anchor rather than nudging it")
        c.expect(
            jumped.grantsPro(now: t0 + 10 * day), true,
            "so the licence comes back, which is what this file has always claimed")
        c.expect(
            Entitlement.resolve(record: jumped, trialStarted: nil, now: t0 + 10 * day), .pro,
            "and Pro with it")

        // And the mirror image: Polar's own `last_validated_at` is not read,
        // because it is unauthenticated and the grace window is a deadline. One
        // response dated far in the future used to pin the window open forever,
        // offline, surviving revocation.
        var forged = grantedRecord()
        forged.apply(
            validateWithStub(SelfTest.grantedBody(lastValidatedAt: t0 + 36_500 * day)),
            now: t0)
        c.expect(
            forged.lastValidated, t0,
            "a last_validated_at a hundred years out does not become the last-good date")
        c.expect(
            forged.grantsPro(now: t0 + 31 * day), false,
            "so the grace window still ends on schedule")
        c.expect(
            Entitlement.resolve(record: forged, trialStarted: nil, now: t0 + 3_650 * day), .free,
            "and ten years offline is not Pro, however the response was dated")

        print("\nWhich benefits count")
        c.expect(
            Entitlement.resolve(record: grantedRecord(benefit: PolarConfig.bundleBenefitID),
                trialStarted: nil, now: t0), .pro,
            "the bundle benefit is Pro in this app too")
        c.expect(
            Entitlement.resolve(record: grantedRecord(benefit: "some-other-products-benefit"),
                trialStarted: nil, now: t0), .free,
            "a benefit this build does not accept is not Pro")
        c.expect(
            PolarConfig.acceptedBenefitIDs.contains(PolarConfig.meetfactsBenefitID), false,
            "and the other app's own benefit is not accepted here")
        c.expect(
            LicenceStore.product, "holdfn",
            "this build asks about itself, not about the other app")

        print("\nPolar's expires_at")
        // Never used as the licence end. The terms say "yours to keep", so a
        // date here is a misconfigured product on our side.
        let dated = grantedRecord(expires: t0 + 200 * day)
        c.expect(dated.expiresAt != nil, true, "it is read")
        c.expect(
            Entitlement.resolve(record: dated, trialStarted: nil, now: t0 + 10 * day), .pro,
            "and changes nothing about the entitlement")
        c.expect(
            LicenceStore.diagnostics(for: dated, now: t0 + 10 * day)
                .contains { $0.contains("expiry") }, true,
            "but it is surfaced as a diagnostic, because it is our mistake to fix")

        print("\nThe local cache")
        let box = MemoryVault()
        c.expect(LicenceStore.record(in: box) == nil, true, "nothing stored is no licence")
        LicenceStore.save(good, in: box)
        c.expect(
            LicenceStore.record(in: box)?.activationID, good.activationID,
            "a stored record comes back out")
        LicenceStore.remove(in: box)
        c.expect(LicenceStore.record(in: box) == nil, true, "and removing it takes it away")

        if let sealed = LicenceEnvelope.seal(good),
            let text = String(data: sealed, encoding: .utf8)
        {
            c.expect(LicenceEnvelope.open(Data(text.utf8))?.key, good.key, "a sealed record opens")
            let edited = text.replacingOccurrences(
                of: good.benefitID, with: PolarConfig.bundleBenefitID)
            c.expect(
                LicenceEnvelope.open(Data(edited.utf8)) == nil, true,
                "and one edited by hand fails its checksum and is ignored — tamper-evident, "
                    + "which is all a file on somebody's own Mac can ever be")
        } else {
            c.expect("no bytes", "sealed bytes", "a record can be sealed")
        }

        print("\nA record written by an older build")
        // The check that would have caught WEI-90. The seal used to be verified
        // by re-encoding the decoded record, so it was a seal over the model as
        // *this* build encodes it — and removing a field (`lastError`, in
        // WEI-77) broke every record that had it set. That is the ordinary
        // offline case: Pro off, pane says not activated, and re-activating
        // spends another activation against the key's limit.
        // The envelope's own encoder settings, so the body below is shaped the
        // way a real stored record is.
        let asStored = JSONEncoder()
        asStored.outputFormatting = [.sortedKeys]
        asStored.dateEncodingStrategy = .secondsSince1970
        if let body = try? asStored.encode(good),
            var legacy = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
        {
            legacy["lastError"] = "The Internet connection appears to be offline."
            if let bytes = try? JSONSerialization.data(
                withJSONObject: legacy, options: [.sortedKeys]),
                let envelope = LicenceEnvelope.seal(body: bytes)
            {
                c.expect(
                    LicenceEnvelope.open(envelope)?.activationID, good.activationID,
                    "a record carrying a field this build no longer knows about still opens, "
                        + "because the seal is over the bytes that were stored and not over "
                        + "what this build would re-encode")
                // Still tamper-evident with the unknown key present: the point
                // of sealing the stored bytes is forwards compatibility, not a
                // hole a hand edit can walk through.
                if let text = String(data: envelope, encoding: .utf8) {
                    let picked = text.replacingOccurrences(
                        of: good.benefitID, with: PolarConfig.bundleBenefitID)
                    c.expect(
                        LicenceEnvelope.open(Data(picked.utf8)) == nil, true,
                        "and editing that one by hand still fails the checksum")
                }
            } else {
                c.expect("no bytes", "sealed bytes", "a legacy body can be sealed")
            }

            // The direction sealing the stored bytes does *not* fix, pinned so
            // it is visible rather than a surprise. The checksum survives any
            // field change; the decode still throws `.keyNotFound` for a key
            // this build requires, and `open` swallows that into nil — the same
            // customer outcome as a broken seal. This is why every new field on
            // `LicenceRecord` has to be Optional.
            if var missing = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                missing.removeValue(forKey: "lastOutcome")
                if let bytes = try? JSONSerialization.data(
                    withJSONObject: missing, options: [.sortedKeys]),
                    let envelope = LicenceEnvelope.seal(body: bytes)
                {
                    c.expect(
                        LicenceEnvelope.open(envelope) == nil, true,
                        "but one missing a field this build requires still reads as absent — "
                            + "the seal holds and the decode does not, so every new field is "
                            + "Optional or carries a default")
                }
            }

            // `seal(body:)` is the arbitrary-bytes door, and what it stores is
            // the string, not the bytes. `String(data:encoding:.utf8)` strips a
            // leading BOM on Darwin, so sealing these anyway would MAC bytes
            // nobody stored: writes clean, opens nil, Pro off, another
            // activation spent. Refused instead.
            c.expect(
                LicenceEnvelope.seal(body: Data([0xEF, 0xBB, 0xBF]) + body) == nil, true,
                "and bytes that do not survive the round trip through a string are refused "
                    + "rather than sealed into an envelope that can never be opened")
        } else {
            c.expect("no body", "an encoded record", "a record can be encoded for the probe")
        }

        print("\nA licence that cannot be stored")
        // Activation used to report success on a write that failed, so the pane
        // said "activated", nothing was stored, and the activation had already
        // been spent against the key's limit at Polar.
        switch activateWithStub(
            ["activate": SelfTest.activatedBody(), "validate": SelfTest.grantedBody()],
            into: FailingVault())
        {
        case .success:
            c.expect("activated", "a failure", "a licence that cannot be saved is not activated")
        case .failure(let problem):
            c.expect(
                problem, .refused(LicenceMessage.couldNotSave),
                "a keychain write that fails is reported, not swallowed")
            c.expect(
                problem.message.contains("already used one of the key's activations"), true,
                "and says the attempt was spent, so retrying is an informed choice")
        }
        let holding = FailingVault(holding: good)
        _ = activateWithStub(
            ["activate": SelfTest.activatedBody("ACT-0002"),
             "validate": SelfTest.grantedBody()],
            into: holding)
        c.expect(
            holding.read()?.activationID, good.activationID,
            "and a failed write leaves the licence that was already there alone")

        print("\nTwo writers")
        // refreshInBackground spends up to ten seconds on the network, then
        // writes what it read at the start. A key activated in that window used
        // to be overwritten by the record that was current before it existed —
        // including a revoked one, straight over a licence just put right.
        let raced = MemoryVault()
        raced.write(revoked)
        let fresh: LicenceRecord = {
            var record = grantedRecord()
            record.activationID = "ACT-0002"
            return record
        }()
        // The activation lands while the refresh is on the network — which is
        // exactly where the ten-second window is.
        let racing = RacingStub(answers: ["validate": SelfTest.refusalBody(404)]) {
            raced.write(fresh)
        }
        // A day on, so the refresh really does have something to write back —
        // at t0 nothing about the old record moves, and "only write when changed"
        // would mask the race rather than the guard fixing it.
        let after = try? runBlocking {
            await LicenceStore.refreshIfDue(transport: racing, vault: raced, now: t0 + day, trialStarted: nil)
        }
        c.expect(
            raced.read()?.activationID, "ACT-0002",
            "a refresh that started before an activation does not write over it")
        c.expect(after, .pro, "and reports the licence that is actually stored")

        print("\nNo licence, no calls")
        let quiet = Recorder()
        _ = try? runBlocking {
            await LicenceStore.refreshIfDue(
                transport: Stub(answers: [:], recorder: quiet), vault: MemoryVault(), now: t0,
                trialStarted: nil)
        }
        c.expect(
            quiet.endpoints, [],
            "with nothing activated, nothing is sent to Polar at all")

        print("\nWhen to re-check")
        c.expect(good.isDueForCheck(now: t0 + 6 * day), false, "a working licence is left alone")
        c.expect(good.isDueForCheck(now: t0 + 7 * day), true, "and asked about once a week")
        c.expect(
            offline.isDueForCheck(now: t0 + 31 * day), true,
            "a licence that has fallen out of grace is asked at the next opportunity, "
                + "so reconnecting fixes it")

        print("\nEntitlement without a licence")
        // Requirement 6: the trial is untouched by any of this, and works
        // with no network and no key. The trial's own storage is checked in
        // the `trial` section; this is the decision it feeds.
        let started = t0
        c.expect(
            Entitlement.resolve(record: nil, trialStarted: started, now: started + day),
            .trial(daysLeft: 29), "a fresh install with no key and no network is on the trial")
        c.expect(
            Entitlement.resolve(record: nil, trialStarted: started, now: started + 40 * day),
            .free, "and after it, the free tier — not a lockout")
        c.expect(
            Entitlement.resolve(record: nil, trialStarted: nil, now: started), .free,
            "and a Mac with no trial and no licence is simply free")

        print("\nProFeature")
        c.expect(
            ProFeature.allCases.allSatisfy { !$0.label.isEmpty && !$0.blurb.isEmpty }, true,
            "every Pro feature can say what it is, since the licence pane lists them")
    }

    /// Whether this session has a login keychain a write could land in.
    ///
    /// Asked through `/usr/bin/security` rather than through the Security
    /// framework because every framework call that would answer it is either
    /// deprecated (`SecKeychainCopyDefault`) or the very thing that hangs
    /// (`SecItemAdd`). The CLI returns in milliseconds with a non-zero status
    /// where there is no default keychain, which is exactly the question.
    private static func hasLoginKeychain() -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        task.arguments = ["default-keychain"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return false }
        task.waitUntilExit()
        return task.terminationStatus == 0
    }

    /// The keychain half of the vault, on its own.
    ///
    /// Its own section because `SecItemAdd` blocks forever where there is no
    /// login keychain, and a hang in the middle of the suite takes every
    /// later check with it. Run it with
    /// `selftest --keychain --only keychainVault` on a Mac with a real login
    /// keychain — `--only` alone still skips it, since naming a section is not
    /// a statement about the machine it is running on.
    private func keychainVault(_ c: Checks) {
        // Two separate gates, and both are needed. The flag stops a plain
        // `selftest` reaching SecItemAdd at all; the keychain check stops an
        // opted-in run failing four times on a session that has no login
        // keychain to write to.
        guard keychainOptIn("\nKeychainVault") else { return }
        guard SelfTest.hasLoginKeychain() else {
            // Skipped rather than failed. A session with no login keychain
            // cannot write one either — so these four checks used to report
            // four failures on every headless `make test`, and a suite that is
            // always red is a suite people stop reading.
            print("\nKeychainVault — skipped: needs a login keychain, and this session has none.")
            print("  Run it on a Mac with one: holdfn selftest --keychain --only keychainVault")
            return
        }
        print("\nKeychainVault")
        let vault = KeychainVault(service: "com.holdfn.HoldFn.selftest.licence")
        vault.clear()
        defer { vault.clear() }

        let record = grantedRecord()
        c.expect(vault.read() == nil, true, "nothing stored is no licence")
        c.expect(vault.write(record), true, "a record is written")
        c.expect(vault.read()?.activationID, record.activationID, "and comes back out")

        // The update-in-place branch. `write` used to delete and then add, which
        // meant a failed add left nothing behind at all; the happy path looks
        // identical either way, so this only proves the replacement works — the
        // data-loss path needs an injected keychain error and is covered
        // structurally instead, by never deleting before the replacement lands.
        var second = record
        second.activationID = "ACT-0002"
        c.expect(vault.write(second), true, "an existing record is replaced")
        c.expect(vault.read()?.activationID, "ACT-0002", "with the new one")

        vault.clear()
        c.expect(vault.read() == nil, true, "and removing it takes it away")
    }

    /// The trial clock.
    ///
    /// Writes a real file and a real keychain item, so both are pointed at
    /// disposable ones. Clobbering the live trial would silently hand this
    /// Mac another thirty days, or take them away.
    private func trial(_ c: Checks) throws {
        #if DEBUG
            try trialOnDisposableStorage(c)
        #else
            // The storage overrides this section relies on are DEBUG-only now,
            // so in a release build it would write to this Mac's real trial —
            // silently handing it another thirty days, or taking them away.
            print("\nTrial — skipped: needs a debug build, because the storage overrides it")
            print("  points at disposable files are compiled out of release builds.")
        #endif
    }

    private func trialOnDisposableStorage(_ c: Checks) throws {
        // The same probe `keychainVault` uses, and for the same reason: the
        // trial clock writes a keychain item too, so `SecItemAdd` raises the
        // login-auth UI and blocks forever where there is no GUI to answer it.
        // Guarded on the probe rather than on the build configuration, because
        // the question is "can this session write a keychain item without a
        // prompt", not "is this a release build" — `make test` runs release and
        // so never saw this, but `swift build && swift run holdfn selftest`,
        // which is what a person types, wedged here indefinitely.
        guard SelfTest.hasLoginKeychain() else {
            print("\nTrial — skipped: needs a login keychain, and this session has none.")
            print("  Run it on a Mac with one: holdfn selftest --only trial")
            return
        }
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("holdfn-trial-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        print("\nTrial")
        setenv("HOLDFN_TRIAL", dir.appendingPathComponent("trial").path, 1)
        setenv("HOLDFN_TRIAL_SERVICE", "com.holdfn.HoldFn.selftest", 1)
        defer {
            if keychain { Trial.erase() }
            unsetenv("HOLDFN_TRIAL")
            unsetenv("HOLDFN_TRIAL_SERVICE")
        }
        // Every one of these goes through the keychain: `Trial` writes the start
        // date to a keychain item as well as a file, which is the point of it.
        if keychainOptIn("Trial storage") {
            Trial.erase()
            c.expect(Trial.started(), nil, "a Mac that has never run holdfn has no trial")
            let begun = Trial.startIfNeeded()
            c.expect(
                Trial.startIfNeeded(now: begun.addingTimeInterval(86_400)), begun,
                "opening it again does not restart the clock")
        }
        // The arithmetic needs no storage at all, so it runs either way, from a
        // fixed start rather than whatever `startIfNeeded` just wrote.
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        c.expect(
            Trial.daysLeft(from: start, now: start.addingTimeInterval(86_400)), 29,
            "a day in, twenty-nine left")
    }

    private func updaterRelaunchOwnership(_ c: Checks) {
        print("\nUpdater.shouldHandOff")
        // Sparkle 2 cancels the whole installation when this delegate method
        // returns false, so "Install and Relaunch" did nothing while launchd ran
        // the app. Sparkle relaunches; the relaunched copy hands over instead.
        c.expect(
            Updater.instancesRespond(to: NSSelectorFromString("updaterShouldRelaunchApplication:")), false,
            "Updater never implements updaterShouldRelaunchApplication")
        // Sparkle quits the app with a quit Apple event, which AppKit refuses
        // while a sheet is up; updaterWillRelaunchApplication takes them down.
        c.expect(
            Updater.instancesRespond(to: NSSelectorFromString("updaterWillRelaunchApplication:")), true,
            "Updater ends open sheets before Sparkle quits the app")

        // Whether a copy hands over to launchd decides who supervises it after
        // an update. Getting it wrong is silent: two copies, or none.
        let exe = "/Applications/holdfn.app/Contents/MacOS/holdfn"
        let running = """
            gui/501/com.holdfn.HoldFn = {
            \tactive count = 1
            \tpath = /Users/x/Library/LaunchAgents/com.holdfn.HoldFn.plist
            \tstate = running
            \tprogram = \(exe)
            \tpid = 4242
            \tpid-local endpoints = {
            \t\t"com.apple.tsm.portname" = {
            \t\t\tstate = active
            \t\t}
            \t}
            }
            """
        let stopped = running.replacingOccurrences(of: "\tpid = 4242\n", with: "")
            .replacingOccurrences(of: "state = running", with: "state = not running")
        c.expect(Updater.value(of: "program", in: running), exe, "reads the agent's program")
        c.expect(Updater.value(of: "pid", in: running), "4242", "and its pid, not pid-local endpoints")
        c.expect(Updater.shouldHandOff(agent: running, pid: 4242, executable: exe), false,
                 "launchd's own copy stays")
        c.expect(Updater.shouldHandOff(agent: stopped, pid: 99, executable: exe), true,
                 "agent loaded but not running — Sparkle's relaunch or a Finder open hands over")
        c.expect(Updater.shouldHandOff(agent: stopped, pid: 99, executable: "/x/.build/release/holdfn"), false,
                 "a build from a checkout keeps running")
        c.expect(Updater.shouldHandOff(agent: nil, pid: 99, executable: exe), false,
                 "no agent loaded — a drag install keeps running")
        c.expect(Updater.shouldHandOff(agent: stopped, pid: 99, executable: nil), false,
                 "no executable path")
    }

    /// The menu-bar glyph and the icon keys the bundle's Info.plist gets.
    /// No actool: the binary path given is outside any checkout.
    private func brand(_ c: Checks) throws {
        print("\nBrandMark.glyphImage")
        let states = BrandMark.State.allCases
        let images = states.map(BrandMark.glyphImage)
        c.expect(images.filter { $0.isTemplate && $0.size.height == 18 }.count, states.count,
                 "every state is an 18 pt template image")
        c.expect(Set(images.compactMap(\.accessibilityDescription)).count, states.count,
                 "and each says its own state to VoiceOver")
        c.expect(Set(images.map(\.size.width)), [BrandMark.widestGlyph],
                 "every state as wide as the widest, so the mark never moves (its badge: SelfTest+UXShell)")
        // Branding/brand.md: inside the 18 pt box, and nothing within 2 pt under
        // the upper line (its lower edge is at 13 pt in every state) in the caret's column.
        let box = CGRect(x: 0.5, y: 0.5, width: 17, height: 17)
        let zone = CGPath(rect: CGRect(x: 10, y: 11.01, width: 5, height: 1.98), transform: nil)
        for scale: CGFloat in [1, 2] {
            let glyphs = states.map { ($0.name, BrandMark.glyph($0, scale: scale)) }
            c.expect(glyphs.filter { !box.contains($0.1.boundingBoxOfPath) }.map(\.0), [],
                     "@\(Int(scale))x every glyph stays in its 18 pt box")
            c.expect(glyphs.filter { $0.1.intersects(zone) }.map(\.0), [],
                     "@\(Int(scale))x the caret stays 2 pt under the upper line")
        }

        print("\nAppIcon.add")
        let fm = FileManager.default
        let resources = fm.temporaryDirectory.appendingPathComponent("holdfn-icon-selftest", isDirectory: true)
        try? fm.removeItem(at: resources)
        try fm.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: resources) }
        var info: [String: Any] = ["LSMinimumSystemVersion": "26.0"]
        AppIcon.add(to: &info, resources: resources, binary: "/Applications/holdfn.app/Contents/MacOS/holdfn")
        c.expect(info["CFBundleIconFile"] as? String, "holdfn.icns", "the Info.plist names the icon drawn from BrandMark")
        c.expect(fm.fileExists(atPath: resources.appendingPathComponent("holdfn.icns").path), true, "and it is there")
        c.expect(info["CFBundleIconName"] as? String, nil, "a copy outside a checkout never runs actool")
        var installed: [String: Any] = ["LSMinimumSystemVersion": "26.0", "CFBundleIconName": "HoldFn", "NSAccentColorName": "AccentColor"]
        AppIcon.add(to: &installed, resources: resources, binary: resources.path + "/HoldFn.app/Contents/MacOS/holdfn")
        c.expect([installed["CFBundleIconName"] == nil, installed["NSAccentColorName"] == nil], [true, true],
                 "bundled from an installed copy, its Assets.car keys are not carried over to a bundle without one")
        let checkout = resources.appendingPathComponent("checkout", isDirectory: true)
        try fm.createDirectory(at: checkout.appendingPathComponent("Branding/HoldFn.icon"), withIntermediateDirectories: true)
        c.expect(
            AppIcon.layeredSource(binary: checkout.path + "/.build/arm64-apple-macosx/release/holdfn")?.lastPathComponent,
            "HoldFn.icon", "a build in a checkout finds Branding/HoldFn.icon")
    }

    private func loginItemPlist(_ c: Checks) {
        print("\nLoginItem.plist")
        // Pure: builds the dictionary, touches no disk. The menu-bar toggle and
        // `install --launch-at-login` both go through this, so a drift here
        // would silently give the two paths different agents.
        let exe = "/Applications/holdfn.app/Contents/MacOS/holdfn"
        let plist = LoginItem.plist(executable: exe, outLog: "/tmp/o", errLog: "/tmp/e")
        c.expect(plist["Label"] as? String, LoginItem.label, "label")
        c.expect(plist["ProgramArguments"] as? [String], [exe, "run", "--skip-doctor"],
                 "daemon skips the doctor gate")
        c.expect(plist["RunAtLoad"] as? Bool, true, "runs at load")
        c.expect((plist["KeepAlive"] as? [String: Any])?["SuccessfulExit"] as? Bool, false,
                 "restarts on a crash, not on a clean exit")
    }

    private func installerOutput(_ c: Checks) {
        print("\nInstall.run")
        let installer = Install()
        for stream in ["stdout", "stderr"] {
            let redirect = stream == "stderr" ? " >&2" : ""
            // The watchdog makes a full-pipe deadlock fail instead of hanging CI.
            let script = """
                (sleep 3; kill -TERM $$ 2>/dev/null) &
                watchdog=$!
                i=0
                while [ "$i" -lt 8192 ]; do
                    printf 'installer-output-buffer-test\\n'\(redirect)
                    i=$((i + 1))
                done
                exec 2>/dev/null
                kill "$watchdog" 2>/dev/null
                wait "$watchdog" 2>/dev/null
                exit 7
                """
            let result = installer.run("/bin/sh", ["-c", script])
            c.expect(result.status, 7, "drains \(stream) before waiting for exit")
            c.expect(result.stderr.count, stream == "stderr" ? 237_568 : 0,
                     "captures stderr and discards stdout")
        }
        c.expect(installer.run("/nonexistent-holdfn-test", []).status, -1,
                 "reports failure to launch a tool")
    }

    /// Which identity signs a bundle, and what its designated requirement
    /// lets through. Sparkle installs, and TCC grants, whatever satisfies the
    /// installed app's requirement, so an identifier-only one on a Developer
    /// ID build hands both to any code that claims our identifier.
    private func signing(_ c: Checks) {
        print("\nInstall.designatedRequirement")
        let team = Install.designatedRequirement(identity: "09D5CCFB52D8C2AB7D3157347479701E767BB7DB")
        c.expect(team, "designated => identifier \"com.holdfn.HoldFn\" and anchor apple generic"
                    + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
                    + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
                    + " and certificate leaf[subject.OU] = \"5SB3S8ESR3\"",
                 "a Developer ID build pins the identifier, Developer ID (not Apple Development) and the team")
        c.expect(Install.designatedRequirement(identity: "Developer ID Application: Someone (5SB3S8ESR3)"),
                 team, "named or by SHA-1, the same requirement")
        c.expect(Install.designatedRequirement(identity: "holdfn-dev"),
                 "designated => identifier \"com.holdfn.HoldFn\"",
                 "the self-signed dev certificate stays identifier-only, so grants survive a rebuild")
        c.expect(Install.designatedRequirement(identity: "-"),
                 "designated => identifier \"com.holdfn.HoldFn\"", "and so does ad-hoc")

        print("\nInstall.developerIDs / chooseDeveloperID")
        let old = "09D5CCFB52D8C2AB7D3157347479701E767BB7DB"
        let new = "1111111111111111111111111111111111111111"
        let undated = "6666666666666666666666666666666666666666"
        let lineOld = "  1) \(old) \"Developer ID Application: Old Name (5SB3S8ESR3)\""
        let lineNew = "  3) \(new) \"Developer ID Application: New Name (5SB3S8ESR3)\""
        let lineUndated = "  8) \(undated) \"Developer ID Application: Unknown Date (5SB3S8ESR3)\""
        let others = """
              4) AF0CAABDD00812CCE3F43500173DED99AB492430 "Apple Development: Created via API (RP4AXPC5H3)"
              5) 2222222222222222222222222222222222222222 "Developer ID Application: Someone Else (ABCDE12345)"
              6) 4444444444444444444444444444444444444444 "Developer ID Application: Revoked (5SB3S8ESR3)" (CSSMERR_TP_CERT_REVOKED)
              7) 5555555555555555555555555555555555555555 "Developer ID Application: Evil (5SB3S8ESR3) (ABCDE12345)"
                 7 valid identities found
            """
        let both = Install.developerIDs(in: [lineOld, lineOld, lineNew, others].joined(separator: "\n"))
        c.expect(both.map(\.sha1), [old, new],
                 "one entry per certificate, our team's valid Developer IDs only")
        c.expect(both.first?.name, "Developer ID Application: Old Name (5SB3S8ESR3)", "the name is kept for logs")
        // Stands in for the keychain: the two certificates' real notBefore dates.
        let oldStart = Date(timeIntervalSince1970: 1_789_912_963)
        let dates = [old: oldStart, new: Date(timeIntervalSince1970: 1_791_533_783)]
        func pick(_ lines: [String], _ override: String?, _ dates: [String: Date]) -> String {
            let ids = Install.developerIDs(in: (lines + [others]).joined(separator: "\n"))
            do {
                return try Install.chooseDeveloperID(ids, override: override, notBefore: { dates[$0] })?.sha1
                    ?? "fallback"
            } catch {
                let listed = !ids.isEmpty && ids.allSatisfy { "\(error)".contains($0.sha1) }
                return listed ? "refused, listing each" : "refused"
            }
        }
        c.expect(pick([lineOld, lineOld], nil, dates), old,
                 "the same certificate in two keychains is one identity, not an ambiguity")
        c.expect(pick([lineOld, lineOld, lineNew], nil, dates), new, "two different ones: the newest certificate wins")
        c.expect(pick([lineNew, lineOld], nil, dates), new, "whichever order they are listed in")
        c.expect(pick([lineOld, lineUndated], nil, dates), "refused, listing each",
                 "a date that cannot be read might be the newest, so it stops")
        c.expect(pick([lineOld, lineNew], nil, [old: oldStart, new: oldStart]), "refused, listing each",
                 "and so do two certificates of the same date")
        c.expect(pick([lineOld, lineUndated, lineNew], nil, dates.merging([undated: oldStart]) { $1 }), new,
                 "a shared date below the newest does not matter")
        c.expect(pick([lineOld, lineNew], old.lowercased(), dates), old,
                 "DEVELOPER_ID_SHA1 picks one, in any case, over the newest")
        c.expect(pick([lineOld, lineNew], "2222222222222222222222222222222222222222", dates), "refused, listing each",
                 "another team's certificate is not ours to pick")
        c.expect(pick([], old, dates), "refused", "an override that is not in the keychain is an error, not a fallback")
        c.expect(pick([], nil, dates), "fallback",
                 "none of ours (other teams, Apple Development, invalid) falls back to the dev certificate or ad-hoc")
    }

    /// The gate that refuses a bundle with an Intel slice. This binary is
    /// built arm64 alone; /bin/ls, like every system binary, is not.
    private func appleSiliconOnly(_ c: Checks) throws {
        print("\nInstall.nonArm64Binaries")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("holdfn-arch-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try Data("not a binary".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        c.expect(Install.nonArm64Binaries(in: dir).count, 1, "no binary at all is not a pass")
        let own = Bundle.main.executablePath ?? CommandLine.arguments[0]
        try fm.copyItem(atPath: own, toPath: dir.appendingPathComponent("holdfn").path)
        c.expect(Install.nonArm64Binaries(in: dir), [], "arm64 alone passes, text is skipped")
        try fm.copyItem(atPath: "/bin/ls", toPath: dir.appendingPathComponent("ls").path)
        c.expect(
            Install.nonArm64Binaries(in: dir).map { $0.contains("/ls: ") }, [true],
            "a binary that is not arm64 alone is caught")
    }

    // MARK: -

    private func stopPhrase(_ c: Checks) {
        print("StopPhrase")
        guard let phrase = StopPhrase("over and out") else {
            c.expect(false, true, "the default stop phrase builds")
            return
        }

        c.expect(
            phrase.matchesTail(of: "so that's the plan over and out"), true,
            "matches a plain tail")
        c.expect(
            phrase.matchesTail(of: "so that's the plan, Over And Out!"), true,
            "matches ignoring case and punctuation")
        c.expect(phrase.matchesTail(of: "over and out we go"), false, "does not match mid-sentence")
        c.expect(phrase.matchesTail(of: "and out"), false, "does not match a partial phrase")
        c.expect(phrase.matchesTail(of: "out"), false, "does not match text shorter than the phrase")

        c.expect(phrase.strip(from: "ship it over and out"), "ship it", "strips the trailing phrase")
        c.expect(
            phrase.strip(from: "ship it, over and out."), "ship it",
            "strips the phrase with its surrounding punctuation")
        c.expect(
            phrase.strip(from: "no phrase here"), "no phrase here",
            "leaves non-matching text alone")
        c.expect(
            phrase.strip(from: "over and out we go"), "over and out we go",
            "leaves a mid-sentence occurrence alone")

        c.expect(StopPhrase("") == nil, true, "rejects an empty phrase")
        c.expect(StopPhrase("...") == nil, true, "rejects a phrase with no words")
    }

    private func hotkeys(_ c: Checks) {
        print("\nHotkey")
        c.expect(Hotkey.named("fn"), Hotkey.default, "fn resolves to the default")
        c.expect(Hotkey.named("RIGHT-Option")?.name, "right-option", "names are case-insensitive")
        c.expect(Hotkey.named("banana") == nil, true, "an unknown name is rejected, not defaulted")

        // Left and right variants share a flag, so the keycode is the only
        // thing keeping them apart — a duplicate would silently merge two keys.
        let codes = Hotkey.all.map(\.keyCode)
        c.expect(Set(codes).count, codes.count, "every hotkey has a distinct keycode")
        let names = Hotkey.all.map(\.name)
        c.expect(Set(names).count, names.count, "every hotkey has a distinct name")

        print("\nStudio.Theme")
        c.expect(Studio.Theme.named(nil).id, "ocean", "no theme stored is holdfn's own")
        c.expect(Studio.Theme.named("banana").id, "ocean", "and so is a name that no longer exists")
        c.expect(Studio.Theme.named("amber").id, "amber", "a stored one is honoured")
        c.expect(
            Studio.Theme.all.first?.id, "ocean",
            "and the app's own colour is offered first")
        func luminance(_ hex: UInt32) -> Double {
            let r = Double((hex >> 16) & 0xFF) / 255
            let g = Double((hex >> 8) & 0xFF) / 255
            let b = Double(hex & 0xFF) / 255
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }
        c.expect(
            Studio.Theme.all.allSatisfy { luminance($0.inkLight) < 0.4 }, true,
            "every light-mode ink is dark enough to read on a pale surface")
        c.expect(
            Studio.Theme.all.allSatisfy { luminance($0.inkDark) > 0.6 }, true,
            "and every dark-mode ink is light enough to read on graphite")

        print("\nLatchKey")
        c.expect(
            Hotkey.default.latchOptions.count, LatchKey.all.count,
            "fn shares a flag with nothing, so every latch is available")
        c.expect(
            Hotkey.named("right-shift")?.latchOptions.contains(LatchKey.named("shift")!), false,
            "a shift hotkey cannot latch with shift — it would lock the instant it was pressed")
        c.expect(
            Hotkey.named("right-option")?.latchOptions.contains(LatchKey.named("option")!), false,
            "and neither can option with option")
        c.expect(
            LatchKey.resolve("control", for: Hotkey.default)?.name, "control",
            "a stored choice is honoured")
        c.expect(
            LatchKey.resolve("shift", for: Hotkey.named("right-shift")!)?.name, "control",
            "one the hotkey would trip over falls back to the first that works")
        c.expect(
            LatchKey.resolve("banana", for: Hotkey.default)?.name, "shift",
            "and an unknown name falls back rather than turning sticky hold off")
    }

    private func hotkeyStateMachine(_ c: Checks) {
        print("\nHotkeyMonitor.step")
        let ropt = Hotkey.named("right-option")!
        let lopt = Hotkey.named("left-option")!

        // Real macOS flagsChanged events always carry maskNonCoalesced; if a
        // bare `==` ever creeps in where `.contains` belongs, this catches it.
        let shift = LatchKey.named("shift")!
        let noncoalesced = CGEventFlags(rawValue: 0x100)
        func press(_ h: Hotkey) -> CGEventFlags { [h.flag, noncoalesced] }
        let up: CGEventFlags = noncoalesced

        var st = HotkeyMonitor.State()
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: press(ropt)),
            .pressed, "right-option down starts a take")
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: up),
            .released, "right-option up ends it")
        c.expect(st.mode, .idle, "and lands back in idle")

        // The whole point of matching on keycode: the left key sets the same
        // flag, and must not drive a right-option hotkey.
        st = HotkeyMonitor.State()
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: ropt, latch: shift, keyCode: 58, flags: press(lopt)) == nil,
            true, "left-option does not trigger a right-option hotkey")
        c.expect(st.mode, .idle, "and leaves the state untouched")

        // fn behaves as before.
        let fn = Hotkey.default
        st = HotkeyMonitor.State()
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: fn, latch: shift, keyCode: 63, flags: press(fn)),
            .pressed, "fn down starts a take")
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: fn, latch: shift, keyCode: 63, flags: up),
            .released, "fn up ends it")

        // Sticky hold off, or not licensed: the latch is nil and `.locked`
        // must be unreachable. This is the gate, so it is checked here rather
        // than trusted to the caller that passes the nil.
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: nil, keyCode: 61,
            flags: [ropt.flag, .maskShift, noncoalesced])
        c.expect(st.mode, .holding, "with no latch, holding shift too is still just a hold")
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: ropt, latch: nil, keyCode: 61, flags: up),
            .released, "and releasing ends the take as usual")

        // A latch other than shift, since it is a setting now.
        st = HotkeyMonitor.State()
        let control = LatchKey.named("control")!
        let c0 = Date(timeIntervalSince1970: 2_000_000)
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: control, keyCode: 61,
            flags: [ropt.flag, .maskShift, noncoalesced], now: c0)
        c.expect(st.mode, .holding, "shift does not latch when control is the latch key")
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: control, keyCode: 61,
            flags: [ropt.flag, .maskControl, noncoalesced], now: c0.addingTimeInterval(1))
        c.expect(st.mode, .locked, "and control does, once the hold has lasted")

        // Hands-free: hold the hotkey, then add the latch. The dwell is what
        // separates that from a chord, so the clock is explicit here.
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func later(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: press(ropt), now: t0)
        c.expect(st.mode, .holding, "the hotkey alone is a hold")
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: shift, keyCode: 56,
            flags: [ropt.flag, .maskShift, noncoalesced], now: later(1))
        c.expect(st.mode, .locked, "shift a second into the hold locks the take")
        c.expect(
            HotkeyMonitor.step(
                state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: up,
                now: later(1.1)) == nil,
            true, "releasing the hotkey does not end a locked take")
        c.expect(
            HotkeyMonitor.step(
                state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: press(ropt),
                now: later(2)),
            .released, "the next press ends a locked take")

        // Typing \\ on a German keyboard is shift+alt+7, and alt is this
        // user's push-to-talk key. Before the dwell, that keystroke locked a
        // hands-free take open: the mic stayed on, and the next press ended
        // *that* take instead of starting the dictation they were trying to
        // give. It read as "holdfn stopped transcribing until I restart it".
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: shift, keyCode: 56,
            flags: [.maskShift, noncoalesced], now: t0)
        c.expect(st.mode, .idle, "shift alone does nothing")
        c.expect(
            HotkeyMonitor.step(
                state: &st, hotkey: ropt, latch: shift, keyCode: 61,
                flags: [ropt.flag, .maskShift, noncoalesced], now: later(0.05)),
            .pressed, "alt arriving under a held shift still starts a take")
        c.expect(st.mode, .holding, "but it is a hold, not a lock — the chord was 50ms")
        c.expect(
            HotkeyMonitor.step(
                state: &st, hotkey: ropt, latch: shift, keyCode: 61,
                flags: [.maskShift, noncoalesced], now: later(0.11)),
            .released, "and releasing alt ends it, as typing a character should")
        c.expect(st.mode, .idle, "leaving nothing latched behind")

        // The mirror image: the latch pressed a moment after the hotkey is
        // still a chord, not a decision to go hands-free.
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: press(ropt), now: t0)
        _ = HotkeyMonitor.step(
            state: &st, hotkey: ropt, latch: shift, keyCode: 56,
            flags: [ropt.flag, .maskShift, noncoalesced], now: later(0.08))
        c.expect(st.mode, .holding, "shift 80ms into a hold does not lock")

        // A release we never saw must not latch the key down forever.
        st = HotkeyMonitor.State()
        _ = HotkeyMonitor.step(state: &st, hotkey: ropt, latch: shift, keyCode: 61, flags: press(ropt))
        c.expect(
            HotkeyMonitor.step(state: &st, hotkey: ropt, latch: shift, keyCode: 56, flags: up),
            .released, "an unrelated event showing the flag clear releases the take")
    }

    /// A take started while the last one is still transcribing: the older
    /// completion lands mid-take and must not put the menu bar back to idle.
    private func takeGeneration(_ c: Checks) {
        print("\nTakeSession.Generation")
        var g = TakeSession.Generation()
        g.advance()
        let first = g.current
        c.expect(g.isCurrent(first), true, "a take's own completion resets the menu bar")
        g.advance()
        c.expect(g.isCurrent(first), false, "an older completion cannot reset a newer take")
        c.expect(g.isCurrent(g.current), true, "and the newer take's own still can")
    }

    /// Recording a key, and keeping it across a restart.
    ///
    /// The fixed list of six could not contain the key that works on someone
    /// else's keyboard — fn is in it and is unreachable on any third-party
    /// board — so a recorded key has to survive without a name.
    private func hotkeyRecording(_ c: Checks) {
        print("\nHotkey.recorded")
        let noncoalesced = CGEventFlags(rawValue: 0x100)
        func recorded(_ keyCode: Int64, _ flags: CGEventFlags) -> String? {
            Hotkey.recorded(keyCode: keyCode, flags: flags)?.name
        }
        c.expect(
            recorded(54, [.maskCommand, noncoalesced]), "right-command",
            "a key we have a name for keeps it")
        c.expect(
            recorded(179, [.maskSecondaryFn, noncoalesced]), "key 179",
            "one we do not is still recordable, named after its keycode")
        c.expect(
            recorded(54, noncoalesced), nil,
            "a release records nothing — no modifier is held")
        c.expect(
            recorded(54, [.maskCommand, .maskShift, noncoalesced]), nil,
            "and a chord records nothing rather than guessing which key was meant")

        print("\nHotkey.stored")
        let odd = Hotkey(captured: 179, flag: .maskSecondaryFn)
        c.expect(Hotkey.fromStored(odd.stored), odd, "a recorded key survives a round trip")
        c.expect(
            Hotkey.fromStored("right-command"), Hotkey.named("right-command"),
            "and a settings file from an older holdfn still names its key")
        c.expect(Hotkey.fromStored("nonsense"), nil, "an unknown name is still unknown")
        c.expect(Hotkey.fromStored(nil), nil, "nothing stored is no key")
    }

    private func audioDevices(_ c: Checks) {
        print("\nAudioDevices.find")
        let devices = [
            AudioDevices.Device(id: 1, uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
            AudioDevices.Device(id: 2, uid: "BGMDevice", name: "Background Music"),
            AudioDevices.Device(id: 3, uid: "AppleUSBAudioEngine:X", name: "Yeti Stereo Microphone"),
        ]
        func find(_ q: String) -> String? { AudioDevices.find(q, in: devices)?.name }

        c.expect(find("BGMDevice"), "Background Music", "an exact uid matches")
        c.expect(find("Yeti Stereo Microphone"), "Yeti Stereo Microphone", "an exact name matches")
        c.expect(find("yeti"), "Yeti Stereo Microphone", "a name prefix matches, case-insensitively")
        c.expect(find("Music"), "Background Music", "a substring matches when nothing better does")
        c.expect(find("nope") == nil, true, "an unknown device is rejected, not guessed at")

        // Specificity order matters: "Background Music" is a substring of
        // nothing here, but an exact name must never lose to an earlier
        // device that merely contains the query.
        let ambiguous = [
            AudioDevices.Device(id: 1, uid: "u1", name: "Studio Microphone Pro"),
            AudioDevices.Device(id: 2, uid: "u2", name: "Studio"),
        ]
        c.expect(
            AudioDevices.find("Studio", in: ambiguous)?.name, "Studio",
            "an exact name beats an earlier device that only contains the query")
    }

    private func transcriptRecall(_ c: Checks) throws {
        print("\nTranscriptRecall")
        c.expect(TranscriptRecall.fileURL.path.contains("Library/Caches/holdfn"), false,
                 "the selftest works on a scratch copy, never the person's last transcript")
        let original = TranscriptRecall.load()
        defer {
            if let original { TranscriptRecall.save(original) } else { try? TranscriptRecall.clear() }
        }

        try TranscriptRecall.clear()
        c.expect(TranscriptRecall.load() == nil, true, "nothing stored reads as nil")

        TranscriptRecall.save("hello world")
        c.expect(TranscriptRecall.load(), "hello world", "a saved transcript round-trips")

        TranscriptRecall.save("")
        c.expect(
            TranscriptRecall.load(), "hello world",
            "an empty save does not wipe the last real transcript")

        try TranscriptRecall.clear()
        TranscriptRecall.save("")
        c.expect(
            TranscriptRecall.load() == nil, true,
            "an empty save does not create a stored transcript")

        TranscriptRecall.save("hello world")
        c.expect(TranscriptRecall.load(), "hello world", "a later real save still lands")

        // It is the most sensitive thing holdfn writes; anything looser than
        // 0600 would expose every dictation to other users on the machine.
        let perms = try FileManager.default
            .attributesOfItem(atPath: TranscriptRecall.fileURL.path)[.posixPermissions] as? NSNumber
        c.expect(perms?.intValue, 0o600, "stored transcript is owner-only")

        TranscriptRecall.save("replaced")
        c.expect(
            TranscriptRecall.load(), "replaced",
            "saving overwrites — it is a last transcript, not a history")

        try TranscriptRecall.clear()
        c.expect(TranscriptRecall.load() == nil, true, "clear removes it")
    }

    private func config(_ c: Checks) throws {
        print("\nConfig")
        // Against a throwaway file, never the real one. This used to delete
        // and rewrite the user's own settings and restore a copy afterwards,
        // which held right up until something crashed in between — and it
        // printed "is not valid JSON" against their real path on the way past.
        let sandbox = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("holdfn-selftest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: sandbox)
        }

        c.expect(Config.string("hotkey") == nil, true, "a missing file reads as no value")

        try Config.set("hotkey", to: "right-option")
        c.expect(Config.string("hotkey"), "right-option", "a string round-trips")

        try Config.set("mic_idle", to: 60.0)
        c.expect(Config.double("mic_idle"), 60, "a number round-trips")
        c.expect(
            Config.string("hotkey"), "right-option",
            "writing one key preserves the others")

        try Config.set("mic_always_on", to: true)
        c.expect(Config.bool("mic_always_on"), true, "a bool round-trips")

        // Whole numbers come back from JSON as Int, not Double.
        try Config.set("mic_idle", to: 15)
        c.expect(Config.double("mic_idle"), 15, "an integer reads as a double")

        try Config.remove("hotkey")
        c.expect(Config.string("hotkey") == nil, true, "remove falls back to the default")
        c.expect(Config.double("mic_idle"), 15, "and leaves the other keys alone")

        try Data("not json".utf8).write(to: Config.path)
        c.expect(Config.string("hotkey") == nil, true, "a corrupt file is ignored, not fatal")
    }

    private func textCleaner(_ c: Checks) {
        print("\nTextCleaner")
        c.expect(
            TextCleaner.removeFillers("um, so I think uh it works"), "So I think it works",
            "removes fillers and re-capitalizes")
        // The \b in the filler pattern is what stops these from being eaten.
        c.expect(TextCleaner.removeFillers("umbrella"), "Umbrella", "keeps words that start with um")
        c.expect(
            TextCleaner.removeFillers("uhura called"), "Uhura called",
            "keeps words that start with uh")
        c.expect(
            TextCleaner.removeFillers("hello um , world"), "Hello, world",
            "collapses the spacing a removed filler leaves behind")
        c.expect(
            TextCleaner.removeFillers("Uh... okay"), "Okay",
            "eats an ellipsis trailing a filler, not just one dot")
        c.expect(
            TextCleaner.removeFillers("um. So it goes"), "So it goes",
            "eats a full stop trailing a filler")

        c.expect(TextCleaner.capitalizeFirst("hello"), "Hello", "capitalizes a leading letter")
        c.expect(
            TextCleaner.capitalizeFirst("123 abc"), "123 Abc",
            "capitalizes the first letter past a number")
        c.expect(
            TextCleaner.capitalizeFirst("Already up"), "Already up",
            "leaves already-capitalized text alone")
        c.expect(TextCleaner.capitalizeFirst(""), "", "handles empty text")
    }

    /// The settings-file key belongs to this Mac's own oMLX server, so it may
    /// only go to a loopback host. The typed (keychain) key is not exercised
    /// here; reading it needs a login keychain, see `--keychain`.
    private func omlxKey(_ c: Checks) throws {
        print("\nOMLXKey")
        let sandbox = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("holdfn-selftest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let settings = sandbox.appendingPathComponent("settings.json")
        try Data(#"{"auth":{"api_key":"DUMMY"}}"#.utf8).write(to: settings)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        setenv("HOLDFN_OMLX_SETTINGS", settings.path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            unsetenv("HOLDFN_OMLX_SETTINGS")
            try? FileManager.default.removeItem(at: sandbox)
        }

        c.expect(OMLXKey.localSettings(), "DUMMY", "the default loopback host gets the settings key")
        for host in ["localhost:8000", "[::1]:8000", "http://127.0.0.1:8000"] {
            try Config.set("omlx_host", to: host)
            c.expect(OMLXKey.localSettings(), "DUMMY", "\(host) gets the settings key")
        }
        for host in ["mac-studio.local:8000", "192.168.1.5:8000", "https://box.example"] {
            try Config.set("omlx_host", to: host)
            c.expect(OMLXKey.localSettings() == nil, true, "\(host) does not get the settings key")
        }
    }

    /// What may reach the keyboard. The transcript can come from an oMLX
    /// server or a same-user-writable file, so a control character in it
    /// must never arrive as a keystroke (Return, Escape, Ctrl-C).
    private func textInjector(_ c: Checks) {
        print("\nTextInjector")
        func typed(_ text: String) -> String { TextInjector.typeable(text) }
        c.expect(typed("Hello, world."), "Hello, world.", "plain dictation is untouched")
        c.expect(typed("echo pwned\u{0D}"), "echo pwned ", "a carriage return becomes a space")
        c.expect(typed("one\u{0A}two\ttwo"), "one two two", "newline and tab become spaces")
        c.expect(typed("a\u{1B}[2Jb\u{03}c\u{7F}d"), "a[2Jbcd", "escape, Ctrl-C and DEL are dropped")
        c.expect(typed("a\u{85}b\u{2028}c\u{2029}d"), "a b c d", "NEL and Unicode line breaks become spaces")
        c.expect(typed("x\u{202E}y\u{2066}z\u{FEFF}"), "xyz", "bidi overrides and BOM are dropped")
        c.expect(typed("👩\u{200D}💻 ab\u{200C}c"), "👩\u{200D}💻 ab\u{200C}c", "ZWJ and ZWNJ survive")
        c.expect(typed("Grüße, 東京"), "Grüße, 東京", "non-ASCII text survives")

        print("\nTextInjector.typeable — a rewrite's line breaks")
        func lines(_ text: String) -> String { TextInjector.typeable(text, lines: true) }
        c.expect(lines("Hi Tom,\n\nThanks.\r\nBest,\u{2028}[Name]\u{2029}PS\rx\u{85}y"), "Hi Tom,\n\nThanks.\nBest,\n[Name]\nPS\nx\ny",
                 "every kind of line break stays, as one \\n each")
        c.expect(lines("a\tb\u{1B}[2Jc\u{03}d\u{202E}e"), "a b[2Jcde", "a tab is still a space, and the rest still dropped")
        c.expect(typed("Hi Tom,\n\nThanks.\r\nBest,"), "Hi Tom,  Thanks.  Best,", "without it, as dictation always was")
    }

    private func audioFormat(_ c: Checks) {
        print("\nAudioCapture.isUsableInput")
        c.expect(
            AudioCapture.isUsableInput(sampleRate: 48_000, channelCount: 1), true,
            "a real device format is usable")
        c.expect(
            AudioCapture.isUsableInput(sampleRate: 0, channelCount: 1), false,
            "0 Hz is what a device mid-reconfiguration reports, and cannot be read")
        c.expect(
            AudioCapture.isUsableInput(sampleRate: 48_000, channelCount: 0), false,
            "0 channels is equally invalid")

        print("\nResponsible.appName(fromExecutablePath:)")
        c.expect(
            Responsible.appName(fromExecutablePath: "/Applications/iTerm.app/Contents/MacOS/iTerm2"),
            "iTerm.app", "a plain app is itself")
        c.expect(
            Responsible.appName(
                fromExecutablePath:
                    "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"),
            "Claude.app",
            "a nested helper collapses to the app macOS actually holds responsible")
        c.expect(
            Responsible.appName(fromExecutablePath: "/bin/zsh"), nil,
            "a shell is not an app, and naming it helps nobody")
        c.expect(
            Responsible.appName(fromExecutablePath: "/usr/local/bin/holdfn"), nil,
            "neither is our own bare binary")
        c.expect(
            Responsible.appName(fromExecutablePath: "/Users/me/My.app.backup/bin/tool"), nil,
            "a directory that merely ends in .app is not a bundle")

        print("\nAudioDevices.isPlumbing")
        c.expect(
            AudioDevices.isPlumbing(
                uid: "CADefaultDeviceAggregate-38903-4",
                name: "CADefaultDeviceAggregate-38903-4"),
            true, "CoreAudio's own wrapper is not a microphone anyone meant to pick")
        c.expect(
            AudioDevices.isPlumbing(uid: "F1B2-...", name: "quill-tap"), true,
            "and neither is the aggregate the system tap runs on")
        c.expect(
            AudioDevices.isPlumbing(uid: "F1B2-...", name: "meetfacts-tap"), true,
            "including under the Meetfacts name")
        c.expect(
            AudioDevices.isPlumbing(
                uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone"),
            false, "a real microphone is left alone")
        c.expect(
            AudioDevices.isPlumbing(
                uid: "AppleUSBAudioEngine:Logitech", name: "Logitech StreamCam"),
            false, "so is a USB one")

        print("\nSoundCheckView.meterFraction")
        c.expect(SoundCheckView.meterFraction(1), 1, "full scale fills the bar")
        c.expect(SoundCheckView.meterFraction(0), 0, "silence is an empty bar, not a crash on log(0)")
        c.expect(SoundCheckView.meterFraction(0.0005), 0, "below -60 dB stays empty")
        c.expect(
            SoundCheckView.meterFraction(0.05) > 0.5, true,
            "speech at the MicLevel 'fine' line already shows past half the bar")

        print("\nAudioDevices.defaultToRestore")
        c.expect(
            AudioDevices.defaultToRestore(current: 42, opening: 99), AudioDeviceID(42),
            "the default in place before a take is what gets put back")
        c.expect(
            AudioDevices.defaultToRestore(current: 42, opening: 42), nil,
            "opening the device that is already default changes nothing to undo")
        c.expect(
            AudioDevices.defaultToRestore(current: nil, opening: 99), nil,
            "no readable default means nothing to restore, not a guess")

        print("\nInstall.usesTimestamp")
        c.expect(
            Install.usesTimestamp(identity: "Developer ID Application: Someone (TEAMID)"), true,
            "a real certificate gets the secure timestamp notarization requires")
        c.expect(
            Install.usesTimestamp(identity: "holdfn-dev"), false,
            "a self-signed development certificate does not")
        c.expect(
            Install.usesTimestamp(identity: "-"), false,
            "and ad-hoc signing cannot be timestamped at all")

        print("\nMicLevel.of")
        c.expect(MicLevel.of(peak: 0), .silent, "no signal at all is silence")
        c.expect(MicLevel.of(peak: 0.009), .silent, "and so is the noise floor")
        c.expect(
            MicLevel.of(peak: 0.011), .tooQuiet,
            "0.011 is what a mic reads while someone talks into it and it barely hears them")
        c.expect(MicLevel.of(peak: 0.049), .tooQuiet, "still under what normal speech produces")
        c.expect(MicLevel.of(peak: 0.05), .fine, "at the threshold it passes")
        c.expect(MicLevel.of(peak: 0.3), .fine, "and a healthy level plainly does")

        print("\nAudioDevices.isHeadset")
        c.expect(
            AudioDevices.isHeadset(
                name: "MacBook Pro Microphone", transport: kAudioDeviceTransportTypeBuiltIn),
            false, "the built-in mic is not a headset")
        c.expect(
            AudioDevices.isHeadset(
                name: "John’s AirPods Pro - Find My",
                transport: kAudioDeviceTransportTypeBluetooth),
            true, "AirPods are a headset by transport")
        c.expect(
            AudioDevices.isHeadset(
                name: "USB Headset", transport: kAudioDeviceTransportTypeUSB),
            true, "a USB headset is named as one")
        c.expect(
            AudioDevices.isHeadset(
                name: "Shure MV7", transport: kAudioDeviceTransportTypeUSB),
            false, "a USB mic is not a headset")
    }

    /// The decisions the HAL capture makes without hardware: which device to
    /// open, when to give a borrowed default back, when a take is dead, when a
    /// rebuild is a storm, and how a take keeps one timebase across rates.
    /// The monitor that says dictation is failing while it still matters,
    /// once per problem rather than once per take.
    private func health(_ c: Checks) throws {
        print("\nHealth")
        // Steps run on the main actor; the checks are made outside it.
        let steps: [(String, String, String)] = MainActor.assumeIsolated {
            nonisolated(unsafe) var alerts: [String] = []
            var out: [(String, String, String)] = []
            func note(_ actual: Any?, _ expected: Any?, _ label: String) {
                out.append(("\(actual.map { "\($0)" } ?? "nil")", "\(expected.map { "\($0)" } ?? "nil")", label))
            }
            // A clock the steps move by hand (SelfTest+UXShell covers the
            // rest), and a ledger in memory, not the person's.
            nonisolated(unsafe) var clock = Date(timeIntervalSince1970: 1_793_900_000)
            let health = Health(
                now: { clock }, alert: { alerts.append($0.title) }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
            health.report("take.failed", "holdfn heard nothing", title: "holdfn heard nothing")
            note(alerts, ["holdfn heard nothing"], "the first failed take alerts, under its own title")
            health.report("take.failed", "holdfn heard nothing", title: "holdfn heard nothing")
            health.report("take.failed", "holdfn caught no words", title: "holdfn caught no words")
            note(alerts.count, 1, "a streak of failed takes alerts once")
            note(health.summary, "holdfn caught no words", "and the menu shows the latest")
            health.report("doctor.accessibility", "accessibility: not granted")
            note(health.summary, "holdfn caught no words (+1 more)", "the menu counts the rest")
            clock += 61
            health.clear("take.failed", resolved: "dictation is working again")
            note(alerts.count, 2, "a working take is not announced: the row goes")
            note(health.summary, "accessibility: not granted", "and the menu has the rest")
            return out
        }
        for (actual, expected, label) in steps { c.expect(actual, expected, label) }

        print("\nHeartbeat")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-beat-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        Heartbeat.write(.init(at: Date(timeIntervalSince1970: 1_793_900_000), clean: false), to: url)
        c.expect(Heartbeat.uncleanExit(Heartbeat.read(from: url), bootedAt: Date(timeIntervalSince1970: 1_793_000_000)) != nil,
                 true, "a crash is reported at the next launch")
        c.expect(Heartbeat.uncleanExit(.init(at: Date(), clean: true)), nil, "an orderly quit is not")
        c.expect(Heartbeat.uncleanExit(nil), nil, "nor is a first launch")
        try? FileManager.default.removeItem(at: url)
        Uninstall.done = true
        Heartbeat.write(.init(at: Date(), clean: false), to: url)
        Uninstall.done = false
        c.expect(FileManager.default.fileExists(atPath: url.path), false,
                 "after Uninstall, the minute check writes nothing back, whatever the Trash said")
    }

    private func captureLogic(_ c: Checks) {
        print("\nAudioDevices.choose")
        let builtIn = AudioDevices.Device(id: 1, uid: "BuiltInMicrophoneDevice", name: "MacBook Pro Microphone")
        let cam = AudioDevices.Device(id: 2, uid: "AppleUSBAudioEngine:StreamCam", name: "Logitech StreamCam")
        let pods = AudioDevices.Device(id: 3, uid: "74-77-86:input", name: "JCW’s AirPods Pro")
        let bgm = AudioDevices.Device(id: 4, uid: "BGMDevice", name: "Background Music")
        let jabra = AudioDevices.Device(id: 5, uid: "AppleUSBAudioEngine:Jabra", name: "Jabra Link 390")
        let all = [builtIn, cam, pods, bgm, jabra]
        let transports: [AudioDeviceID: UInt32] = [
            1: kAudioDeviceTransportTypeBuiltIn, 2: kAudioDeviceTransportTypeUSB,
            3: kAudioDeviceTransportTypeBluetooth, 4: kAudioDeviceTransportTypeVirtual,
            5: kAudioDeviceTransportTypeUSB,
        ]
        func choose(
            pinned: String? = nil, avoiding: String? = nil, defaultID: AudioDeviceID?,
            lidClosed: Bool = false, devices: [AudioDevices.Device]? = nil
        ) -> String {
            guard let choice = AudioDevices.choose(
                pinnedUID: pinned, avoiding: avoiding, devices: devices ?? all, defaultID: defaultID,
                lidClosed: lidClosed, transport: { transports[$0] ?? kAudioDeviceTransportTypeUnknown })
            else { return "nil" }
            return "\(choice.device.name) \(choice.mode)"
        }
        c.expect(choose(pinned: cam.uid, defaultID: 1), "Logitech StreamCam pinned", "a pinned device wins")
        c.expect(
            choose(pinned: cam.uid, defaultID: 3), "Logitech StreamCam pinned",
            "and keeps winning while a headset is the default — the b4fa264 case")
        c.expect(
            choose(defaultID: 3), "MacBook Pro Microphone followingDefault",
            "a headset default gives way to the built-in mic")
        c.expect(
            choose(defaultID: 4), "MacBook Pro Microphone followingDefault",
            "so does a virtual default like Background Music")
        c.expect(choose(defaultID: 2), "Logitech StreamCam followingDefault", "a real default is followed")
        c.expect(
            choose(pinned: "gone-uid", defaultID: 2), "Logitech StreamCam followingDefault",
            "a pinned device that is not connected falls back to the default")
        c.expect(
            choose(pinned: jabra.uid, avoiding: jabra.uid, defaultID: 1), "MacBook Pro Microphone fallback",
            "a pinned device set aside for a take stands down for the built-in mic")
        c.expect(
            choose(pinned: jabra.uid, avoiding: jabra.uid, defaultID: 1, lidClosed: true),
            "Jabra Link 390 pinned",
            "but not with the lid closed, when the built-in mic is cut in hardware")
        c.expect(
            choose(defaultID: 3, lidClosed: true), "JCW’s AirPods Pro followingDefault",
            "nor for a headset default with the lid closed")
        c.expect(
            choose(defaultID: 4, devices: [bgm, cam]), "Logitech StreamCam followingDefault",
            "a virtual default with no built-in mic picks a real input, never the virtual one")

        print("\nAudioDevices.shouldRestoreDefault")
        c.expect(
            AudioDevices.shouldRestoreDefault(current: 3, weSet: 3), true,
            "a borrowed default still on holdfn's pick is given back")
        c.expect(
            AudioDevices.shouldRestoreDefault(current: 2, weSet: 3), false,
            "one the person or another app changed since is left alone")
        c.expect(
            AudioDevices.shouldRestoreDefault(current: 3, weSet: nil), false,
            "nothing borrowed, nothing restored")

        print("\nAudioCapture.skipAfterTake")
        func skip(_ current: String?, ranOn: String?, _ verdict: AudioCapture.TakeVerdict) -> String? {
            AudioCapture.skipAfterTake(current: current, pinnedUID: "jabra", ranOn: ranOn, verdict: verdict)
        }
        c.expect(skip(nil, ranOn: "jabra", .dead), "jabra", "a dead take on the pinned device sets it aside")
        c.expect(skip("jabra", ranOn: "builtin", .worked), nil, "a good stand-in take sends the next back to it")
        c.expect(skip("jabra", ranOn: "builtin", .dead), nil, "so does a stand-in that did not help")
        c.expect(skip("jabra", ranOn: "builtin", .inconclusive), "jabra", "a quick tap decides nothing")
        c.expect(skip(nil, ranOn: "jabra", .worked), nil, "a working pinned device stays")
        c.expect(
            AudioCapture.skipAfterTake(current: nil, pinnedUID: nil, ranOn: "x", verdict: .dead), nil,
            "with nothing pinned there is nothing to set aside")

        print("\nAudioCapture.liveness")
        typealias Signal = AudioCapture.TakeSignal
        c.expect(AudioCapture.liveness(Signal()), .noBuffers, "no buffers is no buffers")
        c.expect(
            AudioCapture.liveness(Signal(buffers: 40, peak: 0, leadingZeroSeconds: 0.31, signalSeen: false)),
            .noSignal, "300 ms of exact zeros counts the same as no buffers")
        c.expect(
            AudioCapture.liveness(Signal(buffers: 10, peak: 0, leadingZeroSeconds: 0.2, signalSeen: false)),
            .ok, "a shorter run of zeros at spin-up is not judged yet")
        c.expect(
            AudioCapture.liveness(Signal(buffers: 90, peak: 0.002, leadingZeroSeconds: 0.4, signalSeen: true)),
            .ok, "zeros that gave way to any signal are a slow start, not a dead mic")

        print("\nTakeSession.classify")
        func classify(_ signal: Signal, seconds: Double = 2, held: Double = 2) -> TakeSession.Outcome {
            TakeSession.classify(signal: signal, seconds: seconds, held: held)
        }
        c.expect(classify(Signal(), seconds: 0, held: 0.4), .tap, "an empty quick tap is a tap")
        c.expect(classify(Signal(), seconds: 0, held: 3), .failed(.noBuffers), "an empty held take failed")
        c.expect(
            classify(Signal(buffers: 200, peak: 0, leadingZeroSeconds: 2, signalSeen: false)),
            .failed(.noSignal), "two seconds of exact zeros is a dead device")
        c.expect(
            classify(Signal(buffers: 200, peak: 0.004, leadingZeroSeconds: 0, signalSeen: true)),
            .failed(.silence(peak: 0.004)), "signal under the noise floor is silence")
        c.expect(
            classify(Signal(buffers: 20, peak: 0.004, leadingZeroSeconds: 0, signalSeen: true), seconds: 0.4),
            .transcribe(realAudio: false), "a short quiet take is still transcribed, but not as real audio")
        c.expect(
            classify(Signal(buffers: 200, peak: 0.2, leadingZeroSeconds: 0, signalSeen: true)),
            .transcribe(realAudio: true), "speech is transcribed")
        c.expect(TakeSession.Outcome.failed(.noSignal).verdict, .dead, "exact zeros mark the device dead")
        c.expect(TakeSession.Outcome.failed(.silence(peak: 0.004)).verdict, .inconclusive, "quiet does not")

        print("\nTakeSession.message")
        let zeros = TakeSession.message(for: .noSignal, device: "Jabra Link 390", micGranted: true, standIn: "MacBook Pro Microphone")
        c.expect(zeros.body.hasPrefix("Jabra Link 390 is sending no signal"), true, "exact zeros blame the device by name")
        c.expect(zeros.body.hasSuffix("The next take uses MacBook Pro Microphone."), true, "and say where the next take goes")
        c.expect(zeros.body.localizedCaseInsensitiveContains("you were"), false, "never that the person was silent")
        let denied = TakeSession.message(for: .noSignal, device: "Jabra Link 390", micGranted: false)
        c.expect(denied.body.contains("Privacy & Security › Microphone"), true, "without the grant, permission is named")

        print("\nAudioCapture.staleReason")
        func stale(pending: Bool = false, running: Bool = true, alive: Bool = true, wanted: AudioDeviceID? = 2) -> String? {
            AudioCapture.staleReason(changePending: pending, running: running, alive: alive, wantedID: wanted, boundID: 2)
        }
        c.expect(stale(), nil, "a running unit on the wanted, living device is reused")
        c.expect(stale(pending: true) != nil, true, "not with a hardware change pending")
        c.expect(stale(running: false) != nil, true, "not once the unit has stopped")
        c.expect(stale(alive: false) != nil, true, "not once the device is gone")
        c.expect(stale(wanted: 1) != nil, true, "not when a different device is wanted")
        c.expect(stale(wanted: nil), nil, "no input at all is no reason to drop the one that works")

        print("\nAudioCapture.allowRebuild")
        c.expect(AudioCapture.allowRebuild(history: [], now: 100), true, "a first rebuild is allowed")
        c.expect(AudioCapture.allowRebuild(history: [90, 95], now: 100), true, "so is a third")
        c.expect(AudioCapture.allowRebuild(history: [90, 95, 99], now: 100), false, "a fourth inside a minute is a storm")
        c.expect(AudioCapture.allowRebuild(history: [30, 35, 39], now: 100), true, "old ones age out")

        tapConverter(c)
    }

    /// The resampler a take runs through. Synthetic buffers, no hardware.
    private func tapConverter(_ c: Checks) {
        print("\nTapConverter")
        c.expect(TapConverter.outputCapacity(frames: 4800, sampleRate: 48_000), 1664, "48 kHz → 16 kHz is a third, plus slack")
        c.expect(TapConverter.outputCapacity(frames: 2400, sampleRate: 24_000), 1664, "24 kHz → 16 kHz is two thirds")
        c.expect(TapConverter.outputCapacity(frames: 1600, sampleRate: 16_000), 1664, "16 kHz is one to one")

        /// One second at `rate`, in `rate / 100` frame buffers, through its own converter.
        func oneSecond(at rate: Double) -> Int {
            guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
                let converter = TapConverter(from: format)
            else { return -1 }
            let frames = AVAudioFrameCount(rate / 100)
            var out = 0
            var phase = 0.0
            for _ in 0..<100 {
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
                    let data = buffer.floatChannelData
                else { return -1 }
                buffer.frameLength = frames
                for i in 0..<Int(frames) {
                    data[0][i] = Float(sin(phase)) * 0.3
                    phase += 2 * .pi * 440 / rate
                }
                out += converter.convert(buffer)?.count ?? 0
            }
            return out
        }
        func near16k(_ n: Int) -> Bool { abs(n - 16_000) <= 160 }
        let at48 = oneSecond(at: 48_000)
        let at24 = oneSecond(at: 24_000)
        c.expect(near16k(at48), true, "a second at 48 kHz comes out a second at 16 kHz (\(at48) frames)")
        c.expect(near16k(at24), true, "and so does a second at 24 kHz (\(at24) frames)")
        c.expect(
            abs(at48 + at24 - 32_000) <= 320, true,
            "a take that moves from 48 kHz to 24 kHz mid-way keeps two seconds, not one and a half")

        guard let mono48 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48_000, channels: 1, interleaved: false),
            let mono24 = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false),
            let converter = TapConverter(from: mono48),
            let wrong = AVAudioPCMBuffer(pcmFormat: mono24, frameCapacity: 240)
        else { return }
        wrong.frameLength = 240
        c.expect(converter.convert(wrong) == nil, true, "a 24 kHz buffer is never read as 48 kHz: it is dropped")
    }

    private func vocabulary(_ c: Checks) throws {
        print("\nVocabularyCorrector")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdfn-vocab-selftest.txt")
        let contents = """
            EDEL: edel, edle, edl, a dell, Adele, adl, adle, Ed L
            Moltgraph: moltgraph, multgraph, multcraft
            Canton
            """
        try contents.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        guard let vocab = VocabularyCorrector(url: url) else {
            c.expect(false, true, "a vocabulary file loads")
            return
        }
        c.expect(vocab.count, 3, "loads every term")

        c.expect(vocab.correct("talk to adl about it"), "talk to EDEL about it", "rewrites adl")
        c.expect(vocab.correct("adle shipped it"), "EDEL shipped it", "rewrites adle")
        c.expect(vocab.correct("ask Ed L next"), "ask EDEL next", "rewrites Ed L")
        c.expect(vocab.correct("edle and a dell"), "EDEL and EDEL", "rewrites listed aliases")
        c.expect(
            vocab.correct("open Moltgraph and the multcraft graph"),
            "open Moltgraph and the Moltgraph graph",
            "rewrites multcraft")
        c.expect(
            vocab.correct("the multgraph view"), "the Moltgraph view",
            "rewrites multgraph")
        c.expect(vocab.correct("cantun later"), "Canton later", "fuzzy-matches a close misspelling")
        c.expect(vocab.correct("the idle token"), "the idle token", "leaves ordinary idle alone")
    }

    private func parakeetInput(_ c: Checks) {
        print("\nParakeetTranscriber.validateSampleCount")
        for count in [0, 1_440, 4_799] {
            do {
                try ParakeetTranscriber.validateSampleCount(count)
                c.expect(false, true, "rejects \(count) samples before loading a model")
            } catch {
                c.expect(String(describing: error).contains("0.3"), true,
                         "explains the minimum recording duration")
            }
        }
        for count in [4_800, 16_000] {
            do {
                try ParakeetTranscriber.validateSampleCount(count)
                c.expect(true, true, "accepts \(count) samples without a volume threshold")
            } catch {
                c.expect(false, true, "accepts \(count) samples")
            }
        }
    }

    private func whisperSanitize(_ c: Checks) {
        print("\nWhisperKitTranscriber.sanitize")
        c.expect(
            WhisperKitTranscriber.sanitize(
                "[BLANK_AUDIO] hello (silence) world <|nospeech|> *background noise*"),
            "hello world",
            "strips every non-speech token shape")
        c.expect(
            WhisperKitTranscriber.sanitize("[BLANK_AUDIO]"), "",
            "silence alone becomes empty text")
        c.expect(WhisperKitTranscriber.sanitize("   "), "", "whitespace alone becomes empty text")
    }

    /// HoldFn's oMLX address: its own `omlx_host`, else Meetfacts' loopback one.
    private func siblingHost(_ c: Checks) throws {
        print("\nConfig.siblingHost — HoldFn's own, else Meetfacts'")
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("holdfn-sibling-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let own = dir.appendingPathComponent("holdfn.json")
        let sibling = dir.appendingPathComponent("meetfacts.json")

        func write(_ url: URL, _ object: [String: Any]) {
            if let data = try? JSONSerialization.data(withJSONObject: object) {
                try? data.write(to: url)
            }
        }
        func setEnv(_ key: String, _ value: String) -> String? {
            let before = getenv(key).map { String(cString: $0) }
            setenv(key, value, 1)
            return before
        }
        func restore(_ key: String, _ before: String?) {
            if let before { setenv(key, before, 1) } else { unsetenv(key) }
        }
        write(sibling, ["omlx_host": "http://127.0.0.1:9123"])
        write(own, [:])
        let restoreConfig = setEnv("HOLDFN_CONFIG", own.path)
        let restoreSibling = setEnv("HOLDFN_SIBLING_CONFIG", sibling.path)
        defer {
            restore("HOLDFN_CONFIG", restoreConfig)
            restore("HOLDFN_SIBLING_CONFIG", restoreSibling)
        }
        c.expect(
            Config.omlxHost()?.absoluteString, "http://127.0.0.1:9123",
            "with no host of its own, HoldFn follows the one Meetfacts is set to")
        write(own, ["omlx_host": "http://127.0.0.1:8123"])
        c.expect(
            Config.omlxHost()?.absoluteString, "http://127.0.0.1:8123",
            "and its own host wins when it has one")
        write(own, [:])
        write(sibling, ["omlx_host": "studio.example:8000"])
        c.expect(
            Config.omlxHost(), nil,
            "a sibling host on another machine is not followed: recordings go there only on HoldFn's own say")
        write(sibling, ["omlx_host": "http://192.168.1.5:8000"])
        c.expect(Config.omlxHost(), nil, "nor a plain-HTTP one on the network")
        write(sibling, ["omlx_host": "localhost:9124"])
        c.expect(
            Config.omlxHost()?.absoluteString, "http://localhost:9124",
            "a typed loopback address without a scheme is still followed")
        write(sibling, ["omlx_host": "studio.example:8000"])
        write(own, ["omlx_host": "studio.example:8000"])
        try Config.remove("omlx_host")
        c.expect(
            Config.omlxHost(), nil,
            "Use This Mac clears HoldFn's own host and lands on this Mac, not on Meetfacts' remote one")
        try? FileManager.default.removeItem(at: own)
        try? FileManager.default.removeItem(at: sibling)
        c.expect(Config.omlxHost(), nil, "neither file has a host: nil, and the default port takes over")
    }
}
