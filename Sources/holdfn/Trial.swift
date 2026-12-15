import Foundation

/// The 30-day trial, stored in two places.
///
/// No account, no email, no sign-up: the trial starts because the app opened.
/// That is a deliberate product decision, and it means the start date is the
/// only thing standing between a fresh install and unlimited Pro — so it is
/// written both to Application Support and to the keychain, and the *earlier*
/// of the two wins. Dragging the app to the Trash takes the first with it and
/// leaves the second.
///
/// A determined person can still clear both. That is accepted: every offline
/// scheme has this property, the alternative is a server, and the people who
/// would bother were never going to pay.
enum Trial {
    static let days = 30

    /// Overridable so tests never touch the real trial — clobbering it would
    /// silently hand this Mac another thirty days, or take them away.
    ///
    /// DEBUG only, and this one matters more than the service names below: it is
    /// an arbitrary filesystem path the app then reads *and writes*. Nobody can
    /// set the environment of a process they do not already own, so the realistic
    /// impact today is nil — but an env-controlled write path is exactly the
    /// thing that stops being harmless the day this app gains a helper.
    static var supportURL: URL {
        #if DEBUG
            if let override = ProcessInfo.processInfo.environment["HOLDFN_TRIAL"],
                !override.isEmpty
            {
                return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
            }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/HoldFn/trial")
    }

    static var keychainService: String {
        #if DEBUG
            if let override = ProcessInfo.processInfo.environment["HOLDFN_TRIAL_SERVICE"],
                !override.isEmpty
            {
                return override
            }
        #endif
        return "com.holdfn.HoldFn.trial"
    }

    /// When the trial began, as the days left are counted from it, or nil
    /// if it never has.
    ///
    /// The earlier of the two records: a reinstall writes a new file beside a
    /// keychain item that remembers the first run, and the older date is the
    /// true one. With the clock set back past the latest time HoldFn has seen
    /// (`seen`), earlier still by as much, so the days counted to now are
    /// those counted to then: setting the clock back buys no trial.
    static func started(now: Date = Date()) -> Date? {
        recorded().map { counted(from: $0, seen: seen(), now: now) }
    }

    private static func recorded() -> Date? {
        [fileDate(), keychainDate()].compactMap { $0 }.min()
    }

    /// `start`, moved back by how far `now` is behind `seen`. Pure.
    static func counted(from start: Date, seen: Date?, now: Date) -> Date {
        guard let seen, seen > now else { return start }
        return start.addingTimeInterval(-seen.timeIntervalSince(now))
    }

    /// The latest time this Mac's clock has shown HoldFn, kept beside the
    /// trial's file: a mark that only moves forward. Kept by Uninstall, as
    /// the trial is.
    ///
    /// ponytail: a launch while the clock is far ahead, put right after,
    /// still ends the trial for good (support deletes `trial-seen`); ask
    /// Polar for the time if that is ever seen.
    static var seenURL: URL { supportURL.deletingLastPathComponent().appendingPathComponent("trial-seen") }

    /// How far the date may run ahead of the continuous clock within one
    /// run (`Launch`): a time server's correction, not a jump.
    static let drift: TimeInterval = 10 * 60

    /// Seconds on a clock that keeps counting through sleep and that setting
    /// the date does not move.
    static func continuousNow() -> TimeInterval {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// This run's first look at the date, and the continuous clock then.
    /// Only that look may move the mark far: after it, the date the mark
    /// takes is at most that one plus the time truly gone by, and `drift`.
    /// A clock set ahead for a minute while HoldFn runs moves it by a minute.
    final class Launch: @unchecked Sendable {
        static let shared = Launch()
        private let lock = NSLock()
        private var first: (date: Date, continuous: TimeInterval)?

        /// `now`, no later than the first look allows.
        func cap(_ now: Date, continuous: TimeInterval) -> Date {
            lock.withLock {
                guard let first else {
                    first = (now, continuous)
                    return now
                }
                return min(now, first.date + (continuous - first.continuous) + Trial.drift)
            }
        }
    }

    static func seen(at url: URL = seenURL) -> Date? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return ISO8601DateFormatter().date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// At launch and from the minute check: the mark moved up to `now`, as
    /// far as this run's clock allows (`Launch`), written once an hour at
    /// most, never moved back.
    static func observe(
        now: Date = Date(), at url: URL = seenURL, continuous: TimeInterval = continuousNow(), launch: Launch = .shared
    ) {
        let now = launch.cap(now, continuous: continuous)
        if let seen = seen(at: url), now.timeIntervalSince(seen) < 3_600 { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(ISO8601DateFormatter().string(from: now).utf8).write(to: url, options: .atomic)
    }

    /// Begin the trial if it has not begun, and repair a half-missing record.
    ///
    /// Idempotent, and safe to call on every launch. Writing both sides every
    /// time is what puts the keychain item back after the app was deleted and
    /// reinstalled — without it, the second install would start over.
    @discardableResult
    static func startIfNeeded(now: Date = Date()) -> Date {
        // Whole seconds, because that is all the stored form keeps. Returning
        // the sub-second `now` would hand back a date that never equals what
        // the next read produces.
        let begin = recorded() ?? Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
        if fileDate() != begin { writeFile(begin) }
        if keychainDate() != begin { writeKeychain(begin) }
        observe(now: now)
        return begin
    }

    /// Whole days left, floored at zero. Never negative: "−4 days left" is not
    /// a thing anyone needs to read.
    ///
    /// Counted in real elapsed time by `Elapsed.days`, not in local calendar
    /// days — see the note there for why a trial crossing a DST change used
    /// to be a day out. The same function measures the licence's offline
    /// grace window, so the two can no longer disagree.
    static func daysLeft(from start: Date, now: Date = Date()) -> Int {
        max(0, days - Elapsed.days(from: start, to: now))
    }

    // MARK: - Application Support

    private static func fileDate() -> Date? {
        guard let text = try? String(contentsOf: supportURL, encoding: .utf8) else { return nil }
        return ISO8601DateFormatter().date(from: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func writeFile(_ date: Date) {
        let url = supportURL
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(ISO8601DateFormatter().string(from: date).utf8).write(to: url, options: .atomic)
    }

    // MARK: - Keychain

    private static func query() -> [String: Any] { Keychain.scoped(item()) }

    private static func item() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: "start",
        ]
    }

    private static func keychainDate() -> Date? {
        var lookup = query()
        lookup[kSecReturnData as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(lookup as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data, let text = String(data: data, encoding: .utf8)
        else { return nil }
        return ISO8601DateFormatter().date(from: text)
    }

    private static func writeKeychain(_ date: Date) {
        let value = Data(ISO8601DateFormatter().string(from: date).utf8)
        // Update in place, add only if there is nothing there. Same reasoning as
        // `KeychainVault.write`: deleting first means a failed add leaves nothing
        // behind, and here that silently restarts somebody's trial.
        let updated = SecItemUpdate(
            query() as CFDictionary, [kSecValueData as String: value] as CFDictionary)
        guard updated == errSecItemNotFound else { return }
        var item = query()
        item[kSecValueData as String] = value
        // Not synchronised to iCloud: it is a date, but it is this Mac's date.
        // On `kSecAttrAccessible` being inert in the legacy keychain, see the
        // note in `KeychainVault.write`.
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(item as CFDictionary, nil)
    }

    /// Only for tests and for `holdfn licence --reset-trial-for-testing`.
    static func erase() {
        try? FileManager.default.removeItem(at: supportURL)
        Keychain.delete(item())
    }
}
