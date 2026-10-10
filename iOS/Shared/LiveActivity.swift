import ActivityKit
import AppIntents
import SwiftUI

/// Every recording's Live Activity (§6.2). Nothing static: what changes is
/// in the state. In Shared/ so the app can start it and render it for the gallery.
struct RecordingActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, CaseIterable {
            case recording, stoppedByCall, stoppedByOtherApp
        }

        var phase: Phase
        /// When the recording started: the timer ticks from here.
        var started: Date
        /// When an interruption stopped it.
        var stopped: Date?
        var language: Language
        /// "iPhone Microphone" (§6.2's Lock Screen).
        var input = ""
    }
}

/// Starts and ends the recording's Live Activity (§6.2). The engine calls it:
/// started with the first buffer, ended at Stop at once, or by an
/// interruption showing what happened, which the default dismissal keeps on
/// the Lock Screen for up to four hours.
@MainActor
enum LiveActivitySync {
    static func start(_ state: RecordingActivityAttributes.ContentState) {
        // Only the app starts Live Activities; the widget extension shares this file.
        #if !WIDGET_EXTENSION
        end(nil)
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        do {
            _ = try Activity.request(attributes: RecordingActivityAttributes(), content: ActivityContent(state: state, staleDate: nil))
        } catch {
            recorderLog.error("Live Activity not started: \(error.localizedDescription, privacy: .public)")
        }
        #endif
    }

    /// nil: Stop, gone at once. A stopped state: the interruption, kept.
    static func end(_ final: RecordingActivityAttributes.ContentState?) {
        #if !WIDGET_EXTENSION
        for activity in Activity<RecordingActivityAttributes>.activities {
            let id = activity.id
            Task { await apply(final, to: id) }
        }
        #endif
    }

    /// At launch: every "Recording" activity goes at once.
    static func endLeftovers() {
        #if !WIDGET_EXTENSION
        for activity in Activity<RecordingActivityAttributes>.activities where activity.content.state.phase == .recording {
            let id = activity.id
            Task { await apply(nil, to: id) }
        }
        #endif
    }

    /// Activity isn't Sendable, so it is looked up here and never crosses an actor boundary.
    private nonisolated static func apply(_ final: RecordingActivityAttributes.ContentState?, to id: String) async {
        guard let activity = Activity<RecordingActivityAttributes>.activities.first(where: { $0.id == id }) else { return }
        if let final {
            await activity.end(ActivityContent(state: final, staleDate: nil), dismissalPolicy: .default)
        } else {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}

// MARK: - Views (§6.1, §6.2), shared so the app's widget gallery renders them
//
// The system's containers and text styles, buttons .bordered with
// .tint(.primary); the only colour is the caret, which is also the live
// element: heavy and coloured while recording, thin and grey once stopped.
// No transcript text: it is private and would not fit the 4 KB budget.

/// Lock Screen and banner: the mark, "Recording" and the ticking time, the
/// language and input, Stop; once an interruption stopped it, the Idle mark
/// and what happened, no button.
struct LockScreenView: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: Studio.Space.m) {
            Mark(state: state.phase == .recording ? .listening : .idle,
                 caret: state.phase == .recording ? BrandMark.caretOnLight : .secondary)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: Studio.Space.xs) {
                switch state.phase {
                case .recording:
                    // Stop beside the time; the language and input below both, full width.
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: Studio.Space.xs) {
                            Text("Recording").font(.headline)
                            ElapsedTime(state: state, font: .title2)
                        }
                        Spacer(minLength: Studio.Space.s)
                        StopButton()
                    }
                    Text(state.detail).font(.subheadline).foregroundStyle(.secondary)
                case .stoppedByCall:
                    Text("Stopped by a call at \((state.stopped ?? state.started).clockTime)")
                        .font(.headline)
                    Text("Everything before is kept.").font(.subheadline).foregroundStyle(.secondary)
                case .stoppedByOtherApp:
                    Text("Stopped: another app took the microphone").font(.headline)
                    Text("Everything before is kept.").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Studio.Space.l)
    }
}

extension RecordingActivityAttributes.ContentState {
    /// "Deutsch · iPhone Microphone".
    var detail: String { [language.name, input].filter { !$0.isEmpty }.joined(separator: " · ") }
}

/// The ticking time, monospaced digits (§6.1); nothing else animates.
struct ElapsedTime: View {
    let state: RecordingActivityAttributes.ContentState
    let font: Font

    var body: some View {
        Text(timerInterval: state.started ... .distantFuture, countsDown: false)
            .font(font.weight(.semibold).monospacedDigit())
            // A timer Text claims all the width it gets; this keeps it to "0:00:00".
            .frame(maxWidth: 120, alignment: .leading)
    }
}

/// Stop Recording (§6.4), a LiveActivityIntent: it runs in the app's
/// process, where the recorder is.
struct StopButton: View {
    var body: some View {
        Button(intent: StopRecordingIntent()) {
            Label("Stop", systemImage: "stop.fill")
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .font(.subheadline.weight(.semibold))
    }
}

/// The Dynamic Island's mark, always on black: white lines and the heavy
/// Ocean caret of *Listening*.
struct IslandMark: View {
    var body: some View {
        Mark(state: .listening, caret: BrandMark.ocean)
            .foregroundStyle(.white)
            .accessibilityElement()
            .accessibilityLabel("HoldFn, recording")
    }
}

/// The island's compact time: Subheadline semibold, 60 pt wide.
struct IslandTime: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        Text(timerInterval: state.started ... .distantFuture, countsDown: false)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .frame(width: 60, alignment: .trailing)
    }
}

/// The expanded island's bottom: "Recording · Deutsch" and Stop.
struct IslandExpandedBottom: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        HStack {
            Text("Recording · \(state.language.name)").font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: Studio.Space.s)
            StopButton()
        }
    }
}
