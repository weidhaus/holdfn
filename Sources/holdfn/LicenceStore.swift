import CryptoKit
import Foundation

/// Where the licence record is kept.
///
/// A protocol rather than a direct keychain call so the gate can be checked
/// without one. `SecItemAdd` blocks indefinitely wherever there is no login
/// keychain — a CI runner, a sandboxed shell — and a check that hangs is
/// worse than a check nobody wrote.
protocol LicenceVault: Sendable {
    func read() -> LicenceRecord?
    /// `read`, telling no record from a keychain that would not answer.
    func lookup() -> LicenceLookup
    @discardableResult func write(_ record: LicenceRecord) -> Bool
    func clear()
}

extension LicenceVault {
    func lookup() -> LicenceLookup { read().map(LicenceLookup.found) ?? .absent }
}

/// What reading the vault found. A keychain that will not answer — locked,
/// securityd busy, errSecInteractionNotAllowed — is not "no licence".
enum LicenceLookup: Equatable {
    case found(LicenceRecord)
    /// Nothing stored, or a record that fails its seal.
    case absent
    case unreadable(OSStatus)

    var record: LicenceRecord? {
        if case .found(let record) = self { return record }
        return nil
    }

    var isUnreadable: Bool {
        if case .unreadable = self { return true }
        return false
    }
}

/// The encoded record, plus a checksum over the bytes as stored.
///
/// Tamper-*evident*: it catches a truncated write and a casual edit, and it
/// would not survive five minutes against somebody willing to find the salt
/// below in the binary. That is the right amount to spend. Nothing stored on
/// a machine the user controls is a defence — the defence is that Polar gets
/// asked again every week.
enum LicenceEnvelope {
    private struct Sealed: Codable {
        /// The encoded record as a string, so the checksum is over the exact
        /// bytes that were stored. Verifying a re-encoded model instead makes
        /// every added, removed or renamed field a seal break: the recomputed
        /// body stops matching, `open` returns nil, and a paying customer
        /// silently lands on the free tier after an update.
        let body: String
        let check: String
    }

    private static let saltedKey = SymmetricKey(
        data: SHA256.hash(data: Data("holdfn licence cache v1".utf8)))

    static func seal(_ record: LicenceRecord) -> Data? {
        guard let body = try? encoder.encode(record) else { return nil }
        return seal(body: body)
    }

    /// Seal bytes that are not necessarily what this build encodes.
    ///
    /// Exists for the selftest, which has to be able to build an envelope this
    /// build's `LicenceRecord` would never produce — one written by an older
    /// version, carrying a field since removed — to prove that opening it still
    /// works.
    ///
    /// Refuses anything that does not survive the `Data` -> `String` -> `Data`
    /// round trip, rather than sealing it anyway. What gets stored is `text`,
    /// so a MAC over `body` is only the right MAC while the two agree — and
    /// Foundation's `String(data:encoding:.utf8)` strips a leading UTF-8 BOM on
    /// Darwin, which is exactly what any byte source that is not `JSONEncoder`
    /// tends to hand you. Sealing it would write cleanly and then open as nil:
    /// Pro off, another activation spent. Fail closed instead.
    static func seal(body: Data) -> Data? {
        guard let text = String(data: body, encoding: .utf8), Data(text.utf8) == body
        else { return nil }
        return try? encoder.encode(Sealed(body: text, check: mac(body)))
    }

    static func open(_ data: Data) -> LicenceRecord? {
        guard let sealed = try? decoder.decode(Sealed.self, from: data) else { return nil }
        let body = Data(sealed.body.utf8)
        guard mac(body) == sealed.check else { return nil }
        return try? decoder.decode(LicenceRecord.self, from: body)
    }

    private static func mac(_ body: Data) -> String {
        Data(HMAC<SHA256>.authenticationCode(for: body, using: saltedKey))
            .map { String(format: "%02x", $0) }.joined()
    }

