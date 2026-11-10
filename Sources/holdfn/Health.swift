import Foundation

/// What is wrong with HoldFn right now, and the one way the person hears of it.
///
/// Finding out much later that dictation has been typing nothing is the
/// failure this exists to prevent, so nothing here waits for the menu to be
/// opened. Each problem, keyed by id ("take.failed", "doctor.accessibility",
/// …), is in the menu from the moment it is raised until it clears. The alert
/// — a notification — is rationed, because an alert for every flicker is how
/// people learn to ignore them: a month of a dongle dropping one take in 25
/// came to 159 banners, a workday in Terminal with Secure Keyboard Entry to 30.
///
/// - A few problems are the menu's alone (`menuOnly`).
/// - Any other alerts when raised, unless it alerted within `repeatAfter` —
///   or, a take blocked by secure input, today for the same app. That is
///   remembered on disk (`AlertLedger`): HoldFn restarts for every update,
///   and a cooldown kept in memory started over each time.
/// - Not while the welcome window is up, nor while macOS has not answered
///   whether HoldFn may post — for at most `undecidedCap` after launch, so a
///   prompt nobody answers does not hold it for good. Held, it is decided
///   when `releaseDeferred` runs, if it is still there.
/// - Its end is not news: the row goes, and its banner is taken back. One
///   notification per problem, under its id, so a new one replaces the last.
@MainActor
final class Health {
    struct Problem: Equatable {
        let id: String
        var text: String
        var detail: String?
        /// The alert's title, which a raise may word differently from the menu.
        var title: String
        let since: Date
        /// Its alert went out.
        var announced = false
        /// Whether it alerts is decided: when raised, or when a hold ends.
        var decided = false
    }

    /// One notification.
    struct Alert: Equatable {
        let title: String
        let body: String
        /// The notification category, which carries the action buttons.
        var category: String?
        /// Posted even while a take's microphone is open (`Banners`).
        var duringTake = false
        /// The notification's identifier: a problem's id, so its next alert
        /// replaces this one and its clear withdraws it. nil for a one-off.
        var id: String?
    }

    /// The least time between two alerts for one problem.
    nonisolated static let repeatAfter: TimeInterval = 6 * 3_600
    /// How long an unanswered notification prompt holds alerts, from launch.
    /// After it the banner may be dropped by macOS; the menu carries it.
    static let undecidedCap: TimeInterval = 2 * 60
    /// "Open Mic Check" (Notifications.prepare), on the take problems a
    /// microphone can explain. Not `take.secureInput` — another app blocking
    /// the typing — nor anything else a take may one day report.
    nonisolated static let takeFailedCategory = "holdfn.take-failed"

    nonisolated static func category(for id: String) -> String? {
        ["take.failed", "take.standIn"].contains(id) ? takeFailedCategory : nil
    }

    /// Active problems, oldest first.
    private(set) var problems: [Problem] = []
    var onChange: (() -> Void)?
    /// The welcome window is on screen.
    var onboardingVisible: () -> Bool = { false }
    /// macOS has not answered whether HoldFn may post notifications.
    var notificationsUndecided: () -> Bool = { false }

    private let alert: (Alert) -> Void
    private let withdraw: (String) -> Void
    private let ledger: AlertLedger
    private let now: () -> Date
    /// When macOS was asked whether HoldFn may post, for `undecidedCap`:
    /// launch, or the welcome window's close on a first run.
    private var asked: Date
    /// One-off notices (not problems) that arrived while alerts were held.
    private var notices: [Alert] = []

    init(
        now: @escaping () -> Date = { Date() }, alert: @escaping (Alert) -> Void = { Health.deliver($0) },
        withdraw: @escaping (String) -> Void = { Notifications.withdraw($0) }, ledger: AlertLedger = .shared
    ) {
        self.now = now
        self.alert = alert
        self.withdraw = withdraw
        self.ledger = ledger
        asked = now()
    }

    /// The notification prompt went up just now: the cap counts from here.
    func notificationPromptShown() { asked = now() }

    /// Alerts wait; see the type's note.
    var isHolding: Bool {
        onboardingVisible()
            || (notificationsUndecided() && now().timeIntervalSince(asked) < Self.undecidedCap)
    }

