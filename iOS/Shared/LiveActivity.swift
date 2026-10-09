import ActivityKit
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

// Stubs until the Live Activity stage: the views follow §6.2's table, without Stop.

/// Lock Screen: the mark, "Recording" and the ticking time; when an
/// interruption stopped it, the Idle mark and what happened.
struct LockScreenView: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        HStack(alignment: .top, spacing: Studio.Space.m) {
            Mark(state: state.phase == .recording ? .listening : .idle,
                 caret: state.phase == .recording ? BrandMark.caretOnLight : .secondary)
                .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: Studio.Space.xs) {
                switch state.phase {
                case .recording:
                    Text("Recording").font(.headline)
                    Text(timerInterval: state.started ... .distantFuture, countsDown: false)
                        .font(.title2.monospacedDigit())
                    Text(state.language.name).font(.subheadline).foregroundStyle(.secondary)
                case .stoppedByCall:
                    Text("Stopped by a call at \((state.stopped ?? state.started).formatted(date: .omitted, time: .shortened))")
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

/// The Dynamic Island's mark: white lines, the Ocean caret, heavy while recording.
struct IslandMark: View {
    var body: some View {
        Mark(state: .listening, caret: BrandMark.ocean).foregroundStyle(.white)
    }
}

/// The island's compact time: Subheadline semibold, 60 pt wide.
struct IslandTime: View {
    let state: RecordingActivityAttributes.ContentState

    var body: some View {
        Text(timerInterval: state.started ... .distantFuture, countsDown: false)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .frame(width: 60)
    }
}
