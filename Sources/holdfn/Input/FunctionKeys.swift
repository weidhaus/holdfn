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
    /// or the other function keys. Pure.
    static func conflict(_ key: Hotkey, hotkey: Hotkey, latch: LatchKey?, other: Hotkey?...) -> String? {
        if case .refused(let why) = key.fit { return why }
        if key.flag == hotkey.flag { return "\(label(key)) is too close to your push-to-talk key, \(label(hotkey)). Choose another key." }
        if let latch, key.flag == latch.flag { return "\(label(key)) is your hands-free key. Choose another key." }
        if let other = other.compactMap({ $0 }).first(where: { $0.flag == key.flag }) { return "\(label(key)) is too close to \(label(other)), already in use. Choose another key." }
        return nil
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
