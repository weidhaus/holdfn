import AppKit
import Foundation

/// How dictation should read in one app, one kind of app, or one website.
///
/// Wispr Flow's Styles change capitals and punctuation only, for four fixed
/// app categories, and in English only. Superwhisper switches a whole mode
/// (prompt and all) per app. A tone here does both, at three levels, and
/// keeps them apart: the parts with no model — a lowercase start, no full
/// stop at the end of a chat message — apply to every take at once and
/// never change a word; the parts that need one — casual or formal, du or
/// Sie, your own rules — go into the rewrite, which still keeps every name,
/// number and "not" (`RephraseGuard`).
struct Tone: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var target: Target
    var style = Style.asSaid
    var address = Address.asSaid
    /// Your own rules for this place, in your words: "Sign off with – C",
    /// "British spelling". Given to the model with the tone.
    var instructions = ""
    /// Every take here goes through the model with this tone, not only one
    /// you ask to rephrase. Off: the tone shapes a take you ask for.
    var everyTake = false
    /// No capital at the start of a take: "sounds good, see you then".
    var lowercaseStart = false
    /// No full stop after the last sentence, as chat messages are written.
    /// A question or exclamation mark stays.
    var dropFinalPeriod = false
    /// The language takes here are written in (Translate, Pro): nil for
    /// the Translate page's choice, `writeInOff` to type them as spoken, or
    /// a language's code. Absent from a file written before 1.2.39: nil.
    var writeIn: String?

    static let writeInOff = "off"

    enum Target: Codable, Equatable, Hashable, Sendable {
        /// One app, by bundle id, with the name it had when picked.
        case app(id: String, name: String)
        case category(Category)
        /// A window whose title contains this, in any app: "Gmail" in a
        /// browser, a Slack workspace, one chat in WhatsApp.
        case title(String)

        var label: String {
            switch self {
            case .app(_, let name): return name
            case .category(let category): return category.title
            case .title(let text): return "Window title contains “\(text)”"
            }
        }

        /// Which wins where several match: a window title over an app over
        /// a kind of app.
        var rank: Int {
            switch self {
            case .title: return 0
            case .app: return 1
            case .category: return 2
            }
        }
    }

    enum Style: String, Codable, CaseIterable, Sendable {
        case asSaid, casual, neutral, formal

        var title: String {
            switch self {
            case .asSaid: return "As you said it"
            case .casual: return "Casual"
            case .neutral: return "Clear"
            case .formal: return "Formal"
            }
        }
    }

    /// Du or Sie, tu or vous, tú or usted: the choice English lacks and a
    /// rewrite otherwise makes at random.
    enum Address: String, Codable, CaseIterable, Sendable {
        case asSaid, informal, formal

        var title: String {
            switch self {
            case .asSaid: return "As you said it"
            case .informal: return "Informal (du, tu)"
            case .formal: return "Formal (Sie, vous)"
            }
        }
    }

    /// Kinds of app, matched by bundle id — and in a browser by the
    /// window's title, so Gmail and Slack on the web count too.
    enum Category: String, Codable, CaseIterable, Sendable {
        case personalChat, workChat, email, aiChat, code

        var title: String {
            switch self {
            case .personalChat: return "Personal chats"
            case .workChat: return "Work chats"
            case .email: return "Email"
            case .aiChat: return "AI chats"
            case .code: return "Code editors and terminals"
            }
        }

        var examples: String {
            switch self {
            case .personalChat: return "Messages, WhatsApp, Telegram, Signal, Discord"
            case .workChat: return "Slack, Teams, Google Chat"
            case .email: return "Mail, Outlook, Spark, Superhuman, Gmail on the web"
            case .aiChat: return "ChatGPT, Claude, Perplexity"
            case .code: return "VS Code, Cursor, Xcode, Terminal"
            }
        }

        /// Lowercased bundle ids.
        var apps: Set<String> {
            switch self {
            case .personalChat:
                return [
                    "com.apple.mobilesms", "net.whatsapp.whatsapp", "desktop.whatsapp", "ru.keepcoder.telegram",
                    "org.telegram.desktop", "org.whispersystems.signal-desktop", "com.facebook.archon",
                    "com.hnc.discord", "com.viber.osx", "com.tdesktop.telegram",
                ]
            case .workChat:
                return [
                    "com.tinyspeck.slackmacgap", "com.microsoft.teams2", "com.microsoft.teams", "com.google.chat",
                    "com.mattermost.desktop", "im.riot.app", "chat.rocket",
                ]
            case .email:
                return [
                    "com.apple.mail", "com.microsoft.outlook", "com.readdle.smartemail-mac", "com.readdle.sparkdesktop",
                    "com.superhuman.electron", "com.mimestream.mimestream", "it.bloop.airmail2", "com.canarymail.mac",
                    "io.missiveapp.missive", "com.freron.mailmate", "com.postbox-inc.postbox", "org.mozilla.thunderbird",
                ]
            case .aiChat:
                return ["com.openai.chat", "com.anthropic.claudefordesktop", "ai.perplexity.mac", "com.google.gemini"]
            case .code:
                return TakeSession.codeApps.union([
                    "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty",
                    "net.kovidgoyal.kitty", "io.alacritty",
                ])
            }
        }

        /// Words in a browser window's title that put it in this kind.
        var titles: [String] {
            switch self {
            case .personalChat: return ["WhatsApp", "Messenger", "Telegram", "Discord"]
            case .workChat: return ["Slack", "Microsoft Teams", "Google Chat"]
            case .email: return ["Gmail", "Outlook", "Proton Mail", "Fastmail", "iCloud Mail", "Posteingang", "Inbox"]
            case .aiChat: return ["ChatGPT", "Claude", "Perplexity", "Gemini"]
            case .code: return ["GitHub", "GitLab"]
            }
        }

        static func of(bundleID: String?, title: String?) -> Category? {
            if let id = bundleID?.lowercased() {
                if let found = allCases.first(where: { $0.apps.contains(id) || ($0 == .code && id.hasPrefix("com.jetbrains.")) }) {
                    return found
                }
                guard Tones.browsers.contains(id) else { return nil }
            }
            guard let title else { return nil }
            return allCases.first { $0.titles.contains { title.range(of: $0, options: .caseInsensitive) != nil } }
        }
    }

    /// Whether this tone gives the model anything to do.
    var shapesRewrite: Bool {
        style != .asSaid || address != .asSaid || !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The lines added to the rewrite's instructions; nil when there are
    /// none. The rules every rewrite keeps come first in the prompt and
    /// still win: these shape the wording, never the facts.
    var prompt: String? {
        var lines: [String] = []
        switch style {
        case .asSaid: break
        case .casual: lines.append("Tone: casual and friendly, as in a chat with someone you know. Short sentences; contractions are fine. Add no slang, emoji, greeting or sign-off that was not said.")
        case .neutral: lines.append("Tone: clear and neutral. Plain, direct sentences.")
        case .formal: lines.append("Tone: polite and professional. Complete sentences, no slang, no contractions.")
        }
        switch address {
        case .asSaid: break
        case .informal: lines.append("Address the reader informally where the language has the choice: German du, French tu, Spanish tú.")
        case .formal: lines.append("Address the reader formally where the language has the choice: German Sie, French vous, Spanish usted.")
        }
        let own = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { lines.append("The writer's own rules for this app; follow them unless they would change a fact:\n\(own)") }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// The take as this tone types it, with no model: a lowercase start,
    /// no full stop at the end. A word in capitals ("I", "OK", "API") keeps
    /// its capital. Pure.
    func format(_ text: String) -> String {
        var out = text
        if dropFinalPeriod {
            let trimmed = out.trimmingCharacters(in: .whitespacesAndNewlines)
            // One full stop, not "…" or "etc." an abbreviation needs.
            if trimmed.hasSuffix("."), !trimmed.hasSuffix(".."), !Tones.endsWithAbbreviation(trimmed) {
                out = String(trimmed.dropLast())
            }
        }
        if lowercaseStart, let first = out.firstIndex(where: { !$0.isWhitespace }) {
            let word = out[first...].prefix { $0.isLetter }
            let second = word.dropFirst().first
            // "I", "OK", "API", and a single letter: left as they are.
            if word.count > 1, let second, second.isLowercase, word.first?.isUppercase == true {
                out.replaceSubrange(first...first, with: out[first].lowercased())
            }
        }
        return out
    }
}

/// Your tones, kept in ~/Library/Application Support/HoldFn/tones.json,
/// readable by you alone and never sent anywhere.
enum Tones {
    static let defaultURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/HoldFn/tones.json")

    static func read(_ url: URL = defaultURL) -> [Tone] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Tone].self, from: data)) ?? []
    }

    static func write(_ tones: [Tone], to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(tones).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Browsers, lowercased, where the window's title says which site it is.
    static let browsers: Set<String> = TextInjector.chromiumBrowsers.union([
        "com.apple.safari", "com.apple.safaritechnologypreview", "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
        "app.zen-browser.zen", "com.kagi.kagimacos",
    ])

    /// The tone for a take in this app and window: a window-title rule, then
    /// the app's own, then its kind's; nil when none is set. Pure.
    static func resolve(bundleID: String?, title: String?, in tones: [Tone]) -> Tone? {
        let id = bundleID?.lowercased()
        let category = Tone.Category.of(bundleID: bundleID, title: title)
        return tones.filter { tone in
            switch tone.target {
            case .title(let text):
                let text = text.trimmingCharacters(in: .whitespaces)
                return !text.isEmpty && title?.range(of: text, options: .caseInsensitive) != nil
            case .app(let app, _): return app.lowercased() == id
            case .category(let kind): return kind == category
            }
        }
        .min { $0.target.rank < $1.target.rank }
    }

    /// The tone for the app in front now, as the key goes down.
    @MainActor
    static func current(_ focus: FocusTarget?, in tones: [Tone]) -> Tone? {
        guard !tones.isEmpty, let focus else { return nil }
        let app = NSRunningApplication(processIdentifier: focus.pid)
        return resolve(bundleID: app?.bundleIdentifier, title: focus.title, in: tones)
    }

    /// "etc.", "z.B.", "Dr.", "usw.": a full stop that belongs to a word.
    static func endsWithAbbreviation(_ text: String) -> Bool {
        let last = text.split(whereSeparator: \.isWhitespace).last.map(String.init)?.lowercased() ?? ""
        return ["etc.", "usw.", "z.b.", "bzw.", "dr.", "mr.", "mrs.", "ms.", "prof.", "inc.", "ltd.", "co.", "vs.", "ca.", "u.a.", "e.g.", "i.e."]
            .contains(last)
    }
}

/// The tones as of the next take: read again when the file's date changes,
/// one stat per take, as `SnippetFile` is.
struct ToneFile {
    private var modified: Date?
    private(set) var tones: [Tone] = []

    @discardableResult
    mutating func refresh(url: URL = Tones.defaultURL) -> Bool {
        let now = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        guard now != modified else { return false }
        modified = now
        tones = now == nil ? [] : Tones.read(url)
        return true
    }
}