    /// Raise `id`, or update its wording without alerting again — unless
    /// the update is news of its own (`ledgerKey`): another app blocking a
    /// take is decided again.
    func report(_ id: String, _ text: String, title: String? = nil, detail: String? = nil) {
        if let i = problems.firstIndex(where: { $0.id == id }) {
            guard problems[i].text != text || problems[i].detail != detail else { return }
            let news = Self.ledgerKey(id, text: text) != Self.ledgerKey(id, text: problems[i].text)
            problems[i].text = text
            problems[i].detail = detail
            if news {
                problems[i].title = title ?? "HoldFn — \(text)"
                problems[i].decided = false
                if !isHolding { decide(&problems[i]) }
            }
            onChange?()
            return
        }
        var problem = Problem(id: id, text: text, detail: detail, title: title ?? "HoldFn — \(text)", since: now())
        if !isHolding { decide(&problem) }
        logStamped("problem: \(text)\(problem.decided && !problem.announced ? " (in the menu only)" : "")")
        problems.append(problem)
        onChange?()
    }

    /// Drop `id`, and take back its banner: every time, so one an earlier
    /// launch posted goes too; taking back one that is not there does
    /// nothing. `resolved`, the words its end was once announced with, is
    /// no longer said: the row going is the news.
    func clear(_ id: String, resolved: String? = nil) {
        withdraw(id)
        guard let i = problems.firstIndex(where: { $0.id == id }) else { return }
        let gone = problems.remove(at: i)
        logStamped("resolved: \(gone.text)")
        onChange?()
    }

    /// On the minute timer, and when a hold ends: decide what was held back
    /// and is still here.
    func releaseDeferred() {
        guard !isHolding else { return }
        for i in problems.indices where !problems[i].decided { decide(&problems[i]) }
        notices.forEach(alert)
        notices.removeAll()
    }

    /// Something that happened rather than something wrong — a crash before
    /// this launch — under the same hold.
    func notify(title: String, body: String) {
        let notice = Alert(title: title, body: body)
        if isHolding { notices.append(notice) } else { alert(notice) }
    }

    /// Alert, unless the menu alone carries it or it alerted too lately.
    private func decide(_ problem: inout Problem) {
        problem.decided = true
        let at = now()
        let key = Self.ledgerKey(problem.id, text: problem.text)
        guard !Self.menuOnly(problem.id), Self.mayAlert(problem.id, last: ledger.last(key), now: at) else { return }
        ledger.record(key, at: at)
        problem.announced = true
        alert(Alert(
            title: problem.title, body: problem.detail ?? problem.text,
            category: Self.category(for: problem.id), duringTake: Self.saysDuringTake(problem.id), id: problem.id))
    }

    /// What the ledger remembers it by: the id, and for a blocked take the
    /// app blocking it, which its text names.
    nonisolated static func ledgerKey(_ id: String, text: String) -> String {
        id == "take.secureInput" ? "\(id) \(text)" : id
    }

    /// Whether a problem that last alerted at `last` may alert at `now`: a
    /// take blocked by secure input once a day, anything else once per
    /// `repeatAfter`. A clock set back since is no reason to stay quiet. Pure.
    nonisolated static func mayAlert(_ id: String, last: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard let last, last <= now else { return true }
        return id == "take.secureInput"
            ? !calendar.isDate(last, inSameDayAs: now) : now.timeIntervalSince(last) >= repeatAfter
    }

    /// The one alert that does not wait for a take's microphone to close:
    /// microphone access gone. The take open is recording silence, so the
    /// person is talking to nothing and needs telling now — and that same
    /// microphone cannot hear the banner read out. Everything else can
    /// wait for the take: Accessibility gone still leaves its words on the
    /// clipboard, and an earlier take's failure is the pill's to tell.
    nonisolated static func saysDuringTake(_ id: String) -> Bool {
        id == "doctor.microphone"
    }

    /// What the menu bar's tooltip says: the oldest problem, and how many more.
    var summary: String? {
        guard let first = problems.first else { return nil }
        return problems.count > 1 ? "\(first.text) (+\(problems.count - 1) more)" : first.text
    }

