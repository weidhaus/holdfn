import Foundation

/// What is wrong with HoldFn right now, and the one way the person hears of it.
///
/// Finding out much later that dictation has been typing nothing is the
/// failure this exists to prevent, so nothing here waits for the menu to be
/// opened. Each problem, keyed by id ("take.failed", "doctor.accessibility",
/// …), is in the menu from the moment it is raised until it clears. The alert
/// — a notification, and a push to the phone when `alerts_ntfy_url` is set —
/// follows one policy, the same as Meetfacts', because an alert for every
/// flicker is how people learn to ignore them:
///
/// - It alerts when raised. Not while the welcome window is up, nor while
///   macOS has not answered whether HoldFn may post — for at most
///   `undecidedCap` after launch, because somebody who never answers that
///   prompt must still get the push. Held, it alerts when `releaseDeferred`
///   runs, if it is still there.
/// - It comes back quietly — menu and glyph, no alert — only within
///   `cooldown` of the clear of an occurrence that was announced and whose end
///   was not. Quiet returns in between neither extend nor end that window, so
///   a flapping microphone alerts once per ten minutes. After a "resolved", or
///   when nobody was ever told, its return is news.
/// - A quiet return that lasts `resolvedAfter` is announced after all, by
///   `releaseDeferred` on the minute timer: it is no longer a flap, and the
///   last word the person heard must not stay "working again".
/// - "Resolved" is said only for an occurrence that was announced and lasted
///   `resolvedAfter`. One bad take is not an outage, and its end is not news.
@MainActor
final class Health {
    struct Problem: Equatable {
        let id: String
        var text: String
        var detail: String?
        /// The alert's title, which a raise may word differently from the menu.
        var title: String
        let since: Date
        /// Its alert went out, so its end may be announced too.
        var announced = false
        /// Came back inside the cooldown: shown, not alerted, until it lasts.
        var quiet = false
    }

    /// One notification, and its push.
    struct Alert: Equatable {
        let title: String
        let body: String
        let urgent: Bool
        /// The notification category, which carries the action buttons.
        var category: String?
        /// Posted even while a take's microphone is open (`Banners`).
        var duringTake = false
    }

    static let resolvedAfter: TimeInterval = 60
    static let cooldown: TimeInterval = 10 * 60
    /// How long an unanswered notification prompt holds alerts, from launch.
    /// After it the banner may be dropped by macOS; the menu and ntfy carry it.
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
    private let now: () -> Date
    /// When macOS was asked whether HoldFn may post, for `undecidedCap`:
    /// launch, or the welcome window's close on a first run.
    private var asked: Date
    /// When an announced occurrence of each id cleared without a "resolved":
    /// its returns are quiet for `cooldown` after. Set only by that clear,
    /// removed only by one that says "resolved".
    private var cleared: [String: Date] = [:]
    /// One-off notices (not problems) that arrived while alerts were held.
    private var notices: [Alert] = []

    init(now: @escaping () -> Date = { Date() }, alert: @escaping (Alert) -> Void = { Health.deliver($0) }) {
        self.now = now
        self.alert = alert
        asked = now()
    }

    /// The notification prompt went up just now: the cap counts from here.
    func notificationPromptShown() { asked = now() }

    /// Alerts wait; see the type's note.
    var isHolding: Bool {
        onboardingVisible()
            || (notificationsUndecided() && now().timeIntervalSince(asked) < Self.undecidedCap)
    }

    /// Raise `id`, or update its wording without alerting again.
    func report(_ id: String, _ text: String, title: String? = nil, detail: String? = nil) {
        if let i = problems.firstIndex(where: { $0.id == id }) {
            guard problems[i].text != text || problems[i].detail != detail else { return }
            problems[i].text = text
            problems[i].detail = detail
            onChange?()
            return
        }
        let at = now()
        var problem = Problem(id: id, text: text, detail: detail, title: title ?? "HoldFn — \(text)", since: at)
        problem.quiet = cleared[id].map { at.timeIntervalSince($0) < Self.cooldown } ?? false
        logStamped("problem: \(text)\(problem.quiet ? " (again, quietly)" : "")")
        if !problem.quiet, !isHolding { announce(&problem) }
        problems.append(problem)
        onChange?()
    }