    /// Sorted keys so the same record always encodes to the same bytes. The
    /// checksum no longer depends on it — that is taken over whatever was
    /// stored, whatever order it is in — but a deterministic envelope is what
    /// makes the stored bytes comparable by eye and by a check, so keep it.
    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

/// The real vault: one keychain item, sealed.
struct KeychainVault: LicenceVault {
    /// Overridable so nothing in a test can reach the real licence.
    ///
    /// DEBUG only. An environment variable that redirects where the licence is
    /// read from and written to has no business in a shipped build: it is
    /// harmless while this is a plain user-level app, and stops being harmless
    /// the day one gains a login item or a privileged helper.
    var service: String = {
        #if DEBUG
            if let override = ProcessInfo.processInfo.environment["HOLDFN_LICENCE_SERVICE"],
                !override.isEmpty
            {
                return override
            }
        #endif
        return "com.holdfn.HoldFn.licence"
    }()

    func read() -> LicenceRecord? { lookup().record }

    func lookup() -> LicenceLookup {
        var lookup = query
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        return Self.lookup(status: SecItemCopyMatching(lookup as CFDictionary, &item), data: item as? Data)
    }

    /// Only "not found" is no licence; any other failure is the keychain's. Pure.
    static func lookup(status: OSStatus, data: Data?) -> LicenceLookup {
        switch status {
        case errSecSuccess: return data.flatMap(LicenceEnvelope.open).map(LicenceLookup.found) ?? .absent
        case errSecItemNotFound: return .absent
        default: return .unreadable(status)
        }
    }

    @discardableResult
    func write(_ record: LicenceRecord) -> Bool {
        guard let sealed = LicenceEnvelope.seal(record) else { return false }
        // Update in place, and add only when there is nothing to update.
        //
        // This used to delete and then add, which destroyed the licence
        // outright whenever the add failed — a locked keychain, a declined
        // prompt, errSecInteractionNotAllowed. The record was already gone by
        // then, so the user landed on the free tier with no key stored and
        // nothing on screen explaining why. Never delete a record you have not
        // replaced.
        let updated = SecItemUpdate(
            query as CFDictionary, [kSecValueData as String: sealed] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }

        var item = query
        item[kSecValueData as String] = sealed
        // Not synchronised to iCloud: an activation is a fact about *this* Mac,
        // and syncing it to a second one would make validate 404 on both.
        //
        // `kSecAttrAccessible` is set for intent, but note that macOS only
        // honours it for data-protection keychain items — without
        // `kSecUseDataProtectionKeychain` (which needs the keychain-access-group
        // entitlement and hides existing items) this lands in the legacy
        // keychain and the attribute is inert. A release signed with the
        // provisioning profile does use the data-protection keychain
        // (`Keychain`, holdfn#82), and there it holds.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func clear() {
        Keychain.delete(item)
    }

    private var query: [String: Any] { Keychain.scoped(item) }

    private var item: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "record",
        ]
    }
}

/// The keychain as the app reads it. A read the keychain will not answer
/// is tried again, then answered with the record this run read last: read
/// as nil, it turned Pro off and could tell a buyer their trial had ended.
/// After a failure, reads for `backoff` try once, unpaused, so a keychain
/// that stays shut does not stall the menu on every refresh.
final class SteadyVault: LicenceVault, @unchecked Sendable {
    let vault: LicenceVault
    let tries: Int
    let pause: TimeInterval
    static let backoff: TimeInterval = 60

    private let lock = NSLock()
    private var last: LicenceRecord?
    private var failedAt: Date?

    init(_ vault: LicenceVault, tries: Int = 3, pause: TimeInterval = 0.1) {
        self.vault = vault
        self.tries = tries
        self.pause = pause
    }

    func read() -> LicenceRecord? { lookup().record }

    func lookup() -> LicenceLookup {
        let shut = locked { failedAt }.map { Date().timeIntervalSince($0) < Self.backoff } ?? false
        let rounds = shut ? 1 : tries
        var status: OSStatus = 0
        for attempt in 1...rounds {
            switch vault.lookup() {
            case .found(let record):
                locked { (last, failedAt) = (record, nil) }
                return .found(record)
            case .absent:
                locked { (last, failedAt) = (nil, nil) }
                return .absent
            case .unreadable(let code):
                status = code
                if attempt < rounds { Thread.sleep(forTimeInterval: pause) }
            }
        }
        let known = locked {
            failedAt = Date()
            return last
        }
        if !shut {
            logStamped("licence: the keychain would not answer (\(status))" + (known == nil ? "" : " — the licence read before stands"))
        }
        return known.map(LicenceLookup.found) ?? .unreadable(status)
    }

