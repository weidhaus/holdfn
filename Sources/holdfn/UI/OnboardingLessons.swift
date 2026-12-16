import Foundation

/// The keys the lessons draw and name, as this Mac's settings have them:
/// the push-to-talk key, Rephrase's modifier and Command Mode's — the same
/// resolution a take makes (`Rephraser.begin`), so a lesson never teaches a
/// key that would not work.
struct LessonKeys: Equatable {
    /// "Fn", "Right Command".
    var key: String
    /// Rephrase is on at all.
    var rephraseOn: Bool
    /// "⇧": held with the key, the take is rephrased. Nil when switched off.
    var rephrase: String?
    /// The words that ask for a style at the end of a take, first of each.
    var styleWords: [String]
    /// "⌃": held with the key, the take is a command. Nil when it is off or
    /// Rephrase is (Command Mode runs on Rephrase's model).
    var command: String?
    /// This run may use Pro (`Relaunch.runsPro`): trial or licence.
    var pro: Bool
    /// A key of its own for each (`FunctionKeys`), taught instead of the pair.
    var rephraseKey: String? = nil
    var commandKey: String? = nil

    static func read(hotkey: Hotkey, pro: Bool) -> LessonKeys {
        let latch = pro ? Config.latch(for: hotkey) : nil
        let rephrase = RephraseSettings.fromFile()
        let commands = CommandSettings.fromFile()
        let own = FunctionKeys.read(pro: pro)
        let modifier = rephrase.on ? RephraseModifier.resolve(rephrase.modifier, hotkey: hotkey, latch: latch) : nil
        let command = rephrase.on && commands.on
            ? CommandSettings.resolve(commands.modifier, hotkey: hotkey, latch: latch, rephrase: modifier) : nil
        return LessonKeys(
            key: HomePane.Status.capitalised(hotkey.label), rephraseOn: rephrase.on,
            rephrase: modifier.map(symbol), styleWords: styleWords(rephrase.words),
            command: command.map(symbol), pro: pro,
            rephraseKey: rephrase.on ? own.rephrase.map(FunctionKeys.label) : nil,
            commandKey: rephrase.on && commands.on ? own.command.map(FunctionKeys.label) : nil)
    }

    /// "⇧ Shift" drawn on a key is "⇧". Pure.
    static func symbol(_ modifier: RephraseModifier) -> String {
        String(modifier.label.prefix(1))
    }

    /// "as email" and "shorter", or the user's own first words for them. Pure.
    static func styleWords(_ words: [RephraseStyle: [String]]) -> [String] {
        [RephraseStyle.email, .shorter].map { words[$0]?.first ?? $0.defaultWords[0] }
    }
}

/// A snippet saved from the Snippets lesson: the one with the same trigger
/// replaced, otherwise added. Pure.
enum LessonSnippet {
    static func saving(trigger: String, text: String, into snippets: [Snippet]) -> [Snippet]? {
        let trigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trigger.isEmpty, !text.isEmpty else { return nil }
        var all = snippets
        if let at = all.firstIndex(where: { $0.trigger.caseInsensitiveCompare(trigger) == .orderedSame }) {
            guard all[at].text != text else { return nil }
            all[at].text = text
        } else {
            all.append(Snippet(trigger: trigger, text: text))
        }
        return all
    }
}
