import SwiftUI

/// Debug aid, as Chronato's: with `-HoldFnRenderWidgets YES` the app renders
/// the control and every Live Activity state, light and dark, to
/// Documents/WidgetGallery/*.png. Copy them out with
/// `xcrun simctl get_app_container booted com.holdfn.HoldFn data`. The frames
/// only approximate the system's (sizes of a 6.3" iPhone).
@MainActor
enum WidgetGallery {
    static func renderIfRequested() {
        #if DEBUG && !WIDGET_EXTENSION
        guard UserDefaults.standard.bool(forKey: "HoldFnRenderWidgets") else { return }
        let dir = URL.documentsDirectory.appendingPathComponent("WidgetGallery", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let started = Date(timeIntervalSinceNow: -192)

        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .light ? "light" : "dark"
            for phase in RecordingActivityAttributes.ContentState.Phase.allCases {
                let state = RecordingActivityAttributes.ContentState(
                    phase: phase, started: started, stopped: phase == .recording ? nil : .now, language: .german)
                render(LockScreenView(state: state)
                    .frame(width: 370)
                    .background(scheme == .light ? Color(white: 0.93) : Color(white: 0.15))
                    .clipShape(.rect(cornerRadius: 22)),
                       scheme, dir, "activity-lockscreen-\(phase)-\(suffix)")
            }
            // Control Center's round button; on the Lock Screen and the Action button the system draws the symbol alone.
            render(Image(systemName: "mic")
                .font(.title2)
                .frame(width: 64, height: 64)
                .background(scheme == .light ? Color(white: 0.85) : Color(white: 0.25), in: .circle)
                .padding(8),
                   scheme, dir, "control-\(suffix)")
            // The marks the surfaces use, large enough to check the geometry.
            render(HStack(spacing: 16) {
                Mark().frame(width: 64, height: 64)
                ForEach([BrandMark.State.idle, .listening, .transcribing, .attention], id: \.self) {
                    Mark(state: $0).frame(width: 64, height: 64)
                }
            }
            .padding(16)
            .background(scheme == .light ? Color.white : Color.black),
                   scheme, dir, "marks-\(suffix)")
        }

        // The Dynamic Island is always dark.
        let recording = RecordingActivityAttributes.ContentState(phase: .recording, started: started, language: .german)
        render(HStack {
            IslandMark().frame(width: 22, height: 22)
            Spacer(minLength: 120) // the camera
            IslandTime(state: recording)
        }
        .padding(.horizontal, 14)
        .frame(height: 37)
        .background(.black, in: .capsule),
               .dark, dir, "island-compact-recording")
        render(IslandMark().frame(width: 22, height: 22).padding(7).background(.black, in: .circle),
               .dark, dir, "island-minimal-recording")
        render(HStack {
            IslandMark().frame(width: 36, height: 36)
            Spacer()
            IslandTime(state: recording)
        }
        .padding(18)
        .frame(width: 371)
        .background(.black, in: .rect(cornerRadius: 44)),
               .dark, dir, "island-expanded-recording")
        print("WidgetGallery: wrote \(dir.path)")
        #endif
    }

    private static func render(_ view: some View, _ scheme: ColorScheme, _ dir: URL, _ name: String) {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme))
        renderer.scale = 3
        try? renderer.uiImage?.pngData()?.write(to: dir.appendingPathComponent("\(name).png"))
    }
}
