import Foundation

/// What is wrong with HoldFn right now, and the one way the person hears of it.
///
/// Finding out much later that dictation has been typing nothing is the
/// failure this exists to prevent, so nothing here waits for the menu to be
/// opened. Each problem, keyed by id ("take.failed", "doctor.accessibility",
/// …), is in the menu from the moment it is raised until it clears. The alert
/// — a notification, and a push to the phone when `alerts_ntfy_url` is set —
/// follows a policy, because an alert for every flicker is how people learn to
/// ignore them:
///
/// - A problem alerts once, when raised. Not while the welcome window is up,
///   nor while macOS has not answered whether HoldFn may post — for at most
///   `undecidedCap` after launch, because somebody who never answers that
///   prompt must still get the push. Held, it alerts when `releaseHeld` runs,
///   if it is still there.
/// - An id that cleared less than `cooldown` ago comes back quietly.
/// - "Resolved" goes out only for a problem the person was told about that
///   lasted `resolvedAfter` or more. One bad take is not an outage, and its end
///   is not news.
@MainActor
final class Health {
    struct Problem: Equatable {
        let id: String
        var text: String
        var detail: String?
        /// The alert's title, which a raise may word differently from the menu.
        var title: String
        let since: Date
    }

    /// One notification, and its push.
    struct Alert: Equatable {
        let title: String
        let body: String
        let urgent: Bool
        /// The notification category, which carries the action buttons.
        var category: String?
    }

    static let resolvedAfter: TimeInterval = 60
    static let cooldown: TimeInterval = 10 * 60
    /// How long an unanswered notification prompt holds alerts, from launch.
    /// After it the banner may be dropped by macOS; the menu and ntfy carry it.
    static let undecidedCap: TimeInterval = 2 * 60
    /// A failed take's notification carries "Open Mic Check"
    /// (Notifications.prepare): every `take.` problem but secure input, which
    /// is another app blocking the typing and nothing a microphone fixes.
    nonisolated static let takeFailedCategory = "holdfn.take-failed"

    nonisolated static func category(for id: String) -> String? {
        id.hasPrefix("take.") && id != "take.secureInput" ? takeFailedCategory : nil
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
    /// Launch, for `undecidedCap`.
    private let started: Date
    /// Raised while alerts were held, and not yet announced.
    private var held: Set<String> = []
    /// Active ids the person has heard of in this stretch — announced, or
    /// back inside the cooldown of one that was.
    private var heard: Set<String> = []
    /// Announced, and not yet said to be over.
    private var owed: Set<String> = []
    /// When each heard-of id last cleared, for the cooldown.
    private var cleared: [String: Date] = [:]
    /// One-off notices (not problems) that arrived while alerts were held.
    private var notices: [Alert] = []

    init(now: @escaping () -> Date = { Date() }, alert: @escaping (Alert) -> Void = { Health.deliver($0) }) {
        self.now = now
        self.alert = alert
        started = now()
    }

    /// Alerts wait; see the type's note.
    var isHolding: Bool {
        onboardingVisible()
            || (notificationsUndecided() && now().timeIntervalSince(started) < Self.undecidedCap)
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
        let problem = Problem(id: id, text: text, detail: detail, title: title ?? "HoldFn — \(text)", since: at)
        problems.append(problem)
        logStamped("problem: \(text)")
        if let last = cleared[id], at.timeIntervalSince(last) < Self.cooldown {
            heard.insert(id)
        } else if isHolding {
            held.insert(id)
        } else {
            announce(problem)
        }
        onChange?()
    }

    /// Drop `id`. `resolved`, when given, tells the person it is over — if
    /// they were told it started and it lasted long enough to matter.
    func clear(_ id: String, resolved: String? = nil) {
        guard let i = problems.firstIndex(where: { $0.id == id }) else { return }
        let gone = problems.remove(at: i)
        let at = now()
        held.remove(id)
        if heard.remove(id) != nil { cleared[id] = at }
        logStamped("resolved: \(gone.text)")
        if let resolved, owed.contains(id), at.timeIntervalSince(gone.since) >= Self.resolvedAfter,
            !isHolding
        {
            owed.remove(id)
            alert(Alert(title: "HoldFn — \(resolved)", body: "Was: \(gone.text)", urgent: false))
        }
        onChange?()
    }

    /// The hold is over: announce what is still wrong, once.
    func releaseHeld() {
        guard !isHolding else { return }
        for problem in problems where held.contains(problem.id) { announce(problem) }
        held.removeAll()
        notices.forEach(alert)
        notices.removeAll()
    }

    /// Something that happened rather than something wrong — a crash before
    /// this launch — under the same hold.
    func notify(title: String, body: String) {
        let notice = Alert(title: title, body: body, urgent: true)
        if isHolding { notices.append(notice) } else { alert(notice) }
    }

    private func announce(_ problem: Problem) {
        heard.insert(problem.id)
        owed.insert(problem.id)
        alert(Alert(
            title: problem.title, body: problem.detail ?? problem.text, urgent: true,
            category: Self.category(for: problem.id)))
    }

    /// What the menu bar's tooltip says: the oldest problem, and how many more.
    var summary: String? {
        guard let first = problems.first else { return nil }
        return problems.count > 1 ? "\(first.text) (+\(problems.count - 1) more)" : first.text
    }

    static func deliver(_ alert: Alert) {
        alertUser(title: alert.title, body: alert.body, urgent: alert.urgent, category: alert.category)
    }
}

/// A notification on the Mac and, when `alerts_ntfy_url` is configured, a
/// push to the phone — for the moments the person is not looking at the Mac.
/// The push goes out whether or not notifications are allowed: refusing
/// banners on the Mac is not refusing the phone, which was set up on purpose.
func alertUser(title: String, body: String, urgent: Bool = true, category: String? = nil) {
    notifyUser(title: title, body: body, category: category)
    Push.send(title: title, body: body, urgent: urgent)
}

/// ntfy push. `alerts_ntfy_url` is the topic URL (https://host/topic);
/// `alerts_ntfy_token`, if set, is an ntfy access token sent as a bearer
/// token. Published as JSON to the server root, because ntfy's Title header
/// cannot carry "—" or umlauts.
enum Push {
    static func request(title: String, body: String, urgent: Bool, url: URL, token: String?) -> URLRequest? {
        let topic = url.lastPathComponent
        guard url.scheme == "https" || url.scheme == "http", !topic.isEmpty, topic != "/" else { return nil }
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

    static func send(title: String, body: String, urgent: Bool) {
        guard let url = Config.alertsNtfyURL(),
              let request = request(
                title: title, body: body, urgent: urgent, url: url, token: Config.alertsNtfyToken())
        else { return }
        URLSession.shared.dataTask(with: request) { _, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard error != nil || !(200..<300).contains(status) else { return }
            logStamped("push failed: \(error.map { "\($0)" } ?? "HTTP \(status)") — \(title)")
        }.resume()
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

    static func write(_ beat: Beat, to url: URL = url) {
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
