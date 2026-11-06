import Foundation

/// How the last take ended, for the menu's last-transcript row.
enum TakeOutcome: Equatable, Sendable {
    case typed
    /// Focus moved to another window or app before the text could land.
    case copiedFocusMoved
    /// Another app held secure input.
    case copiedBlocked(app: String)
    /// Typing failed for another reason.
    case copiedFailed
    /// No text field had focus, so typing could have fired shortcuts.
    case copiedNotEditable
}

/// Where a take is, for the welcome window's Try It step.
enum TakeStage: String, Sendable {
    case listening, transcribing, waitingForModel, typed, copied, failed
}

extension Notification.Name {
    /// Posted by `TakeSession` on the main queue at every stage change, with
    /// `userInfo["stage"]` holding a `TakeStage` raw value.
    static let takeStageChanged = Notification.Name("holdfn.takeStageChanged")
}

/// The last take, as the menu shows it. Written by `TakeSession`.
@MainActor
enum LastTake {
    static var outcome: TakeOutcome?
}

// Round-3 contracts. The take engineer implements the TakeSession side (and
// may move these into TakeSession.swift); the shell engineer implements
// `downloadedFraction` in Models/.
extension TakeSession {
    /// Ends a take nobody meant: a key combination pressed while the hotkey
    /// was held. Stops capture, discards the audio, hides the pill, and
    /// reports nothing to Health.
    func abandon() {}

    /// Ends a take because the Mac is going to sleep, locking the screen or
    /// switching user. Stops capture now; whatever was said goes to the
    /// clipboard with a notice, never typed.
    func interrupt() {}

    /// True from key-down until the take's text has landed or been copied.
    var isBusy: Bool { false }
}

extension TranscriptionModel {
    /// 0...1 while this model's weights are arriving on disk; nil when it is
    /// not downloading or the size is unknown.
    var downloadedFraction: Double? { nil }
}
