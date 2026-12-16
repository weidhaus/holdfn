import Foundation
import Synchronization

/// Round 10's fixes. Every file is in a scratch folder; the person's
/// settings, models and Meetfacts' folder are never read or touched.
extension SelfTest {
    func r10(_ c: Checks) throws {
        standInRetry(c)
        offlineChoiceKept(c)
        failedSwapClears(c)
        latestPickWins(c)
        standInKept(c)
        try standInNotRecorded(c)
        meetfactsPinned(c)
        refusalsLogged(c)
        deadCopiesSwept(c)
        lowSpaceCopy(c)
        partialDownload(c)
        keychainScope(c)
        print("\nAboutPane.installNote")
        c.expect([AboutPane.installNote.contains("idle"), AboutPane.installNote.contains("restarts")], [true, false],
                 "About › Updates says an update installs while the Mac is idle, as it has since 1.2.24")
    }

    /// holdfn#82: a profiled build keeps its items in the data-protection keychain.
    private func keychainScope(_ c: Checks) {
        print("\nKeychain, Install.entitlements, Install.profileProblem")
        let item: [String: Any] = [kSecAttrService as String: "x"]
        c.expect([Keychain.scoped(item, modern: false)[kSecUseDataProtectionKeychain as String] == nil,
                  Keychain.scoped(item, modern: true)[kSecUseDataProtectionKeychain as String] as? Bool == true],
                 [true, true], "a build without the profile keeps to the login keychain; one with it, the data-protection one")
        c.expect([Keychain.combined(errSecItemNotFound, errSecSuccess), Keychain.combined(errSecItemNotFound, errSecItemNotFound),
                  Keychain.combined(errSecInteractionNotAllowed, errSecItemNotFound)],
                 [errSecSuccess, errSecItemNotFound, errSecInteractionNotAllowed],
                 "a delete takes it from either keychain; nothing in both is not found; a refusal is said")
        c.expect([Keychain.mayPrompt(team: "5SB3S8ESR3"), Keychain.mayPrompt(team: nil), Keychain.mayPrompt(team: "ABCDE12345")],
                 [true, false, false], "only a build signed by our team may ask for the keychain password; an ad-hoc build never does")
        let plain = Install.entitlements(profiled: false), profiled = Install.entitlements(profiled: true)
        c.expect([plain["com.apple.security.device.audio-input"] as? Bool, profiled["com.apple.security.device.audio-input"] as? Bool],
                 [true, true], "the mic entitlement, with or without a profile")
        c.expect([plain.count == 1, profiled["com.apple.application-identifier"] as? String == "5SB3S8ESR3.com.holdfn.HoldFn",
                  profiled["keychain-access-groups"] as? [String] == ["5SB3S8ESR3.com.holdfn.HoldFn"]],
                 [true, true, true], "with a profile: the app id and its keychain access group, nothing more")
        let now = Date()
        let good: [String: Any] = [
            "TeamIdentifier": ["5SB3S8ESR3"], "ProvisionsAllDevices": true, "ExpirationDate": now.addingTimeInterval(86_400),
            "Entitlements": ["com.apple.application-identifier": "5SB3S8ESR3.com.holdfn.HoldFn",
                             "keychain-access-groups": ["5SB3S8ESR3.*"]],
        ]
        func with(_ key: String, _ value: Any) -> [String: Any] { good.merging([key: value]) { $1 } }
        let problems = [
            Install.profileProblem(good, now: now),
            Install.profileProblem(with("TeamIdentifier", ["XXXXXXXXXX"]), now: now),
            Install.profileProblem(with("Entitlements", ["com.apple.application-identifier": "5SB3S8ESR3.com.meetfacts.Meetfacts",
                                                         "keychain-access-groups": ["5SB3S8ESR3.*"]]), now: now),
            Install.profileProblem(with("ProvisionsAllDevices", false), now: now),
            Install.profileProblem(with("ExpirationDate", now.addingTimeInterval(-1)), now: now),
            Install.profileProblem(with("Entitlements", ["com.apple.application-identifier": "5SB3S8ESR3.com.holdfn.HoldFn"]), now: now),
        ].map { $0 == nil ? "ok" : "refused" }
        c.expect(problems, ["ok", "refused", "refused", "refused", "refused", "refused"],
                 "a Developer ID profile for HoldFn, in date, granting the group; another team's, Meetfacts', "
                    + "a development one, an expired one or one without the group stops the build")
    }

