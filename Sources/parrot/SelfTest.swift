import ArgumentParser
import CoreGraphics
import CoreAudio
import AVFoundation
import Foundation

/// Tiny assertion accumulator: prints one line per check and remembers how
/// many failed, so `run()` can set the exit code.
private final class Checks {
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
/// are the parts that can silently corrupt the text parrot types for you.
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
    /// so getting either wrong stops parrot with "unknown model" or points
    /// dictation at nowhere.
    private func omlxIdentifiers(_ c: Checks) {
        print("\nOMLX.address")
        func text(_ typed: String) -> String { OMLX.address(typed)?.absoluteString ?? "nil" }
        c.expect(text("192.168.1.5:8000"), "http://192.168.1.5:8000", "bare host and port gains a scheme")
        c.expect(text("mac-studio.local:8000"), "http://mac-studio.local:8000", "bonjour name")
        c.expect(text("https://box.example:443"), "https://box.example:443", "an explicit scheme is kept")
        c.expect(text("  127.0.0.1:8000  "), "http://127.0.0.1:8000", "surrounding space is trimmed")
        c.expect(text(""), "nil", "empty is not an address")
        c.expect(text(":8000"), "nil", "a port with no host is not an address")

        print("\nOMLX model ids")
        c.expect(OMLX.id(for: "whisper-large-v3"), "omlx:whisper-large-v3", "a served name gains the prefix")
        c.expect(OMLX.name(in: "omlx:whisper-large-v3"), "whisper-large-v3", "and comes back out of it")
        c.expect(OMLX.name(in: "parakeet-tdt-0.6b"), nil, "one of parrot's own is not oMLX's")
        c.expect(OMLX.name(in: "omlx:"), nil, "a prefix with no name is not a model")
        c.expect(
            ModelRegistry.find("omlx:whisper-large-v3")?.engine, .omlx,
            "the registry resolves an oMLX id without asking the server")
        c.expect(
            ModelRegistry.find("parakeet-tdt-0.6b")?.engine, .parakeet,
            "and still resolves parrot's own")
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
    }

    func run() throws {
        let c = Checks()
        stopPhrase(c)
        hotkeys(c)
        audioDevices(c)
        try transcriptRecall(c)
        try config(c)
        hotkeyStateMachine(c)
        textCleaner(c)
        whisperSanitize(c)
        audioFormat(c)
        try vocabulary(c)
        parakeetInput(c)
        installerOutput(c)
        signing(c)
        releaseGate(c)
        loginItemPlist(c)
        updaterRelaunchOwnership(c)
        try trialAndLicence(c)
        omlxIdentifiers(c)
        modelWeights(c)
        hotkeyRecording(c)

        print()
        if c.failures > 0 {
            print("✗ \(c.failures) check(s) failed")
            throw ExitCode(1)
        }
        print("✓ all checks passed")
    }