    /// Drop `id`. `resolved`, when given, tells the person it is over — if
    /// they were told it began and it lasted long enough to matter.
    func clear(_ id: String, resolved: String? = nil) {
        guard let i = problems.firstIndex(where: { $0.id == id }) else { return }
        let gone = problems.remove(at: i)
        let at = now()
        logStamped("resolved: \(gone.text)")
        if let resolved, gone.announced, at.timeIntervalSince(gone.since) >= Self.resolvedAfter {
            alert(Alert(title: "HoldFn — \(resolved)", body: "Was: \(gone.text)", urgent: false))
            cleared[id] = nil
        } else if gone.announced {
            cleared[id] = at
        }
        // Never announced (a quiet return, or held back): the window, if
        // any, stands exactly as it was.
        onChange?()
    }

    /// On the minute timer, and when a hold ends: announce what was held
    /// back and is still here, and a quiet return that has outlasted a flap.
    func releaseDeferred() {
        guard !isHolding else { return }
        let at = now()
        for i in problems.indices where !problems[i].announced {
            guard !problems[i].quiet || at.timeIntervalSince(problems[i].since) >= Self.resolvedAfter
            else { continue }
            announce(&problems[i])
        }
        notices.forEach(alert)
        notices.removeAll()
    }

    /// Something that happened rather than something wrong — a crash before
    /// this launch — under the same hold.
    func notify(title: String, body: String) {
        let notice = Alert(title: title, body: body, urgent: true)
        if isHolding { notices.append(notice) } else { alert(notice) }
    }

    private func announce(_ problem: inout Problem) {
        problem.announced = true
        alert(Alert(
            title: problem.title, body: problem.detail ?? problem.text, urgent: true,
            category: Self.category(for: problem.id), duringTake: Self.saysDuringTake(problem.id)))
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
        alertUser(
            title: alert.title, body: alert.body, urgent: alert.urgent, category: alert.category,
            duringTake: alert.duringTake)
    }
}

/// A notification on the Mac and, when `alerts_ntfy_url` is configured, a
/// push to the phone — for the moments the person is not looking at the Mac.
/// The push goes out whether or not notifications are allowed: refusing
/// banners on the Mac is not refusing the phone, which was set up on purpose.
/// It says only that something needs a look (`Push.message`).
@MainActor
func alertUser(title: String, body: String, urgent: Bool = true, category: String? = nil, duringTake: Bool = false) {
    notifyUser(title: title, body: body, category: category, duringTake: duringTake)
    Push.send(urgent: urgent)
}

/// ntfy push. `alerts_ntfy_url` is the topic URL (https://host/topic);
/// `alerts_ntfy_token`, if set, is an ntfy access token sent as a bearer
/// token. Published as JSON to the server root, because ntfy's Title header
/// cannot carry "—" or umlauts.
enum Push {
    /// What the phone is told: that something needs a look, never what. An
    /// alert's own words name microphones, apps and Macs, and whatever
    /// reaches an ntfy server stays there for its operator to read. The Mac's
    /// notification and the menu say what it is.
    static func message(urgent: Bool) -> (title: String, body: String) {
        urgent
            ? ("HoldFn needs a look", "Something on your Mac needs your attention. The HoldFn menu says what.")
            : ("HoldFn is working again", "A problem HoldFn told you about has cleared.")
    }

    static func request(title: String, body: String, urgent: Bool, url: URL, token: String?) -> URLRequest? {
        let topic = url.lastPathComponent
        guard allows(url), !topic.isEmpty, topic != "/" else { return nil }
        var request = URLRequest(url: url.deletingLastPathComponent(), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let message: [String: Any] = [
            "topic": topic, "title": title, "message": body,
            "priority": urgent ? 4 : 3, "tags": [urgent ? "warning" : "white_check_mark"],
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: message)
        return request
    }

    /// https anywhere. Plain http only where the token and the alert cannot
    /// cross the internet: this Mac, a private network, a tailnet, or a name
    /// only the local network resolves (`isPrivate`). An ntfy server on the
    /// home LAN or over Tailscale keeps working as it was set up.
    static func allows(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "https": return true
        // Decoded: ntfy%2Eexample%2Ecom is a name with dots in it.
        case "http": return url.host(percentEncoded: false).map(isPrivate) ?? false
        default: return false
        }
    }

