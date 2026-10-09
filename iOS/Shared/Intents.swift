import AppIntents

// Stub until the intents stage (§6.4): the control needs an action to build.
// Record or Stop becomes an AudioRecordingIntent and a LiveActivityIntent that
// checks the recorder and starts or stops.

/// The control's action (§6.3): stops when recording, else starts.
struct RecordOrStopIntent: AppIntent {
    static let title: LocalizedStringResource = "Record or Stop"

    func perform() async throws -> some IntentResult {
        .result()
    }
}
