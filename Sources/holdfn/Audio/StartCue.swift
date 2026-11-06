import AppKit

/// A tick in the ear when a take starts listening, for VoiceOver users: the
/// pill says "Listening", and nothing is announced while the mic is open
/// (`RecordingOverlay.State.spoken`). Only into headphones — from speakers
/// the microphone would hear it.
@MainActor
enum StartCue {
    /// The system's own, quiet: a tick, not an alert.
    private static let tick: NSSound? = {
        let sound = NSSound(named: "Tink")
        sound?.volume = 0.25
        return sound
    }()

    /// The output is asked only once VoiceOver is known to be on. Pure, so
    /// `selftest` can drive it.
    nonisolated static func plays(voiceOver: Bool, headphones: @autoclosure () -> Bool) -> Bool {
        voiceOver && headphones()
    }

    static func play() {
        guard plays(voiceOver: NSWorkspace.shared.isVoiceOverEnabled, headphones: AudioDevices.outputIsHeadphones())
        else { return }
        tick?.stop()
        tick?.play()
    }
}
