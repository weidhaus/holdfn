import Foundation
import Observation

/// Settings › Your Mac › Sync: this iPhone's recordings and the meetings in
/// Meetfacts on the owner's Mac, kept the same both ways, straight between
/// the two over HoldFn Link (`MacLink.swift`, `FolderLibrary`). No server
/// of ours, no cloud.
///
/// The iPhone decides; the Mac only lists, reads and writes files.
/// - A meeting only on the Mac comes to the iPhone as text (meta, transcript,
///   summary, name): its audio stays on the Mac.
/// - A recording only on the iPhone goes to the Mac with its audio, once it
///   has a transcript, transcript first and meta last, so Meetfacts never
///   sees one it would transcribe again.
/// - On both: the transcript, summary and name that changed last win (by
///   modification time, which a copy keeps). meta.json is never sent over
///   the other side's: each app keeps its own keys in it.
/// - Deleting doesn't reach the other side, and doesn't bring it back
///   either: a meeting both had once (`known`) isn't copied again to the
///   side it went from.
@MainActor @Observable
final class LibrarySync {
    static let shared = LibrarySync()

    var isOn: Bool {
        didSet { UserDefaults.standard.set(isOn, forKey: Self.onKey) }
    }
    private(set) var running = false
    private(set) var lastSynced: Date?
    /// Why the last sync stopped, in a sentence; nil once one finishes.
    private(set) var problem: String?

    @ObservationIgnored private var known: Set<String>
    @ObservationIgnored private var lastTry: Date?
    private static let onKey = "macSync", knownKey = "macSyncKnown", lastKey = "macSyncLast"

    private init() {
        let defaults = UserDefaults.standard
        isOn = defaults.object(forKey: Self.onKey) as? Bool ?? true
        known = Set(defaults.stringArray(forKey: Self.knownKey) ?? [])
        lastSynced = defaults.object(forKey: Self.lastKey) as? Date
    }

    /// `-HoldFnFixture macSynced`: synced two minutes ago.
    func showFixture() {
        isOn = true
        lastSynced = Date(timeIntervalSinceNow: -120)
    }

    /// The paired Mac that syncs: Meetfacts with Sync on.
    var mac: MacLink.Pairing? {
        let store = MacLinkStore.shared
        return store.pairings.first { pairing in
            if case .ready(let welcome)? = store.states[pairing.id] { return welcome.can.contains(.sync) }
            return false
        }
    }

    /// Whether a Meetfacts is paired at all, known to sync or not.
    var hasMeetfacts: Bool { MacLinkStore.shared.pairings.contains { $0.app == .meetfacts } }

    /// One pass. True when this iPhone's library changed (the engine reloads).
    /// `deleted` is Recently Deleted: a meeting there isn't brought back.
    func run(root: URL, deleted: URL, force: Bool = false) async -> Bool {
        guard isOn, !running, MacLinkStore.shared.mode != .off else { return false }
        // After every job the queue ends with a sync; not more than twice a minute.
        if !force, let lastTry, Date.now.timeIntervalSince(lastTry) < 30 { return false }
        lastTry = .now
        let store = MacLinkStore.shared
        let candidates = store.pairings.filter { $0.app == .meetfacts }
        guard !candidates.isEmpty else { return false }
        running = true
        defer { running = false }
        for pairing in candidates {
            do {
                let changed = try await sync(pairing, root: root, deleted: deleted)
                problem = nil
                lastSynced = .now
                UserDefaults.standard.set(lastSynced, forKey: Self.lastKey)
                return changed
            } catch is MacLink.Unreachable {
                continue
            } catch {
                problem = error.localizedDescription
                return false
            }
        }
        return false
    }

    private func sync(_ pairing: MacLink.Pairing, root: URL, deleted: URL) async throws -> Bool {
        let device = MacLinkStore.device
        let remote = try await LinkClient.index(pairing: pairing, device: device)
        let local = FolderLibrary(root: root).index()
        let mac = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let phone = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let binned = Set(((try? FileManager.default.contentsOfDirectory(atPath: deleted.path)) ?? []))
        var changed = false

        func download(_ id: String, _ name: String, into dir: URL) async throws {
            let (data, modified) = try await LinkClient.get(id, name, pairing: pairing, device: device)
            let url = dir.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: url.path)
        }
        func upload(_ id: String, _ name: String, _ modified: Double) async throws {
            let url = root.appendingPathComponent(id, isDirectory: true).appendingPathComponent(name)
            try await LinkClient.put(id, name, from: url, modified: modified, pairing: pairing, device: device)
        }

        for id in Set(mac.keys).union(phone.keys).sorted() {
            switch (phone[id], mac[id]) {
            case (nil, let there?):
                // Only on the Mac: new there, or deleted here after a sync.
                guard !known.contains(id), !binned.contains(id), there.files["meta.json"] != nil,
                      there.files["transcript.json"] != nil else { continue }
                let staging = root.appendingPathComponent(".sync-\(id)", isDirectory: true)
                try? FileManager.default.removeItem(at: staging)
                try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                do {
                    for name in FolderLibrary.text where there.files[name] != nil {
                        try await download(id, name, into: staging)
                    }
                    try FileManager.default.moveItem(at: staging, to: root.appendingPathComponent(id, isDirectory: true))
                } catch {
                    try? FileManager.default.removeItem(at: staging)
                    throw error
                }
                changed = true
            case (let here?, nil):
                // Only here: new, or deleted on the Mac after a sync.
                guard !known.contains(id), here.files["transcript.json"] != nil else { continue }
                let order = ["transcript.json", "summary.json", "name.txt"]
                    + here.files.keys.filter(FolderLibrary.isAudio).sorted() + ["meta.json"]
                for name in order {
                    if let modified = here.files[name] { try await upload(id, name, modified) }
                }
            case (let here?, let there?):
                for name in FolderLibrary.text where name != "meta.json" {
                    let mine = here.files[name], theirs = there.files[name]
                    if let theirs, theirs > (mine ?? 0) + 1 {
                        try await download(id, name, into: root.appendingPathComponent(id, isDirectory: true))
                        changed = true
                    } else if let mine, mine > (theirs ?? 0) + 1 {
                        try await upload(id, name, mine)
                    }
                }
                // A recording made here whose audio the Mac doesn't have yet.
                for name in here.files.keys.filter(FolderLibrary.isAudio) where there.files[name] == nil {
                    try await upload(id, name, here.files[name] ?? Date().timeIntervalSince1970)
                }
            case (nil, nil):
                continue
            }
            known.insert(id)
        }
        UserDefaults.standard.set(Array(known), forKey: Self.knownKey)
        return changed
    }
}