    /// holdfn#80: a folder left by a download that stopped is not a model on this Mac.
    private func partialDownload(_ c: Checks) {
        print("\nModelPane.onDisk")
        guard let model = ModelRegistry.find("whisper-small.en") else { return c.expect(false, true, "whisper-small.en is listed") }
        let seen: [ModelPane.OnDisk] = MainActor.assumeIsolated {
            @MainActor func on(_ state: ModelPane.RowState, folder: Bool, whole: Bool) -> ModelPane.OnDisk {
                ModelPane.onDisk(model, state, downloaded: { _ in folder }, whole: { _ in whole })
            }
            return [on(.idle, folder: false, whole: false), on(.idle, folder: true, whole: true),
                    on(.idle, folder: true, whole: false), on(.failed, folder: true, whole: false),
                    on(.loading(downloading: true), folder: true, whole: false), on(.inUse, folder: true, whole: false)]
        }
        c.expect(seen, [.none, .whole, .partial, .partial, .whole, .whole],
                 "no folder: not downloaded; all of it: on this Mac; part of it, idle or failed: download incomplete; "
                    + "loading or in use: its own state says")
        c.expect(ModelPane.OnDisk.partial.note, "download incomplete", "and the row says so")
    }

    /// A Meetfacts receipt naming `revision` and recording `files` by size,
    /// as its import writes one; by default the revision HoldFn was tested
    /// with, and the test copies' two-byte vocabulary.
    func meetfactsReceipt(
        revision: String? = ParakeetTranscriber.testedRevision(.v3), files: [String: Int] = ["parakeet_vocab.json": 2]
    ) -> Data {
        let receipt: [String: Any] = [
            "model": "parakeet-v3", "revision": revision ?? NSNull(), "importedAt": "2026-11-10T00:00:00Z",
            "files": files.map { ["path": $0.key, "size": $0.value, "sha256": String(repeating: "0", count: 64)] },
        ]
        return (try? JSONSerialization.data(withJSONObject: receipt)) ?? Data()
    }

    private func r10Scratch(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r10-\(name)-\(UUID().uuidString)").standardized
    }

    /// The settings file pointed at a scratch one for `body`.
    private func r10Config(_ name: String, _ body: (URL) throws -> Void) rethrows {
        let folder = r10Scratch(name)
        setenv("HOLDFN_CONFIG", folder.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? FileManager.default.removeItem(at: folder)
        }
        try body(folder)
    }

