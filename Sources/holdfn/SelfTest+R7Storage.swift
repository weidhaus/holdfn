import Foundation

/// Round 7, storage: models out of ~/Documents, and files never lost to a bad read.
extension SelfTest {
    func r7Storage(_ c: Checks) throws {
        try modelMove(c)
        try modelOnDisk(c)
        try downloadRecord(c)
        try unreadableConfig(c)
        try vocabularyText(c)
        quitTimeUpdate(c)
        uninstallWaitsForTake(c)
        offlineOrUnreachable(c)
    }

    /// Every file written into a scratch home; the real models are never read.
    private func scratchHome(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-r7-\(name)-\(UUID().uuidString)").standardized
    }

    private func write(_ url: URL, bytes: Int) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: bytes).write(to: url)
    }

    /// The move out of ~/Documents, in a scratch home, with eviction and a
    /// copy cut short stood in for.
    private func modelMove(_ c: Checks) throws {
        print("\nModelMove")
        let fm = FileManager.default
        let home = scratchHome("move")
        defer { try? fm.removeItem(at: home) }
        let old = ModelStore.legacyWhisperBase(home: home)
        let new = ModelStore.whisperBase(home: home)
        guard let base = ModelRegistry.find("whisper-base.en"), let small = ModelRegistry.find("whisper-small.en"),
            let turbo = ModelRegistry.find("whisper-large-v3-turbo")
        else { return c.expect(false, true, "the registry's Whisper models") }

        c.expect(ModelRegistry.shared.compactMap(\.tokenizerName), ["whisper-base.en", "whisper-large-v3", "whisper-small.en"],
                 "each Whisper model's tokenizer, as the Hub names its folder")
        c.expect(base.weightsURL?.path.hasPrefix(ModelStore.whisperBase().path + "/models/argmaxinc/whisperkit-coreml/"), true,
                 "new downloads land in HoldFn's own folder, not ~/Documents")

        func folders(_ model: TranscriptionModel, _ root: URL) -> [URL] {
            model.hubFolders(base: root).map { [$0.weights, $0.cache, $0.tokenizer] } ?? []
        }
        func sizes(_ model: TranscriptionModel, _ root: URL) -> [[String: Int]] { folders(model, root).map(ModelMove.sizes) }
        func there(_ model: TranscriptionModel, _ root: URL) -> [Bool] { folders(model, root).map { fm.fileExists(atPath: $0.path) } }
        for model in [base, small, turbo] {
            guard let hub = model.hubFolders(base: old) else { continue }
            // Its whole size, as a download leaves it: a move takes nothing less.
            try sparse(hub.weights.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin"),
                       bytes: UInt64(model.sizeMB) * 1_000_000)
            try write(hub.weights.appendingPathComponent("config.json"), bytes: 1_000)
            try write(hub.cache.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin.metadata"), bytes: 120)
            try write(hub.tokenizer.appendingPathComponent("tokenizer.json"), bytes: 2_000)
            try write(hub.tokenizer.appendingPathComponent(".cache/huggingface/download/tokenizer.json.metadata"), bytes: 120)
        }
        let repo = old.appendingPathComponent("models/argmaxinc/whisperkit-coreml")
        let theirs = [repo.appendingPathComponent("openai_whisper-tiny/weights.bin"), home.appendingPathComponent("Documents/notes.txt")]
        for url in theirs { try write(url, bytes: 1_000) }
        let record = DownloadedModels.url(home: home)
        DownloadedModels.add(base.id, at: record)
        DownloadedModels.add(small.id, at: record)
        let (baseWas, smallWas, turboWas) = (sizes(base, old), sizes(small, old), sizes(turbo, old))

        let smallInICloud: (URL) -> Bool = { !($0.path.contains("small.en") && $0.pathExtension == "bin") }
        let first = ModelMove(home: home, isLocal: smallInICloud).run()
        c.expect(first, [base.id: .moved, small.id: .evicted],
                 "recorded and on this Mac: moved; recorded with a file in iCloud only: stays; not recorded: not even looked at")
        c.expect([sizes(base, new) == baseWas, there(base, old) == [false, false, false]], [true, true],
                 "weights, download records and tokenizer: every file in HoldFn's folder, none left in ~/Documents")
        c.expect([sizes(small, old) == smallWas, there(small, new) == [false, false, false]], [true, true],
                 "the evicted one untouched, nothing of it in HoldFn's folder: it downloads fresh when used")
        c.expect([sizes(turbo, old) == turboWas] + theirs.map { fm.fileExists(atPath: $0.path) }, [true, true, true],
                 "the unrecorded one and other apps' files stay where they are")
        func relative(_ url: URL) -> String { String(url.standardized.path.dropFirst(home.path.count + 1)) }
        if let smallOld = small.hubFolders(base: old), let baseOld = base.hubFolders(base: old) {
            let early = Uninstall.modelFolders(home: home, downloaded: [base.id, small.id]).ours
            c.expect([smallOld.weights, smallOld.cache, smallOld.tokenizer, baseOld.weights].map { early.contains(relative($0)) },
                     [true, true, false, false],
                     "Uninstall then: a recorded model still in ~/Documents is HoldFn's, its tokenizer not; a moved one, nothing there")
        }
        c.expect(try new.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true,
                 "HoldFn's models folder is left out of backups")

        // Another volume: copied beside where it goes, then renamed in.
        let otherVolume: (URL, URL) -> Bool = { _, _ in false }
        let roomy: (URL) -> Int64? = { _ in .max }
        func staging() -> [String] {
            (fm.enumerator(atPath: new.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".moving") }
        }
        let cut = ModelMove(home: home, sameVolume: otherVolume, freeSpace: roomy, copy: { from, to in
            guard from.lastPathComponent == small.whisperKitID else { return try fm.copyItem(at: from, to: to) }
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            try Data(count: 10).write(to: to.appendingPathComponent("config.json"))
            throw CocoaError(.fileWriteOutOfSpace)
        }).run()
        c.expect(cut, [small.id: .failed], "a copy cut short partway through the weights fails the move")
        c.expect([sizes(small, old) == smallWas, there(small, new) == [false, false, false], staging().isEmpty],
                 [true, true, true],
                 "and leaves the model whole in ~/Documents, nothing of it in HoldFn's folder, no half copy")
        let short = ModelMove(home: home, sameVolume: otherVolume, freeSpace: roomy, copy: { from, to in
            try fm.copyItem(at: from, to: to)
            let weights = to.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin")
            if fm.fileExists(atPath: weights.path) { try Data(count: 5).write(to: weights) }
        }).run()
        c.expect([short == [small.id: .failed], sizes(small, old) == smallWas, there(small, new) == [false, false, false]],
                 [true, true, true], "a copy whose sizes do not match the original's is not put in place")
        let mover = ModelMove(home: home, sameVolume: otherVolume, freeSpace: roomy)
        c.expect(mover.tries(), [small.id: 2], "each copy begun is counted")
        let copied = mover.run()
        c.expect([copied == [small.id: .moved], sizes(small, new) == smallWas, there(small, old) == [false, false, false],
                  staging().isEmpty, mover.tries().isEmpty], [true, true, true, true, true],
                 "the next launch copies it whole, renames it in, then removes the original, and the count goes")

        let settled = ModelMove.sizes(in: home)
        c.expect([ModelMove(home: home).run().isEmpty, ModelMove.sizes(in: home) == settled], [true, true],
                 "a second launch finds nothing to do and changes nothing")

        DownloadedModels.add(turbo.id, at: record)
        try write(repo.appendingPathComponent("openai_whisper-large-v3/weights.bin"), bytes: 1_000)
        c.expect([ModelMove(home: home).run() == [turbo.id: .shared], sizes(turbo, old) == turboWas], [true, true],
                 "a model whose tokenizer another model in that tree loads stays, with its tokenizer")

        // Whole, or it stays: an empty folder, then half of it, then all of it.
        let gate = scratchHome("gate")
        defer { try? fm.removeItem(at: gate) }
        if let from = base.hubFolders(base: ModelStore.legacyWhisperBase(home: gate)),
            let to = base.hubFolders(base: ModelStore.whisperBase(home: gate))
        {
            DownloadedModels.add(base.id, at: DownloadedModels.url(home: gate))
            try fm.createDirectory(at: from.weights, withIntermediateDirectories: true)
            let empty = ModelMove(home: gate).run()
            let weights = from.weights.appendingPathComponent("weight.bin")
            try sparse(weights, bytes: UInt64(base.sizeMB) * 500_000)
            let half = ModelMove(home: gate).run()
            let neither = !fm.fileExists(atPath: to.weights.path)
            try sparse(weights, bytes: UInt64(base.sizeMB) * 1_000_000)
            let whole = ModelMove(home: gate).run()
            c.expect([empty, half, whole], [[base.id: .partial], [base.id: .partial], [base.id: .moved]],
                     "a recorded model's folder empty, or half of it there: it stays; all of it: moved")
            c.expect([neither, fm.fileExists(atPath: to.weights.appendingPathComponent("weight.bin").path)], [true, true],
                     "nothing of the first two in HoldFn's folder")
        }

        // Another volume, and a copy that fails every time: never begun
        // without room for it, and tried three times at most.
        let tries = scratchHome("tries")
        defer { try? fm.removeItem(at: tries) }
        if let from = base.hubFolders(base: ModelStore.legacyWhisperBase(home: tries)) {
            DownloadedModels.add(base.id, at: DownloadedModels.url(home: tries))
            try sparse(from.weights.appendingPathComponent("weight.bin"), bytes: UInt64(base.sizeMB) * 1_000_000)
            var copies = 0
            func launch(free: Int64) -> [String: ModelMove.Outcome] {
                ModelMove(home: tries, sameVolume: otherVolume, freeSpace: { _ in free }, copy: { _, _ in
                    copies += 1
                    throw CocoaError(.fileWriteUnknown)
                }).run()
            }
            let tight = launch(free: Int64(base.sizeMB) * 1_100_000)
            c.expect([tight == [base.id: .noRoom], copies == 0], [true, true],
                     "room on HoldFn's volume for the model but not a fifth again: no copy begun, and none counted")
            let launches = (0..<4).map { _ in launch(free: .max) }
            c.expect(launches, [[base.id: .failed], [base.id: .failed], [base.id: .failed], [:]],
                     "a copy that fails: tried at three launches, then left where it is")
            c.expect(copies, 3, "and the fourth begins no copy")
        }

        print("\nUninstall.plan, after the move")
        guard let baseOld = base.hubFolders(base: old), let baseNew = base.hubFolders(base: new) else { return }
        // Another app downloads base.en into the old tree once HoldFn's copy has left it.
        let later = baseOld.weights.appendingPathComponent("config.json")
        try write(later, bytes: 1_000)
        let split = Uninstall.modelFolders(home: home, downloaded: [base.id, small.id])
        let plan = Uninstall.plan(home: home, uid: 501, modelFolders: split.ours, otherModels: split.others)
        let planned = plan.items[1].paths.map { String($0.dropFirst(home.path.count + 1)) }
        c.expect(planned, [ModelStore.whisperBasePath],
                 "HoldFn's models folder, whole, and nothing in ~/Documents of the models it moved: what is there now is another app's")
        c.expect([split.others.contains(relative(baseOld.weights)), split.others.contains { $0.contains("models/openai") }],
                 [true, false], "that later copy is in the unticked row; no tokenizer is offered at all")

        // Removed in the Model pane (`removeWeights`): its record goes with it.
        try fm.removeItem(at: baseNew.weights)
        DownloadedModels.remove(base.id, at: record)
        c.expect([DownloadedModels.read(at: record).contains(base.id), ModelMove(home: home).run()[base.id] == nil,
                  fm.fileExists(atPath: later.path)], [false, true, true],
                 "a model's weights removed: no longer recorded, so the next launch never moves another app's copy in")
        c.expect(Uninstall.modelFolders(home: home, downloaded: DownloadedModels.read(at: record)).ours.contains(relative(baseOld.weights)),
                 false, "nor does Uninstall tick it")

        var ticked = plan
        ticked.optedIn = true
        c.expect(ticked.paths.filter { !ticked.allows($0) }, [], "every path passes the plan's own checks")
        c.expect(Uninstall.removeFiles(plan, fileManager: fm), [], "carried out in the scratch home")
        c.expect([fm.fileExists(atPath: new.path), fm.fileExists(atPath: later.path)] + theirs.map { fm.fileExists(atPath: $0.path) },
                 [false, true, true, true], "HoldFn's models are gone; other apps' files stay, the later copy too")
    }

    /// An evicted file is not a model on disk.
    private func modelOnDisk(_ c: Checks) throws {
        print("\nTranscriptionModel.isWhole, isLocal")
        let fm = FileManager.default
        let home = scratchHome("whole")
        defer { try? fm.removeItem(at: home) }
        try write(home.appendingPathComponent("w/weight.bin"), bytes: 1_100_000)
        try write(home.appendingPathComponent("w/config.json"), bytes: 100)
        let folder = [home.appendingPathComponent("w")]
        typealias M = TranscriptionModel
        c.expect(M.isWhole(M.arriving(in: folder), sizeMB: 1), true, "every file here and the size reached: whole")
        c.expect(M.isWhole(M.arriving(in: folder, isLocal: { $0.lastPathComponent != "weight.bin" }), sizeMB: 1), false,
                 "the weights evicted to iCloud, their size still on the file: not whole")
        let sparse = home.appendingPathComponent("sparse.bin")
        try self.sparse(sparse, bytes: 10_000_000)
        // APFS-compressed, as the reviewer's 2 MB file was: 16 KB on disk.
        let plain = home.appendingPathComponent("plain.txt")
        let compressed = home.appendingPathComponent("compressed.txt")
        try Data(repeating: 0x41, count: 2_000_000).write(to: plain)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["--hfsCompression", plain.path, compressed.path]
        try ditto.run()
        ditto.waitUntilExit()
        let blocks = (try? compressed.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0
        // Volumes where --hfsCompression is a no-op leave the 2 MB file at 2 MB;
        // the isLocal assertions below hold either way, so the precondition
        // accepts "shrunk" or "not shrunk at all", and rejects anything between.
        c.expect([M.isLocal(home.appendingPathComponent("w/weight.bin")), M.isLocal(sparse),
                  blocks < 1_000_000 || blocks > 1_900_000,
                  M.isLocal(compressed), M.isLocal(home.appendingPathComponent("gone.bin"))], [true, true, true, true, false],
                 "on disk: local, sparse or compressed to a fraction of its size too; only iCloud or the dataless flag say evicted")
    }

    /// A file of `bytes` that takes next to no disk: a model's size without writing it.
    private func sparse(_ url: URL, bytes: UInt64) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: bytes)
        try handle.close()
    }

    /// The record of HoldFn's downloads is never lost to one that does not read.
    private func downloadRecord(_ c: Checks) throws {
        print("\nDownloadedModels.add")
        let fm = FileManager.default
        let home = scratchHome("record")
        // The rebuild reads the model the settings name: none here.
        setenv("HOLDFN_CONFIG", home.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? fm.removeItem(at: home)
        }
        let record = DownloadedModels.url(home: home)
        try write(ModelStore.whisperBase(home: home)
            .appendingPathComponent("models/argmaxinc/whisperkit-coreml/openai_whisper-base.en/config.json"), bytes: 10)
        try Data("[\"whisper-base.en\",".utf8).write(to: record)
        DownloadedModels.add("parakeet-tdt-0.6b", at: record)
        let aside = (try? fm.contentsOfDirectory(atPath: record.deletingLastPathComponent().path))?
            .filter { $0.hasPrefix("downloaded-models.json.bad-") } ?? []
        c.expect(DownloadedModels.read(at: record), ["parakeet-tdt-0.6b", "whisper-base.en"],
                 "a record that does not read is rebuilt from HoldFn's own folder, not replaced by the one id")
        c.expect(aside.count, 1, "and the bad one is set aside")
        Uninstall.done = true
        DownloadedModels.add("whisper-small.en", at: record)
        Uninstall.done = false
        c.expect(DownloadedModels.read(at: record).contains("whisper-small.en"), false,
                 "after Uninstall, a download finishing writes nothing back")
    }

    /// One settings toggle never wipes a file that does not parse.
    private func unreadableConfig(_ c: Checks) throws {
        print("\nConfig, unreadable")
        let fm = FileManager.default
        let sandbox = scratchHome("config")
        try fm.createDirectory(at: sandbox, withIntermediateDirectories: true)
        setenv("HOLDFN_CONFIG", sandbox.appendingPathComponent("config.json").path, 1)
        defer {
            unsetenv("HOLDFN_CONFIG")
            try? fm.removeItem(at: sandbox)
        }
        try Config.set("overlay", to: false)
        c.expect(Config.bool("overlay"), false, "no file yet: written")
        let typed = Data("{\"hotkey\": \u{201C}right-option\u{201D}, \"omlx_host\": \"studio.local\"}".utf8)
        try typed.write(to: Config.path)
        func refuses(_ change: () throws -> Void) -> Bool {
            do { try change() } catch is Config.Unreadable { return true } catch { return false }
            return false
        }
        c.expect([refuses { try Config.set("overlay", to: true) }, refuses { try Config.remove("hotkey") }], [true, true],
                 "a smart quote in it: set and remove refuse")
        c.expect(try Data(contentsOf: Config.path) == typed, true, "and the file is exactly as it was")
        let kept = try fm.contentsOfDirectory(atPath: sandbox.path).filter { $0.hasPrefix("config.json.bad-") }
        c.expect(kept.count, 1, "a copy is kept beside it, once however often it is refused")
        let copy = sandbox.appendingPathComponent(kept.first ?? "none")
        c.expect([(try? Data(contentsOf: copy)) == typed,
                  (try? fm.attributesOfItem(atPath: copy.path)[.posixPermissions] as? Int) == 0o600], [true, true],
                 "holding what was typed, readable by this account only")
        c.expect(Config.isUnreadable, true, "the minute check sees it, for the menu")
        c.expect(Config.Unreadable().localizedDescription.hasPrefix("HoldFn can't read its settings file, so it didn't change it."),
                 true, "and the refusal says so in plain words")
        try Data("{\"hotkey\": \"right-option\"}".utf8).write(to: Config.path)
        c.expect([Config.isUnreadable, (try? Config.set("overlay", to: true)) != nil], [false, true], "fixed, it reads and writes again")
        try Data().write(to: Config.path)
        c.expect([Config.isUnreadable, (try? Config.set("overlay", to: true)) != nil, Config.bool("overlay") == true],
                 [false, true, true], "an emptied file is no settings, not unreadable ones: it reads, and writes")
    }

    /// The vocabulary read whatever it was saved as, and never written over.
    private func vocabularyText(_ c: Checks) throws {
        print("\nVocabularyText")
        let fm = FileManager.default
        let home = scratchHome("vocabulary")
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let terms = "Müller\nWeidhaus\n"
        let utf16 = Data([0xFF, 0xFE]) + (terms.data(using: .utf16LittleEndian) ?? Data())
        let decoded = [
            VocabularyText.decode(Data([0xEF, 0xBB, 0xBF]) + Data(terms.utf8)), VocabularyText.decode(utf16),
            VocabularyText.decode(Data([0xFE, 0xFF]) + (terms.data(using: .utf16BigEndian) ?? Data())),
            VocabularyText.decode(terms.data(using: .isoLatin1) ?? Data()),
        ]
        c.expect(decoded, [terms, terms, terms, terms], "UTF-8, UTF-16 either way round by its mark, and Latin-1")
        let quoted = Data("It".utf8) + Data([0x92]) + ("s Müller\n".data(using: .isoLatin1) ?? Data())
        c.expect(VocabularyText.decode(quoted), "It’s Müller\n", "Windows Latin 1, its curly apostrophe included")
        let macRoman = ["Müller\nZürich\n", "Bär\nKönig\n", "Café\n"].map { VocabularyText.decode($0.data(using: .macOSRoman) ?? Data()) }
        c.expect(macRoman, [nil, nil, nil], "Mac Roman's ü, ä, ö, é: refused, never read as MŸller")
        c.expect(VocabularyText.decode(Data([0x00, 0xFF, 0x00, 0xD8, 0x00])), nil, "bytes that are no text do not read")

        let url = home.appendingPathComponent("vocabulary.txt")
        try utf16.write(to: url)
        let added = MainActor.assumeIsolated { VocabularyAddition.add("Canton", to: url) }
        c.expect([added, try VocabularyText.read(url).text], ["Added “Canton” to Vocabulary", terms + "Canton\n"],
                 "Add Selection on a UTF-16 file appends to every term in it")
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        let refused = MainActor.assumeIsolated { VocabularyAddition.add("Zürich", to: url) }
        let failedSave = (try? VocabularyText.save("x\n", editedFrom: .init(text: "", modified: nil), to: url)) == nil
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        c.expect([refused.hasPrefix("Could not add it"), failedSave, try VocabularyText.read(url).text == terms + "Canton\n"],
                 [true, true, true], "a file that does not read: Add Selection and Save refuse, and it is left as it was")

        let roman = home.appendingPathComponent("roman.txt")
        let romanBytes = terms.data(using: .macOSRoman) ?? Data()
        try romanBytes.write(to: roman)
        let romanAdded = MainActor.assumeIsolated { VocabularyAddition.add("Canton", to: roman) }
        let romanSaved = (try? VocabularyText.save("x\n", editedFrom: .init(text: "", modified: nil), to: roman)) != nil
        c.expect([romanAdded.hasPrefix("Could not add it"), romanSaved, try Data(contentsOf: roman) == romanBytes],
                 [true, false, true], "a Mac Roman file: Add Selection and Save refuse, and its bytes stay as they were")

        let opened = try VocabularyText.read(url)
        try Data((opened.text + "Zürich\n").utf8).write(to: url)
        try fm.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        let edited = "Müller\nCanton\nEigenlaut\n"
        let saved = try VocabularyText.save(edited, editedFrom: opened, to: url)
        c.expect([saved.text, try VocabularyText.read(url).text], ["Müller\nCanton\nZürich\nEigenlaut\n", saved.text],
                 "Save after a term was added elsewhere: that term kept, this edit's removal and addition applied")
        let again = try VocabularyText.save("Müller\n", editedFrom: saved, to: url)
        c.expect(again.text, "Müller\n", "unchanged since it was read: written as edited")
    }

    /// M1: no false "couldn't install" after a logout or a booked restart.
    private func quitTimeUpdate(_ c: Checks) {
        print("\nUpdater.quitting, logout and restart")
        let fm = FileManager.default
        let dir = scratchHome("update")
        defer { try? fm.removeItem(at: dir) }
        let file = dir.appendingPathComponent("update-attempt.json")
        let attempt = UpdateAttempt(version: "9.9.9", build: "999", download: nil, at: Date())
        let written: [Bool] = MainActor.assumeIsolated {
            @MainActor func quits(_ setUp: (Updater) -> Void) -> Bool {
                let updater = Updater()
                updater.installsOnQuit = attempt
                setUp(updater)
                updater.quitting(to: file)
                defer { UpdateAttempt.clear(at: file) }
                return UpdateAttempt.read(at: file) != nil
            }
            let cancelled = ProcessInfo.processInfo.systemUptime - Updater.powerOffLapse - 1
            return [quits { $0.poweringOff = true }, quits { $0.comebackBooked = true }, quits { _ in },
                    quits { $0.poweredOffAt = cancelled }]
        }
        c.expect(written, [false, false, true, true],
                 "logging out or shutting down, or booked to come back: nothing written; an ordinary quit: written; "
                    + "and so is one a minute after a logout that another app must have cancelled")
        c.expect([LicenceStore.remembersPro(noticed: false, undecided: true), LicenceStore.remembersPro(noticed: true, undecided: true),
                  LicenceStore.remembersPro(noticed: true, undecided: false)], [true, false, true],
                 "Pro ended: remembered at once with nothing to say; after the notice only once macOS has answered")
    }

    /// M2: a take is ended and waited for before Uninstall removes anything.
    private func uninstallWaitsForTake(_ c: Checks) {
        print("\nUninstall.afterTake")
        let results: [String] = MainActor.assumeIsolated {
            @MainActor func run(busyFor seconds: TimeInterval, wait: TimeInterval) -> String {
                let until = Date().addingTimeInterval(seconds)
                let outcome = Outcome()
                Uninstall.afterTake(isBusy: { Date() < until }, interrupt: { outcome.interrupts += 1 }, wait: wait) {
                    outcome.idle = $0
                }
                let deadline = Date().addingTimeInterval(wait + 2)
                while outcome.idle == nil, Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
                return "\(outcome.idle.map(String.init) ?? "nil"), \(outcome.interrupts) interrupt"
            }
            return [run(busyFor: 0, wait: 1), run(busyFor: 0.3, wait: 1), run(busyFor: 60, wait: 0.5)]
        }
        c.expect(results, ["true, 0 interrupt", "true, 1 interrupt", "false, 1 interrupt"],
                 "no take: at once; a take: interrupted and waited for; one that does not end in time: refused")
        c.expect(Uninstall.busyRefusal.hasPrefix("HoldFn is still finishing a take."), true, "and the refusal is one plain sentence")
    }

    /// M4: only no network is offline; anything else can be tried again.
    private func offlineOrUnreachable(_ c: Checks) {
        print("\nModelFailure, offline or unreachable")
        let offline = [URLError(.notConnectedToInternet), URLError(.networkConnectionLost), URLError(.dataNotAllowed)]
        let unreachable: [Error] = [URLError(.timedOut), URLError(.cannotConnectToHost), URLError(.cannotFindHost),
                                    URLError(.dnsLookupFailed), NSError(domain: NSPOSIXErrorDomain, code: Int(ENETUNREACH))]
        c.expect(offline.map(ModelFailure.kind) + unreachable.map(ModelFailure.kind),
                 [.offline, .offline, .offline, .unreachable, .unreachable, .unreachable, .unreachable, .unreachable],
                 "no internet, the connection lost, data not allowed: offline; a timeout or a host that does not answer: not")
        c.expect(ModelFailure.text(URLError(.timedOut)), "couldn't reach Hugging Face. Try again in a moment.",
                 "which says so, beside Try Again")
    }
}

/// What `Uninstall.afterTake` answered, for the check above.
@MainActor
private final class Outcome {
    var idle: Bool?
    var interrupts = 0
}