    @discardableResult
    func write(_ record: LicenceRecord) -> Bool {
        let written = vault.write(record)
        if written { locked { last = record } }
        return written
    }

    func clear() {
        vault.clear()
        locked { last = nil }
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// Where a licence lives on this Mac, and what it entitles right now.
///
/// The one place that answers "can this machine use Pro features?", so the
/// answer cannot drift between the places that ask. Reading it never touches
/// the network: the cached record decides, and the network only ever updates
/// the cache, on a background task, at most once a week.
enum LicenceStore {
    /// The product this build is, sent in the activation's `meta` so an
    /// entry in the customer portal says which app claimed it.
    static let product = "holdfn"

    static let keychain: LicenceVault = SteadyVault(KeychainVault())

    // MARK: - Reading

    /// The stored record, or nil if there is none or it has been edited.
    ///
    /// A record that fails its checksum is treated as absent rather than as
    /// an error: it is read on every launch, and a mangled one must not stop
    /// the app.
    static func record(in vault: LicenceVault = keychain) -> LicenceRecord? {
        vault.read()
    }

    /// What this Mac may do right now. Never blocks, never calls out.
    static func entitlement(now: Date = Date(), in vault: LicenceVault = keychain) -> Entitlement {
        Entitlement.resolve(record: vault.read(), trialStarted: Trial.started(), now: now)
    }

    /// Everything worth saying about the current state, in the order a
    /// support email would want it. Empty when there is nothing wrong.
    static func diagnostics(now: Date = Date(), in vault: LicenceVault = keychain) -> [String] {
        diagnostics(for: vault.read(), now: now)
    }

    /// Split out from the accessor above so the whole message matrix can be
    /// exercised without a keychain.
    static func diagnostics(for stored: LicenceRecord?, now: Date = Date()) -> [String] {
        guard let stored else {
            return PolarConfig.isConfigured ? [] : [LicenceMessage.notConfigured]
        }
        var lines: [String] = []

        switch stored.lastOutcome {
        case .revoked, .notActivated:
            // While the refusal is unconfirmed Pro is still on, so saying it was
            // revoked would be both alarming and possibly wrong.
            if !stored.refusalIsConfirmed(now: now) {
                lines.append(LicenceMessage.refusalUnconfirmed)
            } else {
                lines.append(
                    stored.lastOutcome == .revoked
                        ? LicenceMessage.revoked : LicenceMessage.notActivated)
            }
        case .granted, .unreachable:
            if !PolarConfig.acceptedBenefitIDs.contains(stored.benefitID) {
                lines.append(LicenceMessage.unrecognisedBenefit)
            } else {
                let offline = stored.offlineDays(now: now)
                if offline >= PolarConfig.graceDays {
                    lines.append(LicenceMessage.graceExpired(lastGood: stored.lastValidated))
                } else if stored.lastOutcome == .unreachable {
                    lines.append(
                        LicenceMessage.offline(
                            lastGood: stored.lastValidated,
                            daysLeft: PolarConfig.graceDays - offline))
                }
            }
        }

        // Always reported, whatever else is true: a perpetual licence with an
        // expiry date on it is our configuration mistake, and we want to hear
        // about it rather than quietly work around it.
        if let expires = stored.expiresAt {
            lines.append(LicenceMessage.expiryMisconfigured(expires))
        }
        return lines
    }

    /// The offline sentence, but only once the grace cliff is close enough to be
    /// worth interrupting somebody about. Nil the rest of the time.
    ///
    /// The pane already says how many days are left to anybody who opens it.
    /// This is for the menu bar, which is where somebody with no reason to open
    /// the pane will see it — the point being that the cliff is visible *before*
    /// Pro goes off rather than explained afterwards.
    static func offlineWarning(now: Date = Date(), in vault: LicenceVault = keychain) -> String? {
        offlineWarning(for: vault.read(), now: now)
    }

    /// The licence's row among the menu's problems, or nil: the offline
    /// warning while Pro still works, and why it is off once it does not. A
    /// revoked licence and one past the offline limit used to say nothing in
    /// the menu at all.
    static func licenceProblem(for stored: LicenceRecord?, now: Date = Date())
        -> (id: String, title: String, detail: String)?
    {
        licenceProblem(for: stored, now: now, runsPro: RunPro.now)
    }

    /// The same, with this run's Pro passed in. A run that started with Pro
    /// keeps it until it ends, so while it does the row says that rather than
    /// "Pro is off" over features that are still working.
    static func licenceProblem(for stored: LicenceRecord?, now: Date, runsPro: Bool)
        -> (id: String, title: String, detail: String)?
    {
        if let warning = offlineWarning(for: stored, now: now) {
            return ("licence.offline", "Pro needs to reach Polar soon", warning)
        }
        guard let stored, let why = LicenceMessage.whyOff(stored, now: now) else { return nil }
        return ("licence.off", runsPro ? "Pro stays on until HoldFn restarts" : proIsOffTitle, why)
    }

    /// Called once at launch, after the entitlement is resolved: one
    /// notification on the first launch without Pro after a run with it —
    /// the trial over, or the licence no longer granting it. Remembered once
    /// it is said (`remembersPro`), so the next launch says nothing more
    /// (`ProEnded`); a quit before then, and the next launch says it.
    ///
    /// Waits for the launch's re-check first, however long it takes after
    /// launch stopped waiting for it: a Mac back online after a month gets
    /// Pro back from it (`refreshInBackground`), and must not be told Pro is
    /// off a second before. Then for macOS's answer on notifications, which
    /// arrives after launch: posted before it, the banner is dropped.
    @MainActor
    static func noteProEndedIfNeeded() {
        let check = launchCheck
        Task { @MainActor in
            await check?.value
            guard let runsPro = Relaunch.launchedWithPro else { return }
            let defaults = UserDefaults.standard
            let hadPro = defaults.object(forKey: ProEnded.ranWithPro) as? Bool
            let stored = keychain.lookup()
            let notice = proEndedNotice(
                stored, hadPro: hadPro, runsPro: runsPro, trialStarted: Trial.started(), now: Date())
            if let notice {
                let asked = Date()
                while Notifications.isUndecided, Date().timeIntervalSince(asked) < Health.undecidedCap {
                    try? await Task.sleep(for: .seconds(1))
                }
                notifyUser(title: notice.title, body: notice.body)
            }
            // Unread, this run's Pro says nothing about the licence: the
            // next launch that reads it compares with the last that did.
            if !stored.isUnreadable, remembersPro(noticed: notice != nil, undecided: Notifications.isUndecided) {
                defaults.set(runsPro, forKey: ProEnded.ranWithPro)
            }
        }
    }

    /// `ProEnded.atLaunch` — but nothing while the keychain will not say
    /// whether there is a licence: never "your trial has ended" to somebody
    /// who may have paid. Pure.
    static func proEndedNotice(
        _ stored: LicenceLookup, hadPro: Bool?, runsPro: Bool, trialStarted: Date?, now: Date
    ) -> ProEnded.Notice? {
        guard !stored.isUnreadable else { return nil }
        return ProEnded.atLaunch(hadPro: hadPro, runsPro: runsPro, record: stored.record, trialStarted: trialStarted, now: now)
    }

    /// The licence and the trial, as the menu's rows read them. No trial
    /// while the keychain will not answer: its "trial ended" would be said
    /// over a licence it may hold.
    static func stored(
        in vault: LicenceVault = keychain, trialStarted: () -> Date? = { Trial.started() }
    ) -> (record: LicenceRecord?, trialStarted: Date?) {
        let stored = vault.lookup()
        return (stored.record, stored.isUnreadable ? nil : trialStarted())
    }

    /// Whether this launch's Pro is written down for the next to compare
    /// with: at once when there was nothing to say; after the notice
    /// otherwise, once macOS has answered — posted with notifications
    /// allowed, or refused, which a later launch would not change. Still
    /// unanswered, the notice went nowhere. Pure.
    static func remembersPro(noticed: Bool, undecided: Bool) -> Bool {
        !noticed || !undecided
    }

    /// Split out from the accessor above for the same reason `diagnostics` is:
    /// so the boundary can be checked without a keychain.
    static func offlineWarning(for stored: LicenceRecord?, now: Date = Date()) -> String? {
        // Only while Pro is still on. Once it is off the record has fallen out
        // of grace and `diagnostics` has a sentence that says so instead.
        guard let stored, stored.grantsPro(now: now) else { return nil }
        let left = PolarConfig.graceDays - stored.offlineDays(now: now)
        guard left <= PolarConfig.graceWarningDays else { return nil }
        return LicenceMessage.offline(lastGood: stored.lastValidated, daysLeft: left)
    }

    // MARK: - Writing

    @discardableResult
    static func save(_ stored: LicenceRecord, in vault: LicenceVault = keychain) -> Bool {
        vault.write(stored)
    }

    static func remove(in vault: LicenceVault = keychain) {
        vault.clear()
    }

    /// Free this Mac's activation at Polar, so the key can go on another Mac
    /// without this one counting against its limit. Remove Licence calls it
    /// before clearing the record, and clears it whatever the answer.
    static func deactivate(
        _ stored: LicenceRecord, transport: PolarTransport = PolarURLSessionTransport()
    ) async -> PolarDeactivateResult {
        await PolarClient(transport: transport).deactivate(key: stored.key, activationID: stored.activationID)
    }

    // MARK: - Talking to Polar

    enum ActivationFailure: Error, Equatable {
        /// Polar said no. The message says what that probably means.
        case refused(String)
        /// Polar said nothing. Nothing has changed on this Mac.
        case unreachable(String)

        var message: String {
            switch self {
            case .refused(let text), .unreachable(let text): return text
            }
        }
    }

    /// Activate a key on this Mac, then immediately validate it.
    ///
    /// Two calls rather than one because every field the app shows — the
    /// benefit, the customer's name and email, the licence's creation date —
    /// is defined by the validate response. Filling the record from one place
    /// means one parser to get right instead of two that can disagree.
    static func activate(
        key rawKey: String,
        label: String = PolarConfig.deviceLabel,
        version: String = PolarConfig.appVersion,
        transport: PolarTransport = PolarURLSessionTransport(),
        vault: LicenceVault = keychain,
        configured: Bool = PolarConfig.isConfigured,
        now: Date = Date()
    ) async -> Result<LicenceRecord, ActivationFailure> {
        // Refused here rather than by sending a request that can only fail:
        // reporting Polar's answer about an organisation that does not exist
        // would read as though the user had mistyped something.
        guard configured else { return .failure(.refused(LicenceMessage.notConfigured)) }
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return .failure(.refused(LicenceMessage.keyNotFound)) }

        let client = PolarClient(transport: transport)
        let activationID: String
        switch await client.activate(key: key, label: label, app: product, version: version) {
        case .activated(let id): activationID = id
        case .refused(.forbidden): return .failure(.refused(LicenceMessage.activationRefused))
        case .refused(.notFound): return .failure(.refused(LicenceMessage.keyNotFound))
        case .unreachable(let why): return .failure(.unreachable(couldNotReach(why)))
        }

        switch await client.validate(key: key, activationID: activationID) {
        case .granted(let validation):
            // The label as sent, not `PolarConfig.deviceLabel` as read back
            // later: the field is editable, and the pane has to be able to show
            // what the customer portal will actually say.
            let stored = LicenceRecord.make(
                key: key, activationID: activationID, validation: validation, label: label,
                now: now)
            guard PolarConfig.acceptedBenefitIDs.contains(stored.benefitID) else {
                return .failure(.refused(LicenceMessage.unrecognisedBenefit))
            }
            // Checked, not discarded. Reporting success on a write that failed
            // told the user they were activated while storing nothing — and the
            // activation had already been spent against their limit, so the
            // obvious response of pasting the key again burned another one.
            guard vault.write(stored) else {
                return .failure(.refused(LicenceMessage.couldNotSave))
            }
            return .success(stored)
        case .refused(.notFound): return .failure(.refused(LicenceMessage.revoked))
        case .refused(.forbidden): return .failure(.refused(LicenceMessage.notActivated))
        case .unreachable(let why), .bug(let why):
            return .failure(.unreachable(couldNotReach(why)))
        }
    }

    /// Re-check the stored licence if it is time to, and record the answer.
    ///
    /// Returns the entitlement afterwards. Safe to call on every launch: with
    /// a working licence it makes at most one request a week, and with no
    /// licence at all it makes none.
    ///
    /// Says nothing when Pro goes off. Pro is decided per run, so it goes off
    /// at the next launch, and `noteProEndedIfNeeded` says so then, once —
    /// this used to post "Pro is off" here as well, over a run that still had
    /// it, and the next launch would have said it again.
    @discardableResult
    static func refreshIfDue(
        transport: PolarTransport = PolarURLSessionTransport(),
        vault: LicenceVault = keychain,
        now: Date = Date(),
        force: Bool = false,
        // Injectable, so a check does not depend on whether the machine
        // running it happens to have a live trial of its own.
        trialStarted: Date? = Trial.started()
    ) async -> Entitlement {
        guard let before = vault.read() else {
            return Entitlement.resolve(record: nil, trialStarted: trialStarted, now: now)
        }
        var stored = before

        // The anchor moves whether or not a check happens, so a Mac simply
        // switched off for a month still spends that month of grace.
        stored.observe(now)
        let checks = force || stored.isDueForCheck(now: now)
        if checks {
            let client = PolarClient(transport: transport)
            let result = await client.validate(key: stored.key, activationID: stored.activationID)
            stored.apply(result, now: now)
        }

        // Re-read before writing. This function can spend ten seconds on the
        // network, and `activate` may have stored a different licence in that
        // window — a background refresh that wrote `before` back on top of it
        // would undo the activation the user just performed, revoked state and
        // all. One narrow check rather than a lock, because these are the only
        // two writers; if a third ever appears, put them behind one gate.
        let current = vault.read()
        guard current?.activationID == before.activationID else {
            return Entitlement.resolve(record: current, trialStarted: trialStarted, now: now)
        }
        // Only write when Polar was asked, or the anchor has moved a day: it
        // moves at every call, hourly, and a keychain write that does not need
        // to happen is a failure mode that does not need to exist. A clock
        // wound back within the day unwritten gains that day at most.
        if checks || stored.clockAnchor.timeIntervalSince(before.clockAnchor) >= 86_400 { vault.write(stored) }
        return Entitlement.resolve(record: stored, trialStarted: trialStarted, now: now)
    }

    /// Kick a re-check off without waiting for it.
    ///
    /// The UI renders the cached entitlement immediately and this updates it
    /// underneath; nothing the user can press waits on the network. A check
    /// that finds the licence good again turns Pro on for this run there and
    /// then, as an activation does — at launch as well, when the answer comes
    /// after `Run.settleLicence` has stopped waiting for it. The semaphore is
    /// signalled once the answer is stored, for that wait.
    @MainActor
    @discardableResult
    static func refreshInBackground(priority: TaskPriority = .utility) -> DispatchSemaphore {
        let stored = DispatchSemaphore(value: 0)
        launchCheck = Task.detached(priority: priority) {
            // A keychain still shut at login is asked again for a minute:
            // once it reads, Pro turns on for this run.
            var waits = 0
            while waits < 12, keychain.lookup().isUnreadable {
                waits += 1
                try? await Task.sleep(for: .seconds(5))
            }
            let after = await refreshIfDue()
            stored.signal()
            await turnOnProForThisRun(after.allowsPro)
        }
        return stored
    }

    /// The launch's re-check, for `noteProEndedIfNeeded` to wait on.
    @MainActor private static var launchCheck: Task<Void, Never>?

    /// Pro, on for this run from the moment the licence grants it: a key
    /// just activated, or a re-check that found the licence good again. Every
    /// take reads it as it starts (`TakeSession`), so there is nothing to
    /// restart. Only ever on — Pro that ends mid-run stays until the next
    /// launch, rather than taking dictation apart under somebody.
    ///
    /// Nothing for a process that is not the daemon, which has no run.
    /// `remember` keeps, for the next launch, that this run had Pro
    /// (`ProEnded`): one without it then says so.
    @MainActor
    static func turnOnProForThisRun(
        _ granted: Bool, remember: (Bool) -> Void = { UserDefaults.standard.set($0, forKey: ProEnded.ranWithPro) }
    ) {
        guard granted, Relaunch.launchedWithPro == false else { return }
        Relaunch.launchedWithPro = true
        remember(true)
    }

    /// The title on the notification the licence path posts and on the menu's
    /// row. Names what happened rather than the app, because the body is the
    /// explanation and a notification is read title-first.
    static let proIsOffTitle = "HoldFn Pro is off"

    static func couldNotReach(_ why: String) -> String {
        "Could not reach Polar (\(why)). Nothing has changed — try again when this Mac is online."
    }
}
