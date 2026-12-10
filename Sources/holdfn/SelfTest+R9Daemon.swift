import ArgumentParser
import Foundation
import Synchronization

/// Round 9's daemon checks: weeks of use, upgrades from older builds, and
/// the files they leave. Every file is in a scratch home or folder; the
/// person's settings, logs, models, trial and audio devices are never read
/// or touched.
extension SelfTest {
    func r9Daemon(_ c: Checks) throws {
        unknownModel(c)
        try logTrim(c)
        try configWarnedOnce(c)
        try badCopiesCapped(c)
        try unreadableModelRecord(c)
        try modelRecordedOnce(c)
        try loginItemRepair(c)
        onboardedAtLaunch(c)
        reinstallLogin(c)
        trialClockBack(c)
        try parrotVocabulary(c)
        previewBackoff(c)
        borrowedInput(c)
    }

    private func scratch(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r9-\(name)-\(UUID().uuidString)").standardized
    }

    private func put(_ url: URL, _ text: String) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// A file of `bytes` that takes no room: its size is what is counted.
    private func sparseFile(_ url: URL, bytes: UInt64) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: bytes)
        try handle.close()
    }

    /// The settings file pointed at a scratch one for `body`.
    private func withScratchConfig(_ name: String, _ body: (URL) throws -> Void) rethrows {
        let folder = scratch(name)
        setenv("HOLDFN_CONFIG", folder.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: folder)
        }
        try body(folder)
    }

    /// What `body` writes to stderr.
    func stderrText(_ body: () -> Void) -> String {
        let file = scratch("stderr")
        let fd = Darwin.open(file.path, O_WRONLY | O_CREAT | O_TRUNC, 0o600)
        let saved = Darwin.dup(STDERR_FILENO)
        Darwin.dup2(fd, STDERR_FILENO)
        Darwin.close(fd)
        body()
        Darwin.dup2(saved, STDERR_FILENO)
        Darwin.close(saved)
        defer { try? FileManager.default.removeItem(at: file) }
        return (try? String(contentsOf: file, encoding: .utf8)) ?? ""
    }

    /// #1: a stored model id this build does not know.
    private func unknownModel(_ c: Checks) {
        print("\nRun.resolveModel — a stored model this build does not know")
        let recommended = ModelRegistry.recommended()
        let stored = try? Run.resolveModel("parakeet-tdt-0.6b-v4", typed: false)
        c.expect([stored?.model.id, stored?.unknown], [recommended?.id, "parakeet-tdt-0.6b-v4"],
                 "from the settings: no exit, the recommended model, and the stored id for the menu")
        var exit: Int32?
        do { _ = try Run.resolveModel("parakeet-tdt-0.6b-v4", typed: true) } catch let code as ExitCode {
            exit = code.rawValue
        } catch {}
        c.expect(exit, 1, "typed just now with --model, it is still a mistake worth stopping for")
        c.expect([(try? Run.resolveModel("whisper-small.en", typed: false))?.unknown ?? "nil",
                  (try? Run.resolveModel(nil, typed: false))?.model.id ?? "nil"], ["nil", recommended?.id ?? "?"],
                 "a known one, or none, raises nothing")
        guard let recommended else { return }
        let raised: [String] = MainActor.assumeIsolated {
            let health = Health(alert: { _ in }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
            Run.reportUnknownModel(nil, using: recommended, to: health)
            Run.reportUnknownModel("parakeet-tdt-0.6b-v4", using: recommended, to: health)
            return health.problems.map { "\($0.id) \($0.detail?.contains("parakeet-tdt-0.6b-v4") == true)" }
        }
        c.expect(raised, ["\(Health.modelUnknownID) true"], "and the problem is raised, naming the stored id")
    }

    /// #4: the agent's logs, trimmed at launch past 2 MB.
    private func logTrim(_ c: Checks) throws {
        print("\nLoginItem.trimLogs")
        let fm = FileManager.default
        let folder = scratch("logs")
        defer { try? fm.removeItem(at: folder) }
        let err = folder.appendingPathComponent("holdfn.err.log")
        let out = folder.appendingPathComponent("holdfn.out.log")
        let parrot = folder.appendingPathComponent("parrot.err.log")
        try put(err, String(repeating: "a", count: LoginItem.logCap + 100_000))
        try put(out, String(repeating: "o", count: 100))
        try put(parrot, String(repeating: "p", count: 3_000_000))
        // Held open to append, as launchd holds the agent's.
        let fd = Darwin.open(err.path, O_WRONLY | O_APPEND)
        let trimmed = LoginItem.trimLogs(in: folder)
        _ = "after\n".withCString { Darwin.write(fd, $0, 6) }
        Darwin.close(fd)
        func size(_ url: URL) -> Int { (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int) ?? -1 }
        let older = folder.appendingPathComponent("holdfn.err.log.1")
        c.expect(trimmed, ["holdfn.err.log"], "only a log past 2 MB")
        c.expect(size(older), LoginItem.logCap + 100_000, "kept whole as holdfn.err.log.1")
        c.expect(try String(contentsOf: err, encoding: .utf8), "after\n",
                 "emptied in place: the open file goes on from its start, with no hole")
        c.expect([size(out), size(parrot)], [100, 3_000_000], "one under the cap, and parrot's old log, untouched")
        try put(err, String(repeating: "b", count: LoginItem.logCap + 1))
        LoginItem.trimLogs(in: folder)
        c.expect([String(try String(contentsOf: older, encoding: .utf8).prefix(1)), "\(size(err))"], ["b", "0"],
                 "the next time, the older copy is the newer log: one copy only")
        c.expect(try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("holdfn.err") }.sorted(),
                 ["holdfn.err.log", "holdfn.err.log.1"], "and nothing else beside it")
        let plan = Uninstall.plan(home: folder, uid: 501, modelFolders: [])
        c.expect(plan.paths.contains(folder.path + "/Library/Logs/holdfn.err.log.1"), true, "Uninstall takes the copy too")
    }

    /// #4: a broken settings file is warned about once per edit.
    private func configWarnedOnce(_ c: Checks) throws {
        print("\nConfig.load — a broken file, warned about once per edit")
        try withScratchConfig("warn") { _ in
            try put(Config.path, "{\"hotkey\": \u{201C}fn\u{201D}}")
            func warnings(_ reads: Int) -> Int {
                stderrText { for _ in 0..<reads { _ = Config.load() } }.components(separatedBy: "is not valid JSON").count - 1
            }
            c.expect(warnings(9), 1, "nine reads, as a minute and eight key-downs make: one warning")
            c.expect(warnings(3), 0, "and none on the reads after it")
            try put(Config.path, "{\"hotkey\": \u{201C}right-option\u{201D}}")
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: Config.path.path)
            c.expect(warnings(3), 1, "edited and still broken: warned again, once")
        }
    }

    /// #12: three set-aside copies of a file that did not read, the newest.
    private func badCopiesCapped(_ c: Checks) throws {
        print("\nConfig.pruneBadCopies")
        try withScratchConfig("bad") { folder in
            let fm = FileManager.default
            let old = (1...4).map { "config.json.bad-2020-01-0\($0)-000000" }
            for (i, name) in old.enumerated() { try put(folder.appendingPathComponent(name), "{broken \(i)") }
            try put(Config.path, "{broken now")
            c.expect(Config.isUnreadable, true, "a fifth broken edit")
            let kept = try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix("config.json.bad-") }.sorted()
            c.expect([kept.count, kept.first == old[2] ? 1 : 0, kept.contains(old[0]) ? 1 : 0], [3, 1, 0],
                     "three copies kept, the newest, this one among them: ten broken edits no longer leave ten")
            c.expect(try String(contentsOf: Config.path, encoding: .utf8), "{broken now", "the file itself as it was")
        }
    }

    /// #13: a downloaded-models.json that does not read is set aside and
    /// rebuilt from the models on disk.
    private func unreadableModelRecord(_ c: Checks) throws {
        print("\nDownloadedModels — a record that does not read")
        let fm = FileManager.default
        let home = scratch("record")
        defer { try? fm.removeItem(at: home) }
        let record = DownloadedModels.url(home: home)
        let support = home.appendingPathComponent("Library/Application Support")
        try put(support.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3/parakeet_vocab.json"), "{}")
        try put(support.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v2/parakeet_vocab.json"), "{}")
        try put(ModelStore.whisperBase(home: home)
            .appendingPathComponent("models/argmaxinc/whisperkit-coreml/openai_whisper-base.en/config.json"), "{}")
        for day in 1...3 { try put(support.appendingPathComponent("HoldFn/downloaded-models.json.bad-2020-01-0\(day)-000000"), "[") }
        try put(record, "[\"parakeet-tdt-0.6b\", \"whis")
        // No settings file: the model in use is the recommended one, Parakeet v3.
        withScratchConfig("record") { _ in
            c.expect(DownloadedModels.read(at: record), ["parakeet-tdt-0.6b", "whisper-base.en"],
                     "read, not taken for none: rebuilt from HoldFn's folder and, in FluidAudio's, the model in use")
        }
        c.expect(DownloadedModels.read(at: record).contains("parakeet-tdt-0.6b-v2"), false,
                 "not every registry model in that shared folder: Parakeet v2 there may be another app's")
        let written = (try? JSONDecoder().decode([String].self, from: Data(contentsOf: record))) ?? []
        c.expect(written, ["parakeet-tdt-0.6b", "whisper-base.en"], "and written back, so the next read finds it")
        let aside = try fm.contentsOfDirectory(atPath: record.deletingLastPathComponent().path)
            .filter { $0.hasPrefix("downloaded-models.json.bad-") }.sorted()
        c.expect([aside.count, aside.contains("downloaded-models.json.bad-2020-01-01-000000") ? 1 : 0], [3, 0],
                 "the bad one set aside, three copies at most")
        c.expect(Uninstall.modelFolders(home: home, downloaded: DownloadedModels.read(at: record)).ours
                    .contains("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3"), true,
                 "so Uninstall still takes the Parakeet model for HoldFn's")
    }

    /// #5: the model in use, on disk from before HoldFn kept a record,
    /// recorded once at launch.
    private func modelRecordedOnce(_ c: Checks) throws {
        print("\nRun.recordModelOnce")
        guard let parakeet = ModelRegistry.find("parakeet-tdt-0.6b"), let base = ModelRegistry.find("whisper-base.en")
        else { return c.expect(false, true, "the registry's models") }
        let fm = FileManager.default
        let home = scratch("backfill")
        defer { try? fm.removeItem(at: home) }
        let record = DownloadedModels.url(home: home)
        let weights = home.appendingPathComponent("Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3")
        try sparseFile(weights.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin"), bytes: 100_000_000)
        c.expect(DownloadedModels.backfill(parakeet, home: home), false, "a download stopped part way is not recorded")
        try sparseFile(weights.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin"), bytes: UInt64(parakeet.sizeMB) * 1_000_000)

        // Whether HoldFn ran here before: its heartbeat, its settings, or Sparkle's last check.
        let heartbeat = home.appendingPathComponent("marks/heartbeat.json"), config = home.appendingPathComponent("marks/config.json")
        let before = { Run.ranBefore(files: [heartbeat, config], lastCheck: nil) }
        c.expect([before(), Run.ranBefore(files: [heartbeat, config], lastCheck: Date())], [false, true],
                 "a fresh install has run nowhere; Sparkle's last check says it has")
        try put(heartbeat, "{}")
        let beat = before()
        try FileManager.default.removeItem(at: heartbeat)
        try put(config, "{}")
        c.expect([beat, before()], [true, true], "and so do a heartbeat and a settings file")

        withScratchConfig("fresh") { _ in
            Run.recordModelOnce(parakeet, home: home, ranBefore: false)
            c.expect([DownloadedModels.read(at: record).sorted(), [Config.bool(Run.modelRecordedKey) == true ? "noted" : "not"]],
                     [[], ["noted"]],
                     "a fresh install with another app's whole Parakeet in FluidAudio's folder: nothing recorded, noted as done")
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect(DownloadedModels.read(at: record).isEmpty, true, "and the next launch does not take it either")
        }
        withScratchConfig("backfill") { _ in
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect([DownloadedModels.read(at: record).sorted(), [Config.bool(Run.modelRecordedKey) == true ? "noted" : "not"]],
                     [["parakeet-tdt-0.6b"], ["noted"]],
                     "an upgrade from before 1.2.18, whole and never recorded: recorded as HoldFn's, and noted as done")
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect(DownloadedModels.read(at: record).sorted(), ["parakeet-tdt-0.6b"], "a second launch changes nothing")
            DownloadedModels.remove(parakeet.id, at: record)
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect(DownloadedModels.read(at: record).isEmpty, true,
                     "once: a copy in the shared folder is not taken for HoldFn's at every launch")
        }
        c.expect([DownloadedModels.backfill(parakeet, home: home), DownloadedModels.backfill(parakeet, home: home)], [true, false],
                 "and recording it again is idempotent")

        // Whisper's, still in ~/Documents from before 1.2.18: recorded, so the move takes it.
        guard let old = base.hubFolders(base: ModelStore.legacyWhisperBase(home: home)) else { return }
        try sparseFile(old.weights.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin"),
                       bytes: UInt64(base.sizeMB) * 1_000_000)
        withScratchConfig("fresh-whisper") { _ in Run.recordModelOnce(base, home: home, ranBefore: false) }
        c.expect(ModelMove(home: home).run(), [:],
                 "another WhisperKit app's, there at a fresh install: unrecorded, the move out of ~/Documents leaves it")
        c.expect(DownloadedModels.backfill(base, home: home), true, "Whisper's whole in ~/Documents: recorded")
        c.expect(ModelMove(home: home).run(), [base.id: .moved], "and the move takes it into HoldFn's folder")
    }

    /// #6: open at login, for an app that moved.
    private func loginItemRepair(_ c: Checks) throws {
        print("\nLoginItem.repair")
        let fm = FileManager.default
        let folder = scratch("login")
        defer { try? fm.removeItem(at: folder) }
        let url = folder.appendingPathComponent("com.holdfn.HoldFn.plist")
        let old = "/Users/someone/Downloads/HoldFn.app/Contents/MacOS/HoldFn"
        let exe = "/Applications/HoldFn.app/Contents/MacOS/HoldFn"
        c.expect(LoginItem.repair(at: url, executable: exe, installed: true), .fine, "no plist: nothing to do")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let written = try PropertyListSerialization.data(
            fromPropertyList: LoginItem.plist(executable: old, outLog: "/logs/o", errLog: "/logs/e"), format: .xml, options: 0)
        try written.write(to: url)
        c.expect(LoginItem.repair(at: url, executable: "/Volumes/HoldFn/HoldFn.app/Contents/MacOS/HoldFn", installed: false),
                 .elsewhere(old), "from its disk image or translocated: left alone")
        c.expect(try Data(contentsOf: url) == written, true, "byte for byte")
        c.expect(LoginItem.repair(at: url, executable: exe, installed: true), .repaired(from: old),
                 "moved to Applications: pointed at this copy")
        let plist = (try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)) as? [String: Any]
        c.expect([plist?["ProgramArguments"] as? [String] ?? [], [plist?["StandardErrorPath"] as? String ?? ""],
                  [plist?["Label"] as? String ?? ""]], [[exe, "run", "--skip-doctor"], ["/logs/e"], [LoginItem.label]],
                 "the executable only; its other settings kept")
        c.expect(LoginItem.repair(at: url, executable: exe, installed: true), .fine, "the next launch finds it right")

        // Copies that are there: HoldFn's executable stood in for by an empty one.
        func copy(_ path: String) throws -> String {
            let file = folder.appendingPathComponent(path)
            try put(file, "")
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            return file.path
        }
        func agent(naming named: String) throws -> Data {
            let data = try PropertyListSerialization.data(
                fromPropertyList: LoginItem.plist(executable: named, outLog: "/logs/o", errLog: "/logs/e"), format: .xml, options: 0)
            try data.write(to: url)
            return data
        }
        let other = try copy("Applications/HoldFn.app/Contents/MacOS/HoldFn")
        let this = try copy("Downloads/HoldFn.app/Contents/MacOS/HoldFn")
        let second = try agent(naming: other)
        c.expect(LoginItem.repair(at: url, executable: this, installed: true), .elsewhere(other),
                 "a second copy run from elsewhere, the one login opens still there: not taken over")
        c.expect(try Data(contentsOf: url) == second, true, "its plist byte for byte")
        let caseOnly = try agent(naming: folder.appendingPathComponent("Applications/holdfn.app/Contents/MacOS/HoldFn").path)
        if (try? folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?.volumeSupportsCaseSensitiveNames == false {
            c.expect(LoginItem.repair(at: url, executable: other, installed: true), .fine,
                     "holdfn.app for HoldFn.app on a volume that ignores case: this copy, left alone")
            c.expect(try Data(contentsOf: url) == caseOnly, true, "byte for byte")
        } else {
            print("  (the case-only check needs a case-insensitive volume; this one is not)")
        }
        let notes: [String?] = MainActor.assumeIsolated {
            defer { LoginItem.atLaunch = .fine }
            LoginItem.atLaunch = .repaired(from: old)
            let repaired = LoginItem.startupNote
            LoginItem.atLaunch = .fine
            return [repaired.map { $0.contains(old) ? "names the old place" : $0 }, LoginItem.startupNote]
        }
        c.expect(notes, ["names the old place", nil], "Settings can say so; nothing when it was right")

        // holdfn#81: the loaded job reloaded from the repaired plist.
        func reload(agent: String?, statuses: [Int32]) -> (ran: [[String]], paused: Int) {
            var left = statuses
            var paused = 0
            let ran = LoginItem.reload(at: url, agent: agent, uid: 501, pause: { paused += 1 }) { _ in
                left.isEmpty ? 0 : left.removeFirst()
            }
            return (ran, paused)
        }
        let idle = "gui/501/com.holdfn.HoldFn = {\n\tstate = not running\n\tprogram = \(old)\n}"
        let boot = [["bootout", "gui/501/com.holdfn.HoldFn"], ["bootstrap", "gui/501", url.path]]
        let fine = reload(agent: idle, statuses: [0, 0])
        c.expect(fine.ran, boot, "loaded and idle: booted out, then bootstrapped from the repaired plist")
        c.expect(fine.paused, 0, "no pause when the bootstrap took")
        let retried = reload(agent: idle, statuses: [0, 5, 0])
        c.expect(retried.ran, boot + [boot[1]], "a bootstrap that failed (bootout still under way): once more")
        c.expect(retried.paused, 1, "after a pause")
        c.expect(reload(agent: nil, statuses: []).ran, [], "not loaded: nothing to reload, the next login loads the plist")
        c.expect(reload(agent: idle.replacingOccurrences(of: "state = not running", with: "pid = 777"), statuses: []).ran, [],
                 "the job runs a process: never booted out from here")
    }

    /// holdfn#83: only a first install offers Open at login.
    private func reinstallLogin(_ c: Checks) {
        print("\nOnboardingWindowController.offersLogin")
        let offers = [(false, false), (true, false), (true, true)].map {
            OnboardingWindowController.offersLogin(installedBefore: $0.0, begun: $0.1)
        }
        c.expect(offers, [true, false, true],
                 "a first install offers it; a reinstall or a download after Uninstall never does; "
                    + "a first install's welcome left and reopened still does")
    }

    /// #7: an install that works is onboarded, whether or not it saw the window.
    private func onboardedAtLaunch(_ c: Checks) {
        print("\nRun.noteOnboarded")
        withScratchConfig("onboarded") { _ in
            let seen: [String] = MainActor.assumeIsolated {
                func now() -> String { Config.bool("onboarded").map { "\($0)" } ?? "unset" }
                var seen: [String] = []
                Run.noteOnboarded(allGranted: false)
                seen.append(now())
                try? Config.set("onboarding_step", to: OnboardingView.Step.accessibility.rawValue)
                Run.noteOnboarded(allGranted: true)
                seen.append(now())
                try? Config.remove("onboarding_step")
                Run.noteOnboarded(allGranted: true)
                seen.append(now())
                return seen
            }
            c.expect(seen, ["unset", "unset", "true"],
                     "a permission missing, or the window left part way: not yet; everything granted: onboarded")
            c.expect(MainActor.assumeIsolated { OnboardingWindowController.isNeeded }, false,
                     "so a permission taken away later does not bring the whole window back")
        }
    }

    /// #10: setting the clock back buys no trial.
    private func trialClockBack(_ c: Checks) {
        print("\nTrial — the clock set back")
        let day: TimeInterval = 86_400
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        c.expect(Entitlement.resolve(record: nil, trialStarted: start, now: start - 35 * day), .trial(daysLeft: 30),
                 "set back before the trial began: thirty days, not sixty-five")
        let folder = scratch("trial")
        defer { try? FileManager.default.removeItem(at: folder) }
        let mark = folder.appendingPathComponent("trial-seen")
        // A run of HoldFn, on a continuous clock the steps move by hand.
        var run = Trial.Launch()
        Trial.observe(now: start + 20 * day, at: mark, continuous: 0, launch: run)
        Trial.observe(now: start + 10 * day, at: mark, continuous: 60, launch: run)
        Trial.observe(now: start + 20 * day + 1_800, at: mark, continuous: 1_800, launch: run)
        c.expect(Trial.seen(at: mark), start + 20 * day, "the mark only moves forward, an hour at a time")
        let seen = Trial.seen(at: mark)
        func left(_ now: Date) -> Entitlement {
            Entitlement.resolve(record: nil, trialStarted: Trial.counted(from: start, seen: seen, now: now), now: now)
        }
        c.expect([left(start + 10 * day), left(start + 25 * day), left(start - 60 * day)],
                 [.trial(daysLeft: 10), .trial(daysLeft: 5), .trial(daysLeft: 10)],
                 "set back ten days on day twenty: ten left, not twenty; forward again, counted as ever")
        c.expect(Trial.counted(from: start, seen: nil, now: start - day), start, "no mark yet: the start as stored")

        // Day five: the clock set 45 days ahead for a minute while HoldFn runs, then put right.
        try? FileManager.default.removeItem(at: mark)
        run = Trial.Launch()
        let five = start + 5 * day
        func trial(_ now: Date) -> Entitlement {
            Entitlement.resolve(record: nil, trialStarted: Trial.counted(from: start, seen: Trial.seen(at: mark), now: now), now: now)
        }
        Trial.observe(now: five, at: mark, continuous: 1_000, launch: run)
        Trial.observe(now: five + 45 * day, at: mark, continuous: 1_060, launch: run)
        Trial.observe(now: five + 120, at: mark, continuous: 1_120, launch: run)
        c.expect(Trial.seen(at: mark), five, "the clock 45 days ahead for a minute, then back: the mark where it was")
        c.expect(trial(five + 120), .trial(daysLeft: 25), "and 25 days left, as before it (before this fix: none)")
        Trial.observe(now: five + 45 * day, at: mark, continuous: 1_000 + 7_200, launch: run)
        c.expect(Trial.seen(at: mark), five + 7_200 + Trial.drift,
                 "ahead for two hours: the mark follows the time truly gone by, not the clock")
        c.expect(trial(five + 7_200 - 10 * day), .trial(daysLeft: 25), "and set back ten days after: still 25, not 35")
        Trial.observe(now: five + 9 * day, at: mark, continuous: 1_000 + 9 * day, launch: run)
        c.expect(trial(five + 9 * day), .trial(daysLeft: 16), "nine days on in the same run, counted as ever")
    }

    /// #14: parrot's vocabulary, stranded beside HoldFn's folder.
    private func parrotVocabulary(_ c: Checks) throws {
        print("\nRebrand.mergeVocabulary")
        let fm = FileManager.default
        let home = scratch("parrot")
        defer { try? fm.removeItem(at: home) }
        let theirs = home.appendingPathComponent("Library/Application Support/parrot/vocabulary.txt")
        let older = home.appendingPathComponent(".config/parrot/vocabulary.txt")
        let ours = home.appendingPathComponent("Library/Application Support/HoldFn/vocabulary.txt")
        c.expect(Rebrand.mergeVocabulary(home: home), nil, "no parrot vocabulary: nothing to do")
        try put(theirs, "# parrot's\nKubernetes\nWeidhaus: vidhouse, weid house\nholdfn\nKubernetes\n")
        // An older parrot's, in UTF-16, as some editors save.
        try fm.createDirectory(at: older.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "Polar: polar sh\n".data(using: .utf16)?.write(to: older)
        try put(ours, "HoldFn\nweidhaus")
        let before = [try Data(contentsOf: theirs), try Data(contentsOf: older)]
        c.expect(Rebrand.mergeVocabulary(home: home), 2, "two terms HoldFn's file lacks")
        c.expect(try String(contentsOf: ours, encoding: .utf8), "HoldFn\nweidhaus\nKubernetes\nPolar: polar sh\n",
                 "added at its end, each once, aliases kept; a term it has, in any case, not again")
        c.expect([try Data(contentsOf: theirs), try Data(contentsOf: older)] == before, true, "parrot's files as they were")
        c.expect(Rebrand.mergeVocabulary(home: home), 0, "again: nothing more to add")
        try fm.removeItem(at: ours)
        c.expect(Rebrand.mergeVocabulary(home: home), 4, "no vocabulary of HoldFn's yet: one is made")
        c.expect(fm.fileExists(atPath: ours.path), true, "where the pane edits it")
        // Mac Roman's "Mül", which nothing here reads as anything.
        try Data([0x4D, 0x9F, 0x6C]).write(to: ours)
        c.expect([Rebrand.mergeVocabulary(home: home).map { "\($0)" } ?? "nil", "\(try Data(contentsOf: ours).count)"],
                 ["nil", "3"], "HoldFn's does not read: left alone, to try again")

        print("\nUninstall.plan — parrot's leftovers")
        var plan = Uninstall.plan(home: home, uid: 501, modelFolders: [], otherModels: ["Elsewhere/model"])
        let parrot = [".config/parrot", "Library/Application Support/parrot"].map { home.path + "/" + $0 }
        c.expect([parrot.allSatisfy(plan.paths.contains), plan.items.last?.optIn ?? false], [false, true],
                 "a row of their own, unticked: never removed unless asked")
        c.expect(Uninstall.present(plan, fileManager: fm).last.map { [$0.title, "\($0.optIn)"] } ?? [],
                 [Uninstall.parrotTitle, "true"], "shown, with their size, to tick")
        plan.ticked = [Uninstall.parrotTitle]
        c.expect([parrot.allSatisfy(plan.paths.contains), plan.paths.contains(home.path + "/Elsewhere/model")], [true, false],
                 "ticked alone, they go, and the other models' row stays unticked")
        c.expect(Uninstall.removeFiles(plan, fileManager: fm), [], "carried out in the scratch home")
        c.expect([fm.fileExists(atPath: theirs.path), fm.fileExists(atPath: older.path)], [false, false], "parrot's folders gone")
        plan.optedIn = true
        c.expect(plan.ticked, [Uninstall.otherModelsTitle, Uninstall.parrotTitle], "and optedIn still ticks every opt-in row")
    }

    /// #15: with oMLX down, the preview backs off within a take.
    private func previewBackoff(_ c: Checks) {
        print("\nStreamingPreview — passes that fail")
        c.expect([0, 1, 2, 4, 9].map { StreamingPreview.pause(afterFailures: $0) },
                 [.milliseconds(600), .milliseconds(1_200), .milliseconds(2_400), .milliseconds(9_600), .seconds(10)],
                 "0.6 s apart, twice as long after each failure in a row, ten seconds at most")
        final class Refused: Transcriber {
            let modelID = "omlx:down"
            let calls = Mutex(0)
            /// What the take has captured so far, in samples.
            let captured = Mutex(0)
            func warmUp() async throws {}
            func transcribe(_ audio: [Float]) async throws -> String {
                calls.withLock { $0 += 1 }
                throw URLError(.cannotConnectToHost)
            }
        }
        let server = Refused()
        let preview = StreamingPreview()
        _ = stderrText {
            preview.start(
                snapshot: { [Float](repeating: 0.3, count: server.captured.withLock { $0 += 16_000; return $0 }) },
                transcriber: server, onText: { _ in })
            Thread.sleep(forTimeInterval: 3.3)
            preview.stop()
        }
        c.expect(server.calls.withLock { $0 }, 2,
                 "a server that refuses, over a 3.3 s take: asked twice, not five times")
    }

    /// #16: a crash while a Bluetooth headset is the borrowed default
    /// input, put right at the next launch. The hardware is stood in for.
    private func borrowedInput(_ c: Checks) {
        print("\nBorrowedInput.restoreAfterCrash")
        let folder = scratch("borrow")
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("borrowed-input.json")
        var current: String? = "airpods"
        var set: [String] = []
        var present: Set<String> = ["builtin", "airpods", "usb"]
        var recordWhileAsked: [Bool] = []
        let devices = BorrowedInput.Devices(defaultUID: {
            recordWhileAsked.append(FileManager.default.fileExists(atPath: url.path))
            return current
        }, setDefault: { uid in
            recordWhileAsked.append(FileManager.default.fileExists(atPath: url.path))
            guard present.contains(uid) else { return false }
            set.append(uid)
            current = uid
            return true
        })
        func restore() -> String { BorrowedInput.restoreAfterCrash(at: url, devices: devices) ?? "nil" }
        c.expect([restore(), "\(set)"], ["nil", "[]"], "no record, a clean last run: nothing touched")
        // As the borrow begins.
        BorrowedInput(restore: "builtin", set: "airpods").write(to: url)
        let said = restore()
        c.expect([said.contains("put back on builtin") ? "put back" : said, "\(set)", current ?? "nil"],
                 ["put back", "[\"builtin\"]", "builtin"], "the input recorded at the borrow is the default again")
        c.expect(FileManager.default.fileExists(atPath: url.path), false, "and the record is gone")
        c.expect(recordWhileAsked, [false, false],
                 "gone before the hardware is asked: a crash setting the default does not come back at every launch")
        BorrowedInput(restore: "builtin", set: "airpods").write(to: url)
        current = "usb"
        _ = restore()
        c.expect([current ?? "nil", "\(set.count)"], ["usb", "1"], "the default changed since by someone else: left as it is")
        BorrowedInput(restore: "usb", set: "airpods").write(to: url)
        current = "airpods"
        present.remove("usb")
        _ = restore()
        c.expect([current ?? "nil", "\(set.count)", "\(FileManager.default.fileExists(atPath: url.path))"],
                 ["airpods", "1", "false"], "the recorded input not here: no guess at another, and the record goes")
        try? Data("{".utf8).write(to: url)
        _ = restore()
        c.expect(["\(set.count)", "\(FileManager.default.fileExists(atPath: url.path))"], ["1", "false"],
                 "a record that does not read: nothing set, and it goes")
    }
}
