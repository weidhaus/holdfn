import AppKit

/// The Mac going to sleep, locking its screen or switching to another user —
/// or coming back from one of them.
///
/// A take must not run through any of them. The microphone would go on
/// recording the room, and the key-up a held take waits for never arrives:
/// the next press was taken for it, and the old take and the new one were
/// typed together.
enum Absence: Equatable {
    case sleep, lock, userSwitch
    /// Woken, unlocked, or this user's session active again.
    case back

    static let screenLocked = Notification.Name("com.apple.screenIsLocked")
    static let screenUnlocked = Notification.Name("com.apple.screenIsUnlocked")

    static let workspaceNames: [Notification.Name] = [
        NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
        NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
    ]
    static let distributedNames = [screenLocked, screenUnlocked]

    init?(_ name: Notification.Name) {
        switch name {
        case NSWorkspace.willSleepNotification: self = .sleep
        case Self.screenLocked: self = .lock
        case NSWorkspace.sessionDidResignActiveNotification: self = .userSwitch
        case NSWorkspace.didWakeNotification, Self.screenUnlocked, NSWorkspace.sessionDidBecomeActiveNotification:
            self = .back
        default: return nil
        }
    }

    /// Whether the take in flight is interrupted — its words copied, never
    /// typed — and the key forgotten. Going away, always. Coming back, only
    /// when something went through the absence unseen: a take still busy,
    /// or a held key the keyboard now says is up (`released`). Pure.
    func interrupts(busy: Bool, released: Bool) -> Bool {
        self != .back || busy || released
    }
}
