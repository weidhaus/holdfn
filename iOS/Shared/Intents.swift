import ActivityKit
import AVFoundation
import AppIntents

// App Intents (§6.4) for Siri, Shortcuts, the control and the Live Activity.
// Every one acts on Engine.shared, the app's engine. The ones that start or
// stop a recording are LiveActivityIntents, so the system runs them in the
// app's process (launched in the background if needed), where the recorder
// and the Live Activity are; Start and Record or Stop are also
// AudioRecordingIntents, the documented way to record from outside the app.
// Whether one intent can adopt both is S-3's question.
//
// In Shared/ because the widget extension needs Record or Stop and Stop for
// its buttons; it never performs them.

extension Language: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Language"
    static let caseDisplayRepresentations: [Language: DisplayRepresentation] = [.german: "Deutsch", .english: "English"]
}

/// Start Recording (§6.4): a note; the language, if given, is the live
/// preview's and Apple's fallback's (§5.5), else Settings'.
struct StartRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Start Recording"
    static var description: IntentDescription { "Starts a HoldFn recording. Stop it from the Live Activity or the control." }
    /// In the background with a Live Activity; HoldFn opens when it can't record there (§6.2).
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @Parameter(title: "Language")
    var language: Language?

    init() {}

    @MainActor func perform() async throws -> some IntentResult {
        if Engine.shared.capture?.isLive != true {
            try await startRecording(language)
        }
        return .result()
    }
}

/// The control's action (§6.3): stops when recording, else starts. A
/// button, not a toggle, so a kill never leaves it showing "on".
struct RecordOrStopIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "Record or Stop"
    static var description: IntentDescription { "Stops the HoldFn recording that is running, else starts one." }
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]

    @MainActor func perform() async throws -> some IntentResult {
        if Engine.shared.capture?.isLive == true {
            Engine.shared.stop()
        } else {
            try await startRecording(nil)
        }
        return .result()
    }
}

/// Stop Recording (§6.4): the Live Activity's Stop, and Siri.
struct StopRecordingIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Recording"
    static var description: IntentDescription { "Stops the HoldFn recording that is running and keeps it." }

    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        guard Engine.shared.stop() != nil else { return .result(dialog: "HoldFn isn't recording.") }
        return .result(dialog: "Stopped.")
    }
}

extension AppIntent {
    /// Starts a note from outside the app. A recording started in the
    /// background stops without a Live Activity (AudioRecordingIntent), so
    /// with Live Activities off, or the microphone not yet allowed, HoldFn
    /// opens and records in the foreground, where the Capture sheet follows
    /// the take (§6.2). So does a session the background couldn't activate
    /// (S-3), unless a call holds the microphone. Returns once *Recording* or
    /// a failure is known: the Live Activity starts with the first buffer.
    @MainActor func startRecording(_ language: Language?) async throws {
        let engine = Engine.shared
        func record() async {
            await engine.record(.note, language: language)
            for _ in 0 ..< 40 where engine.capture?.phase == .starting {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        if !ActivityAuthorizationInfo().areActivitiesEnabled || AVAudioApplication.shared.recordPermission != .granted {
            try await continueInForeground(nil, alwaysConfirm: false)
        }
        await record()
        if engine.mayStartInForeground {
            engine.dismissCapture()
            try await continueInForeground(nil, alwaysConfirm: false)
            await record()
        }
        if case .cantStart(let words)? = engine.capture?.phase {
            engine.dismissCapture()
            throw IntentFailure(words)
        }
    }
}

#if !WIDGET_EXTENSION // only the app has recordings and App Shortcuts

/// Get Latest Transcript (§6.4): the newest finished recording's text, for
/// Shortcuts: append to a note, send, copy. The iPhone's stand-in for typing
/// at the cursor.
struct GetLatestTranscriptIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Latest Transcript"
    static var description: IntentDescription { "Returns the transcript of the newest HoldFn recording as text." }
    /// A transcript is the user's words, so a locked phone does not hand it
    /// to whoever is holding it; Siri asks for Face ID or the passcode first.
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let engine = Engine.shared
        await engine.reload()
        guard let newest = engine.recordings.first(where: { engine.status(of: $0) != .recording }) else {
            throw IntentFailure("There are no recordings yet.")
        }
        switch newest.preview {
        case nil: throw IntentFailure("The newest recording has no transcript yet. Open HoldFn to finish it.")
        case ""?: throw IntentFailure("HoldFn didn't hear any speech in the newest recording.")
        default: return .result(value: try Transcript.read(from: newest.dir).plainText)
        }
    }
}

/// Siri's phrases (§6.4), in German too (D8): AppShortcuts.xcstrings.
/// Conversations have none: they need the consent sheet (while `Ask.isEnabled`).
struct HoldFnShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartRecordingIntent(), phrases: [
            "Record with \(.applicationName)",
        ], shortTitle: "Start Recording", systemImageName: "mic")
        AppShortcut(intent: StopRecordingIntent(), phrases: [
            "Stop recording in \(.applicationName)",
        ], shortTitle: "Stop Recording", systemImageName: "stop.fill")
    }
}
#endif

/// A failure Siri and Shortcuts show as is.
struct IntentFailure: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}