    static func deliver(_ alert: Alert) {
        notifyUser(
            title: alert.title, body: alert.body, category: alert.category, duringTake: alert.duringTake, id: alert.id)
    }
}

/// When each alert last went out, kept on disk so a relaunch does not start
/// the count over. `{key: date}` in one small file, written whole, owner-only
/// and atomically (`PrivateFile`); one that will not read is an empty ledger,
/// which costs an alert at most. Health keys it by problem, Updater by version.
@MainActor
final class AlertLedger {
    nonisolated static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HoldFn/alerts.json")
    static let shared = AlertLedger(url: url)

    /// Entries kept, the newest: what falls off is long past mattering.
    nonisolated static let limit = 64

    /// nil: in memory only.
    let url: URL?
    private var dates: [String: Date] = [:]

    init(url: URL?) {
        self.url = url
        guard let url, let data = try? Data(contentsOf: url) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let dates = try? decoder.decode([String: Date].self, from: data) {
            self.dates = dates
        } else {
            logStamped("alert ledger unreadable — starting it again")
        }
    }

    func last(_ key: String) -> Date? { dates[key] }

    /// Not after Uninstall has removed it.
    func record(_ key: String, at date: Date) {
        dates[key] = date
        if dates.count > Self.limit {
            dates = Dictionary(uniqueKeysWithValues: dates.sorted { $0.value > $1.value }.prefix(Self.limit).map { ($0.key, $0.value) })
        }
        guard let url, !Uninstall.done else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .sortedKeys
        do {
            try PrivateFile.write(encoder.encode(dates), to: url)
        } catch {
            logStamped("alert ledger not written: \(error)")
        }
    }
}

/// Proof of life on disk, so a launch can say holdfn was gone.
///
/// Rewritten every minute and marked clean on every orderly quit — the menu,
/// Sparkle and logout all go through `NSApp.terminate`. A launch that finds it
/// unclean means the last run crashed or was killed — the reopen crash that
/// took dictation down three times said so nowhere.
enum Heartbeat {
    struct Beat: Codable, Equatable {
        var at: Date
        var clean: Bool
    }

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/holdfn/heartbeat.json")

    /// Nothing after Uninstall has removed it: neither the minute check nor
    /// the quit writes it back.
    static func write(_ beat: Beat, to url: URL = url) {
        guard !Uninstall.done else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(beat).write(to: url, options: .atomic)
        } catch {
            logStamped("heartbeat write failed: \(error)")
        }
    }

    static func read(from url: URL = url) -> Beat? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(Beat.self, from: $0) }
    }

    /// What to tell the person about the previous run, or nil if it ended in
    /// order — or if the Mac itself went down since its last beat: power
    /// lost, a kernel panic, a forced restart. That was not HoldFn crashing,
    /// and the person already knows. `bootedAt` nil (unknown) says it.
    static func uncleanExit(_ beat: Beat?, bootedAt: Date? = bootTime()) -> String? {
        guard let beat, !beat.clean else { return nil }
        if let bootedAt, bootedAt > beat.at { return nil }
        let when = beat.at.formatted(.dateTime.weekday().hour().minute())
        return "It was last seen running at \(when) and has restarted. Dictation is available again."
    }

    /// When this Mac started (`kern.boottime`), or nil if it will not say.
    static func bootTime() -> Date? {
        var mib = [CTL_KERN, KERN_BOOTTIME]
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctl(&mib, 2, &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(boot.tv_sec) + Double(boot.tv_usec) / 1_000_000)
    }
}

// Round 9 contract. The shell half fills these in; the daemon half reports `modelUnknownID`.
extension Health {
    /// A stored model id this build doesn't know: the daemon fell back to the recommended model.
    nonisolated static let modelUnknownID = "model.unknown"

    /// Problems that only show as a menu row, never as a banner: secure input
    /// as the minute check finds it — Terminal holds it whenever it is in
    /// front — and a stored model this build doesn't know, which the daemon
    /// has already stood in for. A take secure input blocked is news.
    nonisolated static func menuOnly(_ id: String) -> Bool {
        ["doctor.secure input", modelUnknownID].contains(id)
    }
}
