import Foundation

/// Round 10's fixes. Every file is in a scratch folder; the person's
/// settings, models and Meetfacts' folder are never read or touched.
extension SelfTest {
    func r10(_ c: Checks) throws {
        standInRetry(c)
        standInKept(c)
        try standInNotRecorded(c)
        print("\nAboutPane.installNote")
        c.expect([AboutPane.installNote.contains("idle"), AboutPane.installNote.contains("restarts")], [true, false],
                 "About › Updates says an update installs while the Mac is idle, as it has since 1.2.24")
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
                menu.choose(modelID: standIn.id, persist: false)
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
}
