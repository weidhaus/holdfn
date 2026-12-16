import Foundation
import Observation

/// Settings › Your Mac: whether HoldFn or Meetfacts on the owner's Mac does
/// the work (`MacLink.swift`), and the Macs paired by their QR code.
///
/// Off until a Mac is paired. When Available (the default once one is): the
/// Mac transcribes, and summarises if it can, whenever it can be reached;
/// otherwise this iPhone does, as it always has. Mac Only: recordings wait
/// for the Mac. A pairing's key is a secret: the Keychain, this device only.
enum MacMode: String, CaseIterable, Identifiable, Sendable {
    case off, whenAvailable, only

    var id: String { rawValue }

    var name: String {
        switch self {
        case .off: "Off"
        case .whenAvailable: "When Available"
        case .only: "Mac Only"
        }
    }
}

@MainActor @Observable
final class MacLinkStore {
    static let shared = MacLinkStore()

    enum State: Equatable {
        case checking
        case ready(MacLink.Welcome)
        case unreachable(String)
    }

    private(set) var pairings: [MacLink.Pairing] = []
    /// Each pairing's last check, by id.
    private(set) var states: [String: State] = [:]

    var mode: MacMode {
        didSet { if !isFixture { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeKey) } }
    }

    /// What the Mac's settings page shows as the last iPhone.
    nonisolated static let device = "iPhone"

    private static let modeKey = "macMode"
    private static let account = "mac-link", service = "com.holdfn.HoldFn.maclink"
    @ObservationIgnored private var isFixture = false

    private init() {
        let defaults = UserDefaults.standard
        mode = defaults.string(forKey: Self.modeKey).flatMap(MacMode.init) ?? .off
        pairings = Keychain.key(Self.account, service: Self.service)
            .flatMap { try? JSONDecoder().decode([MacLink.Pairing].self, from: Data($0.utf8)) } ?? []
        if pairings.isEmpty { mode = .off }
    }

    // MARK: For the engine

    /// The Mac transcribes this recording, or tries to first.
    var transcribesOnMac: Bool { mode != .off && !pairings.isEmpty }

    /// Paired Macs that may transcribe, the ones last seen first.
    var transcribers: [MacLink.Pairing] {
        pairings.filter { can(.transcribe, $0) != false }.sorted { ready($0) && !ready($1) }
    }

    /// A Mac that writes summaries (Meetfacts). Settings › Summaries decides
    /// whether it is used: Automatic or Your Mac.
    var summariser: MacLink.Pairing? {
        guard mode != .off else { return nil }
        return pairings.first { can(.summarise, $0) == true } ?? pairings.first { $0.app == .meetfacts && can(.summarise, $0) == nil }
    }

    /// nil: not known yet.
    private func can(_ ability: MacLink.Ability, _ pairing: MacLink.Pairing) -> Bool? {
        guard case .ready(let welcome)? = states[pairing.id] else { return nil }
        return welcome.can.contains(ability)
    }

    private func ready(_ pairing: MacLink.Pairing) -> Bool {
        if case .ready? = states[pairing.id] { true } else { false }
    }

    /// After a job: what the Mac said about itself, or that it was away.
    func noteReached(_ pairing: MacLink.Pairing, _ welcome: MacLink.Welcome?) {
        if let welcome { states[pairing.id] = .ready(welcome) }
    }

    func noteUnreachable(_ pairing: MacLink.Pairing, _ error: Error) {
        states[pairing.id] = .unreachable(error.localizedDescription)
    }

    // MARK: Settings

    /// A scanned or pasted code. Pairing again with the same Mac app (after
    /// Reset Pairing there) replaces the old one.
    @discardableResult
    func pair(_ pairing: MacLink.Pairing) -> Bool {
        pairings.removeAll { $0.id == pairing.id || ($0.app == pairing.app && $0.name == pairing.name) }
        pairings.append(pairing)
        save()
        if mode == .off { mode = .whenAvailable }
        Task { await check(pairing) }
        return true
    }

    func remove(_ pairing: MacLink.Pairing) {
        pairings.removeAll { $0.id == pairing.id }
        states[pairing.id] = nil
        save()
        if pairings.isEmpty { mode = .off }
    }

    /// Settings' look at every paired Mac.
    func checkAll() async {
        await withTaskGroup(of: Void.self) { group in
            for pairing in pairings { group.addTask { await self.check(pairing) } }
        }
    }

    func check(_ pairing: MacLink.Pairing) async {
        guard !isFixture else { return }
        // A Mac that answered keeps its green dot while it is asked again: no flicker.
        if case .ready? = states[pairing.id] {} else { states[pairing.id] = .checking }
        do {
            let welcome = try await LinkClient.check(pairing, device: Self.device)
            states[pairing.id] = .ready(welcome)
            // Its addresses now, for the next time Bonjour can't find it.
            if welcome.hosts != pairing.hosts, let index = pairings.firstIndex(where: { $0.id == pairing.id }) {
                pairings[index].hosts = welcome.hosts
                save()
            }
        } catch {
            states[pairing.id] = .unreachable(error.localizedDescription)
        }
    }

    private func save() {
        guard !isFixture else { return }
        let text = (try? JSONEncoder().encode(pairings)).map { String(decoding: $0, as: UTF8.self) }
        try? Keychain.setKey(pairings.isEmpty ? nil : text, account: Self.account, service: Self.service)
    }

    /// `-HoldFnFixture macPaired`: a Meetfacts on "Studio" that can do it all.
    func showFixture() {
        isFixture = true
        let pairing = MacLink.Pairing(id: "0123456789abcdef", key: Data(count: 32), app: .meetfacts, name: "Studio",
                                      hosts: ["192.168.1.20"], port: MacLink.App.meetfacts.defaultPort)
        // HoldFn on the same Mac, paired by the same code: one row.
        let holdfn = MacLink.Pairing(id: "fedcba9876543210", key: Data(count: 32), app: .holdfn, name: "Studio",
                                     hosts: ["192.168.1.20"], port: MacLink.App.holdfn.defaultPort)
        pairings = [holdfn, pairing]
        states[holdfn.id] = .ready(MacLink.Welcome(app: .holdfn, name: "Studio", version: "1.2.38", can: [.transcribe],
                                                   model: "Parakeet Multilingual", hosts: holdfn.hosts))
        states[pairing.id] = .ready(MacLink.Welcome(app: .meetfacts, name: "Studio", version: "1.4.0",
                                                    can: [.transcribe, .speakers, .summarise, .sync], model: "Parakeet v3",
                                                    hosts: pairing.hosts))
        mode = .whenAvailable
    }
}