    /// #1: back online, the stand-in for a model this build lacks loads
    /// again, and the settings still name the model they named.
    private func standInRetry(_ c: Checks) {
        print("\nMenuBarController.choose(persist:) — the retry once back online")
        r10Config("retry") { _ in
            guard let standIn = ModelRegistry.find("parakeet-tdt-0.6b") else { return c.expect(false, true, "the registry's models") }
            try? Config.set("model", to: "parakeet-tdt-0.6b-v4")
            let (loads, stored, rows, chosen): ([String], String?, [Int], String?) = MainActor.assumeIsolated {
                let menu = MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: standIn.id),
                    statusBar: nil, storedLicence: { (nil, nil) })
                let health = Health(alert: { _ in }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
                Run.reportUnknownModel("parakeet-tdt-0.6b-v4", using: standIn, to: health)
                var loads: [String] = []
                menu.onModelChange = { loads.append($0.id) }
                // The first load, offline: nothing in use, the stand-in failed.
                menu.setModel(standIn.id, failure: "this Mac is offline")
                Run.downloadAgain(menu, isDownloaded: { _ in false })
                let stored = Config.string("model")
                menu.setModel(standIn.id)
                Run.clearUnknownModel(from: health)
                let after = health.problems.count
                menu.choose(modelID: "parakeet-tdt-0.6b-v2")
                menu.setModel("parakeet-tdt-0.6b-v2")
                Run.clearUnknownModel(from: health)
                return (loads, stored, [after, health.problems.count], Config.string("model"))
            }
            c.expect(loads, [standIn.id, "parakeet-tdt-0.6b-v2"], "the stand-in loads again, then the one chosen")
            c.expect(stored, "parakeet-tdt-0.6b-v4", "the retry leaves the settings naming the model this build lacks")
            c.expect(rows[0], 1, "so the menu's row for it stays once the stand-in loads")
            c.expect([chosen, "\(rows[1])"], ["parakeet-tdt-0.6b-v2", "0"], "a model the person chooses is still saved, and the row goes")
        }
    }

    /// Review #1: a model chosen while offline, which failed too, is the one
    /// downloaded once back online, and the settings name it again.
    private func offlineChoiceKept(_ c: Checks) {
        print("\nRun.downloadAgain — a model chosen offline")
        r10Config("offline") { _ in
            let (loads, stored): ([String], [String?]) = MainActor.assumeIsolated {
                let menu = MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                    statusBar: nil, storedLicence: { (nil, nil) })
                var loads: [String] = []
                menu.onModelChange = { loads.append($0.id) }
                // A fresh install, offline: Parakeet fails, then Whisper Small, chosen, fails too.
                menu.setModel("parakeet-tdt-0.6b", failure: "this Mac is offline")
                menu.choose(modelID: "whisper-small.en")
                menu.setModel("parakeet-tdt-0.6b", failure: "this Mac is offline")
                let reverted = Config.string("model")
                Run.downloadAgain(menu, isDownloaded: { _ in false })
                return (loads, [reverted, Config.string("model")])
            }
            c.expect(loads, ["whisper-small.en", "whisper-small.en"], "back online, the model chosen offline downloads")
            c.expect(stored, ["parakeet-tdt-0.6b", "whisper-small.en"], "and the settings, set back when it failed, name it again")
        }
    }

    /// Two picks while the first still loads: the first load's count is no
    /// longer the menu's, so it reports nothing (`onModelChange`), and the
    /// failure that does report names the model it is about.
    private func latestPickWins(_ c: Checks) {
        print("\nMenuBarController.modelLoad — the latest pick wins")
        r10Config("latest") { _ in
            let (stale, failed): ([Bool], String?) = MainActor.assumeIsolated {
                let menu = MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                    statusBar: nil, storedLicence: { (nil, nil) })
                var loads: [Int] = []
                menu.onModelChange = { _ in loads.append(menu.modelLoad) }
                menu.setModel("parakeet-tdt-0.6b")
                menu.choose(modelID: "whisper-small.en")
                menu.choose(modelID: "whisper-large-v3-turbo")
                // The same model again, after another: a new load, not the first one's.
                menu.choose(modelID: "whisper-small.en")
                let stale = loads.map { $0 != menu.modelLoad }
                // The large one's failure, reported once the menu already shows the small one loading.
                menu.setModel("parakeet-tdt-0.6b", failure: "this Mac is offline", attempted: "whisper-large-v3-turbo")
                return (stale, menu.model.failed)
            }
            c.expect(stale, [true, true, false], "only the latest pick's load is current, the same model picked again included")
            c.expect(failed, "whisper-large-v3-turbo", "a failure is put on the model that failed, not the one loading")
        }
    }

    /// Review #4: a swap away from the stand-in that fails, or has no room,
    /// sets the settings back to the stand-in, and the row goes with it.
    private func failedSwapClears(_ c: Checks) {
        print("\nRun.clearUnknownModel — after a failed swap away from the stand-in")
        r10Config("swap") { _ in
            try? Config.set("model", to: "parakeet-tdt-0.6b-v4")
            let (stored, rows): (String?, [Int]) = MainActor.assumeIsolated {
                let menu = MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: "parakeet-tdt-0.6b"),
                    statusBar: nil, storedLicence: { (nil, nil) })
                let health = Health(alert: { _ in }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
                guard let standIn = ModelRegistry.find("parakeet-tdt-0.6b") else { return (nil, []) }
                Run.reportUnknownModel("parakeet-tdt-0.6b-v4", using: standIn, to: health)
                menu.setModel(standIn.id)
                menu.choose(modelID: "whisper-large-v3-turbo")
                let before = health.problems.count
                // As `onModelChange` reports a load that failed, or a download with no room.
                menu.setModel(standIn.id, failure: "there is not enough free space on this Mac")
                Run.clearUnknownModel(from: health)
                return (Config.string("model"), [before, health.problems.count])
            }
            c.expect(stored, "parakeet-tdt-0.6b", "the settings are set back to the stand-in, a model this build has")
            c.expect(rows, [1, 0], "so the unknown model's row goes, not at the next launch")
        }
    }

    /// #2: the stand-in in use, chosen in the Model pane, is kept: the
    /// settings name it and the row goes, with nothing loaded again.
    private func standInKept(_ c: Checks) {
        print("\nMenuBarController.choose — the stand-in in use")
        r10Config("kept") { _ in
            guard let standIn = ModelRegistry.find("parakeet-tdt-0.6b") else { return c.expect(false, true, "the registry's models") }
            try? Config.set("model", to: "parakeet-tdt-0.6b-v4")
            let (loads, kept, offered, rows): ([String], Int, [Bool], Int) = MainActor.assumeIsolated {
                let menu = MenuBarController(
                    settings: .init(hotkey: .default, deviceUID: nil, idleSeconds: 30, alwaysOn: false, modelID: standIn.id),
                    statusBar: nil, storedLicence: { (nil, nil) })
                let health = Health(alert: { _ in }, withdraw: { _ in }, ledger: AlertLedger(url: nil))
                Run.reportUnknownModel("parakeet-tdt-0.6b-v4", using: standIn, to: health)
                var loads: [String] = [], kept = 0
                menu.onModelChange = { loads.append($0.id) }
                menu.onModelKept = {
                    kept += 1
                    Run.clearUnknownModel(from: health)
                }
                menu.setModel(standIn.id)
                let before = MenuBarController.storedModelUnknown
                menu.choose(modelID: standIn.id)
                menu.choose(modelID: standIn.id)
                return (loads, kept, [before, MenuBarController.storedModelUnknown], health.problems.count)
            }
            c.expect(offered, [true, false], "the pane offers Use on the stand-in while the settings name a model this build lacks, and not after")
            c.expect(Config.string("model"), standIn.id, "chosen, the settings name it")
            c.expect([loads.count, kept, rows], [0, 1, 0], "nothing loads again, and the menu's row goes, once")
        }
    }

    /// #4: the stand-in, or the default run while the settings do not read,
    /// is not recorded as HoldFn's download, nor the backfill noted as done.
    private func standInNotRecorded(_ c: Checks) throws {
        print("\nRun.recordModelOnce — a stand-in")
        guard let parakeet = ModelRegistry.find("parakeet-tdt-0.6b") else { return c.expect(false, true, "the registry's models") }
        let fm = FileManager.default
        let home = r10Scratch("backfill")
        defer { try? fm.removeItem(at: home) }
        let weights = home.appendingPathComponent(
            "Library/Application Support/FluidAudio/Models/parakeet-tdt-0.6b-v3/Encoder.mlmodelc/weights/weight.bin")
        try fm.createDirectory(at: weights.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: weights.path, contents: nil)
        let handle = try FileHandle(forWritingTo: weights)
        try handle.truncate(atOffset: UInt64(parakeet.sizeMB) * 1_000_000)
        try handle.close()
        let record = DownloadedModels.url(home: home)
        try r10Config("backfill") { folder in
            try? Config.set("model", to: "parakeet-tdt-0.6b-v4")
            Run.recordModelOnce(parakeet, home: home, ranBefore: true, standIn: true)
            c.expect([DownloadedModels.read(at: record).count, Config.bool(Run.modelRecordedKey) == true ? 1 : 0], [0, 0],
                     "the stand-in for a model this build lacks: not recorded, and not noted as done")
            try Data("{\"model\": \"whisper-small.en\",".utf8).write(to: folder.appendingPathComponent("config.json"))
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect(DownloadedModels.read(at: record).count, 0, "nor the default, run while the settings do not read")
            try Data("{\"model\": \"parakeet-tdt-0.6b\"}".utf8).write(to: folder.appendingPathComponent("config.json"))
            Run.recordModelOnce(parakeet, home: home, ranBefore: true)
            c.expect([DownloadedModels.read(at: record).sorted(), [Config.bool(Run.modelRecordedKey) == true ? "noted" : "not"]],
                     [[parakeet.id], ["noted"]], "the launch that reads its own model records it, once")
        }
    }

    /// A Meetfacts store with an import of v3, or v2, at the tested revision.
    private func meetfactsStore(_ root: URL, v2: Bool = false) -> (store: URL, copy: URL) {
        let fm = FileManager.default
        let store = root.appendingPathComponent("Meetfacts/Models")
        let copy = store.appendingPathComponent(v2 ? "parakeet-tdt-0.6b-v2" : "parakeet-tdt-0.6b-v3")
        for bundle in ["Preprocessor", "Encoder", "Decoder", v2 ? "JointDecision" : "JointDecisionv3"] {
            try? fm.createDirectory(at: copy.appendingPathComponent("\(bundle).mlmodelc"), withIntermediateDirectories: true)
        }
        fm.createFile(atPath: copy.appendingPathComponent("parakeet_vocab.json").path, contents: Data("{}".utf8))
        fm.createFile(atPath: copy.appendingPathComponent(ParakeetTranscriber.meetfactsReceipt).path,
                      contents: meetfactsReceipt(revision: ParakeetTranscriber.testedRevision(v2 ? .v2 : .v3)))
        return (store, copy)
    }

    /// Cross-app P2 #1: Meetfacts' copy only at the revision HoldFn was
    /// tested with, and never in the middle of Meetfacts' own swap.
    private func meetfactsPinned(_ c: Checks) {
        print("\nParakeetTranscriber.copyFromMeetfacts — the tested revision, under Meetfacts' lock")
        let fm = FileManager.default
        let tmp = r10Scratch("share")
        defer { try? fm.removeItem(at: tmp) }
        let (theirs, copy) = meetfactsStore(tmp)
        let ours = tmp.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3")
        let receipt = copy.appendingPathComponent(ParakeetTranscriber.meetfactsReceipt)
        func take(_ written: Data) -> Bool {
            try? written.write(to: receipt)
            return ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs)
        }
        c.expect([take(meetfactsReceipt(revision: nil)), take(meetfactsReceipt(revision: String(repeating: "0", count: 40))),
                  take(meetfactsReceipt(revision: ParakeetTranscriber.testedRevision(.v2))), take(Data("{\"revision\":".utf8))],
                 [false, false, false, false],
                 "not an unpinned import (revision null), another revision, v2's in v3's folder, or a receipt that does not read")
        c.expect(fm.fileExists(atPath: ours.deletingLastPathComponent().path), false, "and nothing is made on HoldFn's side")
        let linked = tmp.appendingPathComponent("Linked")
        try? fm.createSymbolicLink(at: linked, withDestinationURL: theirs)
        try? meetfactsReceipt().write(to: receipt)
        c.expect(ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: linked), false,
                 "nor from a store that is a link, which Meetfacts refuses as well")

        // Meetfacts importing: its store held exclusively, as `HeldFolder.lock` holds it.
        let held = Darwin.open(theirs.path, O_RDONLY | O_DIRECTORY)
        flock(held, LOCK_EX)
        let began = Date()
        let refused = ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs, waitingAtMost: 0.5)
        let waited = Date().timeIntervalSince(began)
        c.expect([refused, waited >= 0.5, waited < 5], [false, true, true],
                 "held past the wait: not taken (\(String(format: "%.1f", waited)) s), and the model downloads")
        let took = Mutex(false), done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let result = ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs)
            took.withLock { $0 = result }
            done.signal()
        }
        usleep(400_000)
        let early = fm.fileExists(atPath: ours.path)
        // The swap, while the lock is held: what is there afterwards is what is copied.
        fm.createFile(atPath: copy.appendingPathComponent("swapped-in").path, contents: Data())
        flock(held, LOCK_UN)
        Darwin.close(held)
        _ = done.wait(timeout: .now() + 10)
        c.expect([early, took.withLock { $0 }, fm.fileExists(atPath: ours.appendingPathComponent("swapped-in").path)],
                 [false, true, true], "held for a moment: the copy waits for Meetfacts to let go, then takes the copy as it is after")
    }

    /// Review #5 and #6: a copy not taken says why in the log, by name
    /// only; one whose files are not the sizes Meetfacts recorded is not
    /// taken.
    private func refusalsLogged(_ c: Checks) {
        print("\nParakeetTranscriber.copyFromMeetfacts — why not, in the log")
        let fm = FileManager.default
        let tmp = r10Scratch("why")
        defer { try? fm.removeItem(at: tmp) }
        let (theirs, copy) = meetfactsStore(tmp)
        let ours = tmp.appendingPathComponent("FluidAudio/Models/parakeet-tdt-0.6b-v3")
        let receipt = copy.appendingPathComponent(ParakeetTranscriber.meetfactsReceipt)
        var logged: [String] = []
        func says(_ reason: String, wait: TimeInterval = 30) -> Bool {
            var took = true
            let line = stderrText { took = ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs, waitingAtMost: wait) }
            logged.append(line)
            return !took && line.contains("parakeet-tdt-0.6b-v3: not copied from Meetfacts' models (\(reason)), downloading instead")
        }
        func with(_ written: Data, _ reason: String) -> Bool {
            try? written.write(to: receipt)
            return says(reason)
        }
        c.expect([with(meetfactsReceipt(revision: nil), "it was imported unpinned"),
                  with(meetfactsReceipt(revision: String(repeating: "0", count: 40)), "revision 000000000000, not 7dd20fe6b179 as tested"),
                  with(Data("{\"revision\":".utf8), "its import record does not read")],
                 [true, true, true], "unpinned, another revision, or a record that does not read: each says so")
        c.expect([with(meetfactsReceipt(files: ["parakeet_vocab.json": 3]), "parakeet_vocab.json is not the size Meetfacts recorded"),
                  with(meetfactsReceipt(files: ["parakeet_vocab.json": 2, "Encoder.mlmodelc/weights/weight.bin": 445_187_200]),
                       "Encoder.mlmodelc/weights/weight.bin is not the size Meetfacts recorded"),
                  with(meetfactsReceipt(files: ["../../elsewhere/x": 2]), "its import record names a file outside it")],
                 [true, true, true], "a file changed or gone since Meetfacts recorded its size, or one outside the copy: not taken")
        let target = tmp.appendingPathComponent("record.json")
        try? meetfactsReceipt().write(to: target)
        try? fm.removeItem(at: receipt)
        try? fm.createSymbolicLink(at: receipt, withDestinationURL: target)
        let link = says("its folder or import record is a link")
        try? fm.removeItem(at: receipt)
        try? meetfactsReceipt().write(to: receipt)
        let held = Darwin.open(theirs.path, O_RDONLY | O_DIRECTORY)
        flock(held, LOCK_EX)
        let locked = says("Meetfacts kept its models locked for 1 s", wait: 1)
        Darwin.close(held)
        c.expect([link, locked], [true, true], "a link, and a lock Meetfacts did not let go of, each say so")
        c.expect(logged.filter { $0.contains(tmp.path) || $0.contains(tmp.lastPathComponent) }, [],
                 "and no line names a folder: the model's name, and files inside it, only")
        c.expect(ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs), true, "every size as recorded: taken")
    }

    /// Cross-app P3 #3: what a copy killed part way left in FluidAudio's
    /// folder goes at the next copy: only HoldFn's own staging folders whose
    /// process has gone, or old ones named as before, and never a link or
    /// what it points to. Review #3: another HoldFn's copy under way stays.
    private func deadCopiesSwept(_ c: Checks) {
        print("\nParakeetTranscriber.copyFromMeetfacts — copies cut short")
        let fm = FileManager.default
        let tmp = r10Scratch("sweep")
        defer { try? fm.removeItem(at: tmp) }
        let (theirs, copy) = meetfactsStore(tmp)
        let receipt = copy.appendingPathComponent(ParakeetTranscriber.meetfactsReceipt)
        try? meetfactsReceipt(revision: nil).write(to: receipt)
        let fluid = tmp.appendingPathComponent("FluidAudio/Models"), ours = fluid.appendingPathComponent("parakeet-tdt-0.6b-v3")
        // A process that has been and gone, for the pid of a killed copy.
        let gone = Process()
        gone.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        try? gone.run()
        gone.waitUntilExit()
        func staging(_ tag: String, minutesOld: Double = 0) -> String {
            let folder = fluid.appendingPathComponent(".holdfn-copy-\(tag)")
            try? fm.createDirectory(at: folder.appendingPathComponent("Encoder.mlmodelc/weights"), withIntermediateDirectories: true)
            fm.createFile(atPath: folder.appendingPathComponent("Encoder.mlmodelc/weights/weight.bin").path, contents: Data(count: 1_000))
            try? fm.setAttributes([.modificationDate: Date() - minutesOld * 60], ofItemAtPath: folder.path)
            return folder.lastPathComponent
        }
        let killed = staging("\(gone.processIdentifier)-\(UUID().uuidString)")
        let running = staging("\(getpid())-\(UUID().uuidString)")
        let oldStyle = staging(UUID().uuidString, minutesOld: 11), recent = staging(UUID().uuidString, minutesOld: 2)
        let elsewhere = tmp.appendingPathComponent("elsewhere")
        try? fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        fm.createFile(atPath: elsewhere.appendingPathComponent("keep.bin").path, contents: Data(count: 10))
        let link = ".holdfn-copy-\(gone.processIdentifier)-\(UUID().uuidString)"
        try? fm.createSymbolicLink(at: fluid.appendingPathComponent(link), withDestinationURL: elsewhere)
        let file = ".holdfn-copy-\(gone.processIdentifier)-\(UUID().uuidString)"
        fm.createFile(atPath: fluid.appendingPathComponent(file).path, contents: Data(count: 10))
        try? fm.createDirectory(at: fluid.appendingPathComponent("speaker-diarization"), withIntermediateDirectories: true)
        func names() -> Set<String> { Set((try? fm.contentsOfDirectory(atPath: fluid.path)) ?? []) }
        let all = names()

        let refused = ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs)
        c.expect([refused ? "copied" : "refused"], ["refused"], "Meetfacts' unpinned copy is not taken")
        c.expect(all.subtracting(names()).sorted(), [killed, oldStyle].sorted(),
                 "but the copy of a process that has gone goes, and an old-style one ten minutes old")
        c.expect([names().contains(running), names().contains(recent)], [true, true],
                 "a copy another HoldFn is making stays, and so does an old-style one from a moment ago")
        c.expect([names().contains(link), names().contains(file), fm.fileExists(atPath: elsewhere.appendingPathComponent("keep.bin").path)],
                 [true, true, true], "a link and a file of a dead copy's name stay, and what the link points to is untouched")
        try? fm.createDirectory(at: fluid.appendingPathComponent(killed), withIntermediateDirectories: true)
        try? meetfactsReceipt().write(to: receipt)
        let copied = ParakeetTranscriber.copyFromMeetfacts(.v3, into: ours, from: theirs)
        c.expect([copied ? "copied" : "refused"] + names().subtracting(all).sorted() + [names().contains(killed) ? "dead copy left" : "swept"],
                 ["copied", "parakeet-tdt-0.6b-v3", "swept"], "the next launch copies again, and no dead copy is left beside it")
    }

    /// #5: with too little room for a download, Meetfacts' copy is still
    /// taken: a clone, which needs none.
    private func lowSpaceCopy(_ c: Checks) {
        print("\nModelSpace.shortfall — a copy from Meetfacts needs no room")
        guard let v2 = ModelRegistry.find("parakeet-tdt-0.6b-v2") else { return c.expect(false, true, "the registry's models") }
        // Review #2: a copy refused after all, or a take after a refusal: the load checks again.
        var kind: ModelFailure.Kind?
        do { try ModelSpace.checkRoom(for: v2, available: 100_000_000) } catch { kind = ModelFailure.kind(error) }
        let roomy = (try? ModelSpace.checkRoom(for: v2, available: 10_000_000_000)) != nil
        c.expect([kind == .diskFull, roomy], [true, true],
                 "the load itself starts no download that cannot fit, said as disk full; one that fits goes ahead")
        // Whether v2 is on this Mac is all that is looked at outside the scratch folder.
        guard !v2.isDownloaded else { return print("  skipped: Parakeet v2 is on this Mac, so nothing would download") }
        let fm = FileManager.default
        let tmp = r10Scratch("space")
        defer { try? fm.removeItem(at: tmp) }
        let (theirs, copy) = meetfactsStore(tmp, v2: true)
        let full = ModelSpace.shortfall(for: v2, meetfacts: tmp.appendingPathComponent("none"), available: 100_000_000)
        let copied = ModelSpace.shortfall(for: v2, meetfacts: theirs, available: 100_000_000)
        try? meetfactsReceipt(revision: nil).write(to: copy.appendingPathComponent(ParakeetTranscriber.meetfactsReceipt))
        let unpinned = ModelSpace.shortfall(for: v2, meetfacts: theirs, available: 100_000_000)
        c.expect([full != nil, copied == nil, unpinned != nil], [true, true, true],
                 "100 MB free: no room to download, but Meetfacts' pinned copy is taken; an unpinned one is not, so the room is needed")
    }
}
