import CoreGraphics
import Foundation

/// A key of its own for Rephrase, Command Mode and Translate
/// (`HotkeyMonitor.rephraseKey`, `commandKey`, `translateKey`): held alone, it
/// starts a take that is rephrased, that is a command, or that is translated. For a keyboard with no Fn, or anyone who would rather press one
/// key than two. Off until recorded; holding the push-to-talk key with the
/// modifier keeps working beside it.
enum FunctionKeys {
    static let rephraseKey = "rephrase_key", commandKey = "command_key", translateKey = "translate_key"

    struct Keys: Equatable {
        var rephrase: Hotkey?
        var command: Hotkey?
        var translate: Hotkey? = nil
    }

    /// The keys in the file, as a take may use them: Command's and
    /// Translate's only with Pro, and none that clashes with the push-to-talk key, the hands-free
    /// key or each other (a file edited by hand).
    static func read(pro: Bool) -> Keys {
        let file = Config.load() ?? [:]
        let hotkey = Config.hotkey() ?? .default
        let latch = pro ? Config.latch(for: hotkey) : nil
        return resolve(
            rephrase: Hotkey.fromStored(file[rephraseKey]),
            command: pro ? Hotkey.fromStored(file[commandKey]) : nil,
            translate: pro ? Hotkey.fromStored(file[translateKey]) : nil,
            hotkey: hotkey, latch: latch)
    }

    /// Pure.
    static func resolve(
        rephrase: Hotkey?, command: Hotkey?, translate: Hotkey? = nil, hotkey: Hotkey, latch: LatchKey?
    ) -> Keys {
        let rephrase = rephrase.flatMap { conflict($0, hotkey: hotkey, latch: latch, other: nil) == nil ? $0 : nil }
        let command = command.flatMap { conflict($0, hotkey: hotkey, latch: latch, other: rephrase) == nil ? $0 : nil }
        let translate = translate.flatMap {
            conflict($0, hotkey: hotkey, latch: latch, other: rephrase, command) == nil ? $0 : nil
        }
        return Keys(rephrase: rephrase, command: command, translate: translate)
    }

    /// Why `key` cannot be a function key, or nil when it can. Two keys that
    /// share a modifier flag cannot be told apart once both are down, so a
    /// key may not share one with the push-to-talk key, the hands-free key
    /// or the other function keys. A combination may share some of its
    /// modifiers, but not hold all of another key's, nor be held inside
    /// another's: holding fn⇧ goes through fn, which is already a take —
    /// and fn with ⇧ is Rephrase. Pure.
    static func conflict(_ key: Hotkey, hotkey: Hotkey, latch: LatchKey?, other: Hotkey?...) -> String? {
        if case .refused(let why) = key.fit { return why }
        if overlaps(key, hotkey) { return "\(label(key)) is too close to your push-to-talk key, \(label(hotkey)). Choose another key." }
        if let latch, key.flag.contains(latch.flag) {
            return key.isCombo
                ? "\(label(key)) holds \(latch.label), your hands-free key. Choose another combination."
                : "\(label(key)) is your hands-free key. Choose another key."
        }
        if let other = other.compactMap({ $0 }).first(where: { overlaps($0, key) }) { return "\(label(key)) is too close to \(label(other)), already in use. Choose another key." }
        return nil
    }

    /// One holds all of the other's modifiers. Pure.
    static func overlaps(_ a: Hotkey, _ b: Hotkey) -> Bool { a.flag.contains(b.flag) || b.flag.contains(a.flag) }

    /// Why a combination cannot be the push-to-talk key, or nil when it can:
    /// it holds a modifier that, held with the push-to-talk key, already
    /// means something — hands-free, Rephrase, a command, Translate. A
    /// single key moves those modifiers out of its way instead, as it
    /// always has. Pure.
    static func hotkeyClash(_ key: Hotkey, uses: [(meaning: String, flag: CGEventFlags)]) -> String? {
        guard key.isCombo, let use = uses.first(where: { key.flag.contains($0.flag) }) else { return nil }
        let symbol = Hotkey(combo: use.flag).label
        return "\(key.label) holds \(symbol), which you hold with your push-to-talk key \(use.meaning). "
            + "Choose a combination without it, or change that modifier first."
    }

    /// The modifiers held with the push-to-talk key that mean something, as
    /// the settings file has them for `hotkey`.
    static func modifiersInUse(hotkey: Hotkey, pro: Bool) -> [(meaning: String, flag: CGEventFlags)] {
        let latch = pro ? Config.latch(for: hotkey) : nil
        let rephrase = RephraseSettings.fromFile()
        let rephraseModifier = rephrase.on ? RephraseModifier.resolve(rephrase.modifier, hotkey: hotkey, latch: latch) : nil
        let commands = CommandSettings.fromFile()
        let commandModifier = pro && rephrase.on && commands.on
            ? CommandSettings.resolve(commands.modifier, hotkey: hotkey, latch: latch, rephrase: rephraseModifier) : nil
        let translateModifier = pro
            ? TranslateSettings.resolve(
                TranslateSettings.fromFile().modifier, hotkey: hotkey, latch: latch,
                taken: [rephraseModifier, commandModifier].compactMap { $0 }) : nil
        return [
            latch.map { ("to go hands-free", $0.flag) }, rephraseModifier.map { ("to rephrase", $0.flag) },
            commandModifier.map { ("for a command", $0.flag) }, translateModifier.map { ("to translate", $0.flag) },
        ].compactMap { $0 }
    }

    static func label(_ key: Hotkey) -> String { key.label.prefix(1).uppercased() + key.label.dropFirst() }

    /// Written, or removed with nil, and the running HoldFn told.
    static func save(_ key: Hotkey?, as name: String) throws {
        if let key { try Config.set(name, to: key.stored) } else { try Config.remove(name) }
        NotificationCenter.default.post(name: .functionKeysChanged, object: nil)
    }
}

extension Notification.Name {
    /// Settings recorded or cleared a Rephrase, Command or Translate key.
    static let functionKeysChanged = Notification.Name("holdfn.functionKeysChanged")
}