    /// Loopback, 10/8, 172.16/12, 192.168/16, Tailscale's 100.64/10, fc00::/7;
    /// `*.ts.net`, `*.local` and single-label names with a letter in them.
    /// An address is read as the resolver reads it, where 134744072 and
    /// 0x08080808 are 8.8.8.8, and as inet_aton does, where 010.0.0.1 is
    /// octal: private only when the resolver takes it as an address and
    /// each reading is. Pure.
    static func isPrivate(_ host: String) -> Bool {
        var name = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if name.hasSuffix(".") { name.removeLast() }
        var v4 = in_addr()
        let aton = inet_aton(name, &v4) == 1 ? withUnsafeBytes(of: v4) { Array($0) } : nil
        let resolved = address(name)
        if aton != nil || resolved != nil {
            guard let resolved else { return false }
            return isPrivate(address: resolved) && aton.map(isPrivate(address:)) ?? true
        }
        return name.hasSuffix(".ts.net") || name.hasSuffix(".local")
            || (!name.contains(".") && name.contains(where: \.isLetter))
    }

    /// The address `name` is to getaddrinfo, without a lookup: four bytes,
    /// or sixteen. nil for a name.
    private static func address(_ name: String) -> [UInt8]? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(name, nil, &hints, &found) == 0, let found else { return nil }
        defer { freeaddrinfo(found) }
        guard let address = found.pointee.ai_addr else { return nil }
        switch found.pointee.ai_family {
        case AF_INET:
            return address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin_addr) { Array($0) } }
        case AF_INET6:
            return address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
        default:
            return nil
        }
    }

    private static func isPrivate(address bytes: [UInt8]) -> Bool {
        guard bytes.count == 4 else { return bytes == Array(repeating: 0, count: 15) + [1] || bytes[0] & 0xFE == 0xFC }
        let (first, second) = (bytes[0], bytes[1])
        return first == 127 || first == 10 || (first == 172 && (16...31).contains(second))
            || (first == 192 && second == 168) || (first == 100 && (64...127).contains(second))
    }

    /// A refused address is said once a run, not at every alert.
    @MainActor private static var refusalSaid = false

    /// Push the generic message, when an address is set and allowed. The
    /// task is returned so `selftest` can wait for it.
    @MainActor @discardableResult
    static func send(urgent: Bool, session: URLSession = .noRedirects) -> URLSessionDataTask? {
        guard let url = Config.alertsNtfyURL() else { return nil }
        guard allows(url) else {
            refuse(url)
            return nil
        }
        let message = message(urgent: urgent)
        guard let request = request(
            title: message.title, body: message.body, urgent: urgent, url: url, token: Config.alertsNtfyToken())
        else { return nil }
        let task = session.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error != nil || !(200..<300).contains(status) else { return }
            logStamped("push failed: \(error.map { "\($0)" } ?? "HTTP \(status)") — \(message.title)")
        }
        task.resume()
        return task
    }

    @MainActor
    private static func refuse(_ url: URL) {
        guard !refusalSaid else { return }
        refusalSaid = true
        logStamped("push not sent: \(url.host() ?? "the ntfy address") is plain http outside this network")
        notifyUser(
            title: "HoldFn can’t send alerts to your phone",
            body: "Your ntfy address starts with http:// and is not on your own network, so your alerts and access "
                + "token would cross the internet unencrypted. Change it to https:// in HoldFn’s settings file.")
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

    /// What to tell the person about the previous run, or nil if it ended in order.
    static func uncleanExit(_ beat: Beat?) -> String? {
        guard let beat, !beat.clean else { return nil }
        let when = beat.at.formatted(.dateTime.weekday().hour().minute())
        return "It was last seen running at \(when) and has restarted. Dictation is available again."
    }
}
