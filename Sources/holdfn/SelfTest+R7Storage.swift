import Foundation

/// Round 7, storage: models out of ~/Documents, and files never lost to a bad read.
extension SelfTest {
    func r7Storage(_ c: Checks) throws {
        try modelMove(c)
        try modelOnDisk(c)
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
            try write(hub.weights.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin"), bytes: 300_000)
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
        c.expect(try new.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true,
                 "HoldFn's models folder is left out of backups")

        // Another volume: copied beside where it goes, then renamed in.
        let otherVolume: (URL, URL) -> Bool = { _, _ in false }
        func staging() -> [String] {
            (fm.enumerator(atPath: new.path)?.allObjects as? [String] ?? []).filter { $0.hasSuffix(".moving") }
        }
        let cut = ModelMove(home: home, sameVolume: otherVolume, copy: { from, to in
            guard from.lastPathComponent == small.whisperKitID else { return try fm.copyItem(at: from, to: to) }
            try fm.createDirectory(at: to, withIntermediateDirectories: true)
            try Data(count: 10).write(to: to.appendingPathComponent("config.json"))
            throw CocoaError(.fileWriteOutOfSpace)
        }).run()
        c.expect(cut, [small.id: .failed], "a copy cut short partway through the weights fails the move")
        c.expect([sizes(small, old) == smallWas, there(small, new) == [false, false, false], staging().isEmpty],
                 [true, true, true],
                 "and leaves the model whole in ~/Documents, nothing of it in HoldFn's folder, no half copy")
        let short = ModelMove(home: home, sameVolume: otherVolume, copy: { from, to in
            try fm.copyItem(at: from, to: to)
            let weights = to.appendingPathComponent("AudioEncoder.mlmodelc/weights/weight.bin")
            if fm.fileExists(atPath: weights.path) { try Data(count: 5).write(to: weights) }
        }).run()
        c.expect([short == [small.id: .failed], sizes(small, old) == smallWas, there(small, new) == [false, false, false]],
                 [true, true, true], "a copy whose sizes do not match the original's is not put in place")
        let copied = ModelMove(home: home, sameVolume: otherVolume).run()
        c.expect([copied == [small.id: .moved], sizes(small, new) == smallWas, there(small, old) == [false, false, false],
                  staging().isEmpty], [true, true, true, true],
                 "the next launch copies it whole, renames it in, then removes the original")

        let settled = ModelMove.sizes(in: home)
        c.expect([ModelMove(home: home).run().isEmpty, ModelMove.sizes(in: home) == settled], [true, true],
                 "a second launch finds nothing to do and changes nothing")

        DownloadedModels.add(turbo.id, at: record)
        try write(repo.appendingPathComponent("openai_whisper-large-v3/weights.bin"), bytes: 1_000)
        c.expect([ModelMove(home: home).run() == [turbo.id: .shared], sizes(turbo, old) == turboWas], [true, true],
                 "a model whose tokenizer another model in that tree loads stays, with its tokenizer")

        print("\nUninstall.plan, after the move")
        let split = Uninstall.modelFolders(home: home, downloaded: [base.id, small.id])
        let plan = Uninstall.plan(home: home, uid: 501, modelFolders: split.ours, otherModels: split.others)
        let planned = plan.items[1].paths.map { String($0.dropFirst(home.path.count + 1)) }
        c.expect(planned.first, ModelStore.whisperBasePath, "HoldFn's models folder, whole")
        c.expect(planned.contains("Documents/huggingface/models/openai/whisper-base.en")
                 && planned.contains("Documents/huggingface/models/argmaxinc/whisperkit-coreml/openai_whisper-base.en"), true,
                 "and the old paths of the models it recorded, tokenizer too, for a move that left something behind")
        c.expect(split.others.contains { $0.contains("models/openai") }, false,
                 "an unrecorded model's tokenizer may be another app's: not offered")
        var ticked = plan
        ticked.optedIn = true
        c.expect(ticked.paths.filter { !ticked.allows($0) }, [], "every path passes the plan's own checks")
        c.expect(Uninstall.removeFiles(plan, fileManager: fm), [], "carried out in the scratch home")
        c.expect([fm.fileExists(atPath: new.path)] + theirs.map { fm.fileExists(atPath: $0.path) }, [false, true, true],
                 "HoldFn's models are gone; other apps' files stay")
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
        fm.createFile(atPath: sparse.path, contents: nil)
        let handle = try FileHandle(forWritingTo: sparse)
        try handle.truncate(atOffset: 10_000_000)
        try handle.close()
        c.expect([M.isLocal(home.appendingPathComponent("w/weight.bin")), M.isLocal(sparse)], [true, false],
                 "a file whose bytes are on disk is local; one with fewer allocated than its size is not")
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