    /// The trial clock and the licence on disk.
    ///
    /// Both write real files and a real keychain item, so both are pointed at
    /// disposable ones. Clobbering the live trial would silently hand this Mac
    /// another thirty days, or take them away.
    private func trialAndLicence(_ c: Checks) throws {
        print("\nLicenceStore.publicKey")
        c.expect(
            LicenceStore.publicKey != nil, true,
            "the embedded key parses — a mistyped constant fails here, not on a customer's Mac")

        // The same licence quill's selftest uses, signed by aviary/licence
        // with the one private key. A bundle covers both apps, and this is the
        // check that proves parrot honours a licence sold for the pair.
        let real = """
            ----- BEGIN PATRONUM LICENCE -----
            eyJ2IjoxLCJpZCI6IlBRLVRFU1QtMDAwMS0wMDAxIiwibmFtZSI6IlRlc3QgQnV5ZXIiLCJlbWFpbCI6InRlc3RAZXhhbXBsZS5jb20iLCJwcm9kdWN0cyI6WyJxdWlsbCIsInBhcnJvdCJdLCJlZGl0aW9uIjoicHJvIiwiaXNzdWVkIjoiMjAyNi0wOS0yMiIsInVwZGF0ZXNVbnRpbCI6IjIwMjctMDktMjIiLCJtYWpvclZlcnNpb24iOjF9
            .
            od6Wsx3rFE9fhwrOzDb8J03pttDuTwTY-JbFJQf5a5Zeaj7Pmr_dOjakSeO41GvM3_l2f5bgzvrTqNUIy5BCAw
            ----- END PATRONUM LICENCE -----
            """

        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("parrot-licence-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        setenv("PARROT_LICENCE", dir.appendingPathComponent("licence.txt").path, 1)
        defer { unsetenv("PARROT_LICENCE") }

        print("\nLicenceStore.save")
        c.expect(LicenceStore.licence(), nil, "nothing stored is no licence")
        let saved = try LicenceStore.save(real)
        c.expect(saved.covers("parrot"), true, "a bundle licence covers this half too")
        c.expect(
            LicenceStore.product, "parrot",
            "and this build asks about itself, not about the other app")

        print("\nTrial")
        setenv("PARROT_TRIAL", dir.appendingPathComponent("trial").path, 1)
        setenv("PARROT_TRIAL_SERVICE", "com.patronum.parrot.selftest", 1)
        defer {
            Trial.erase()
            unsetenv("PARROT_TRIAL")
            unsetenv("PARROT_TRIAL_SERVICE")
        }
        Trial.erase()
        c.expect(Trial.started(), nil, "a Mac that has never run parrot has no trial")
        let start = Trial.startIfNeeded()
        c.expect(Trial.startIfNeeded(now: start.addingTimeInterval(86_400)), start,
                 "opening it again does not restart the clock")

        print("\nEntitlement")
        c.expect(LicenceStore.entitlement(now: start), .pro, "a licence outranks the trial")
        try LicenceStore.remove()
        c.expect(
            LicenceStore.entitlement(now: start.addingTimeInterval(86_400)),
            .trial(daysLeft: 29), "without one, the trial with its days left")
        c.expect(
            LicenceStore.entitlement(now: start.addingTimeInterval(40 * 86_400)), .free,
            "and after it, the free tier — not a lockout")

        print("\nProFeature")
        c.expect(
            ProFeature.allCases.allSatisfy { !$0.label.isEmpty && !$0.blurb.isEmpty }, true,
            "every Pro feature can say what it is, since the licence pane lists them")
    }

    private func updaterRelaunchOwnership(_ c: Checks) {
        print("\nUpdater.ownsPID")
        // Whether launchd owns this process decides who relaunches it after an
        // update. Getting it wrong is silent: the app installs, quits, and
        // never returns.
        let loaded = """
            com.patronum.parrot = {
                    active count = 1
                    path = /Users/x/Library/LaunchAgents/com.patronum.parrot.plist
                    state = running
                    pid = 4242
                    program = /Applications/parrot.app/Contents/MacOS/parrot
            }
            """
        c.expect(Updater.ownsPID(loaded, pid: 4242), true, "our pid — launchd owns us")
        c.expect(Updater.ownsPID(loaded, pid: 99), false,
                 "job loaded but a different pid — a second copy is not the managed one")
        c.expect(Updater.ownsPID("Could not find service", pid: 4242), false,
                 "no job at all — a drag install, Sparkle must relaunch it")
        c.expect(Updater.ownsPID("", pid: 4242), false, "empty output")
    }

    private func loginItemPlist(_ c: Checks) {
        print("\nLoginItem.plist")
        // Pure: builds the dictionary, touches no disk. The menu-bar toggle and
        // `install --launch-at-login` both go through this, so a drift here
        // would silently give the two paths different agents.
        let exe = "/Applications/parrot.app/Contents/MacOS/parrot"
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
        c.expect(installer.run("/nonexistent-parrot-test", []).status, -1,
                 "reports failure to launch a tool")
    }

    /// The release gate. `bundle` only consults it in a Release build, and
    /// nothing can call into a Release build — so it is exercised here, where
    /// it compiles in both configurations.
    private func releaseGate(_ c: Checks) {
        print("\nBundleCommand.releaseBlocker")
        c.expect(
            BundleCommand.releaseBlocker(identity: "-"),
            "✗ refusing to bundle a release build: - cannot be notarized\n"
                + "  need a Developer ID Application identity — pass --identity\n",
            "ad-hoc is refused, in these exact bytes")
        c.expect(
            BundleCommand.releaseBlocker(identity: "parrot-dev") != nil, true,
            "the self-signed dev certificate is refused")
        c.expect(
            BundleCommand.releaseBlocker(identity: "Developer ID Application: Someone (5SB3S8ESR3)"),
            nil, "a Developer ID by name may be bundled")
        c.expect(
            BundleCommand.releaseBlocker(identity: String(repeating: "A", count: 40)),
            nil, "and so may one by SHA-1")
    }

    /// Which identity signs a bundle, and what its designated requirement
    /// lets through. Sparkle installs, and TCC grants, whatever satisfies the
    /// installed app's requirement, so an identifier-only one on a Developer
    /// ID build hands both to any code that claims our identifier.
    private func signing(_ c: Checks) {
        print("\nInstall.designatedRequirement")
        let team = Install.designatedRequirement(identity: "09D5CCFB52D8C2AB7D3157347479701E767BB7DB")
        c.expect(team, "designated => identifier \"com.patronum.parrot\" and anchor apple generic"
                    + " and certificate 1[field.1.2.840.113635.100.6.2.6] exists"
                    + " and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
                    + " and certificate leaf[subject.OU] = \"5SB3S8ESR3\"",
                 "a Developer ID build pins the identifier, Developer ID (not Apple Development) and the team")
        c.expect(Install.designatedRequirement(identity: "Developer ID Application: Someone (5SB3S8ESR3)"),
                 team, "named or by SHA-1, the same requirement")
        c.expect(Install.designatedRequirement(identity: "parrot-dev"),
                 "designated => identifier \"com.patronum.parrot\"",
                 "the self-signed dev certificate stays identifier-only, so grants survive a rebuild")
        c.expect(Install.designatedRequirement(identity: "-"),
                 "designated => identifier \"com.patronum.parrot\"", "and so does ad-hoc")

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
        c.expect(pick([lineOld, lineNew], old.lowercased(), dates), old,
                 "DEVELOPER_ID_SHA1 picks one, in any case, over the newest")
        c.expect(pick([lineOld, lineNew], "2222222222222222222222222222222222222222", dates), "refused, listing each",
                 "another team's certificate is not ours to pick")
        c.expect(pick([], old, dates), "refused", "an override that is not in the keychain is an error, not a fallback")
        c.expect(pick([], nil, dates), "fallback",
                 "none of ours (other teams, Apple Development, invalid) falls back to the dev certificate or ad-hoc")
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
        c.expect(Studio.Theme.named(nil).id, "ocean", "no theme stored is parrot's own")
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
        // give. It read as "parrot stopped transcribing until I restart it".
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
            "and a settings file from an older parrot still names its key")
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

        // It is the most sensitive thing parrot writes; anything looser than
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
            .appendingPathComponent("parrot-selftest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("PARROT_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("PARROT_CONFIG")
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

    /// What the input node reports after sleep/wake. AVAudioFormat has no
    /// initializer that accepts 0 Hz, so it has to be built from an ASBD.
    private func zeroHzFormat() -> AVAudioFormat? {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 0,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        return AVAudioFormat(streamDescription: &asbd)
    }

    private func audioFormat(_ c: Checks) {
        print("\nAudioCapture.isUsableInput")
        c.expect(
            AudioCapture.isUsableInput(sampleRate: 48_000, channelCount: 1), true,
            "a real device format is usable")
        c.expect(
            AudioCapture.isUsableInput(sampleRate: 0, channelCount: 1), false,
            "0 Hz is what installTap aborts on after sleep")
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
            Responsible.appName(fromExecutablePath: "/usr/local/bin/parrot"), nil,
            "neither is our own bare binary")
        c.expect(
            Responsible.appName(fromExecutablePath: "/Users/me/My.app.backup/bin/tool"), nil,
            "a directory that merely ends in .app is not a bundle")

        print("\nAudioCapture.tapFormat")
        let hz16 = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let hz48 = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let dead = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        c.expect(
            AudioCapture.tapFormat(hardware: hz16, nodeOutput: hz48)?.sampleRate, 16_000,
            "the hardware format wins — tapping the node's stale 48k aborts on a 16k headset")
        c.expect(
            AudioCapture.tapFormat(hardware: dead, nodeOutput: hz48)?.channelCount, 2,
            "channel count comes from the hardware too — a 1ch tap on a 2ch device gets no buffers")
        if let zero = zeroHzFormat() {
            c.expect(
                AudioCapture.tapFormat(hardware: zero, nodeOutput: hz48)?.sampleRate, 48_000,
                "a 0 Hz hardware format after wake falls back to the node's format")
            c.expect(
                AudioCapture.tapFormat(hardware: zero, nodeOutput: zero) == nil, true,
                "neither usable means don't tap at all")
        }

        print("\nAudioCapture.shouldReuseWarmGraph")
        c.expect(
            AudioCapture.shouldReuseWarmGraph(
                flaggedRunning: true, hardwareRunning: true, formatUsable: true),
            true, "a live warm graph is reused")
        c.expect(
            AudioCapture.shouldReuseWarmGraph(
                flaggedRunning: true, hardwareRunning: false, formatUsable: true),
            false,
            "a self-stopped engine is not reused even if the format still looks valid")
        c.expect(
            AudioCapture.shouldReuseWarmGraph(
                flaggedRunning: true, hardwareRunning: true, formatUsable: false),
            false, "a 0 Hz warm graph is not reused")
        c.expect(
            AudioCapture.shouldReuseWarmGraph(
                flaggedRunning: false, hardwareRunning: false, formatUsable: true),
            false, "a cold engine is not treated as warm")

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
            Install.usesTimestamp(identity: "parrot-dev"), false,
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

    private func vocabulary(_ c: Checks) throws {
        print("\nVocabularyCorrector")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("parrot-vocab-selftest.txt")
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
}
