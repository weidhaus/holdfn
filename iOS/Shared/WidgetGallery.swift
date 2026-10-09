import SwiftUI

/// Debug aid, as Chronato's: with `-HoldFnRenderWidgets YES` the app renders
/// the control and every Live Activity state, light and dark, to
/// Documents/WidgetGallery/*.png, with the views the widget extension uses.
/// Copy them out with `xcrun simctl get_app_container booted com.holdfn.HoldFn data`.
/// The frames only approximate the system's (sizes of a 6.3" iPhone); the
/// Dynamic Island is always black, so it has one rendering.
@MainActor
enum WidgetGallery {
    static func renderIfRequested() {
        #if DEBUG && !WIDGET_EXTENSION
        guard UserDefaults.standard.bool(forKey: "HoldFnRenderWidgets") else { return }
        let dir = URL.documentsDirectory.appendingPathComponent("WidgetGallery", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let started = Date(timeIntervalSinceNow: -192)
        let recording = RecordingActivityAttributes.ContentState(
            phase: .recording, started: started, language: .german, input: "iPhone Microphone")

        for scheme in [ColorScheme.light, .dark] {
            let suffix = scheme == .light ? "light" : "dark"
            // The Lock Screen's material, roughly, in each appearance.
            let material = scheme == .light ? Color(white: 0.93) : Color(white: 0.15)
            for phase in RecordingActivityAttributes.ContentState.Phase.allCases {
                var state = recording
                state.phase = phase
                state.stopped = phase == .recording ? nil : started.addingTimeInterval(130)
                render(LockScreenView(state: state)
                    .frame(width: 370)
                    .background(material)
                    .clipShape(.rect(cornerRadius: 22)),
                       scheme, dir, "activity-lockscreen-\(phase)-\(suffix)")
            }
            // The control (§6.3): Control Center's round button with its
            // name below, and the Lock Screen's; the Action button shows the
            // symbol alone in the island.
            render(VStack(spacing: 6) {
                Image(systemName: "mic")
                    .font(.title2)
                    .frame(width: 64, height: 64)
                    .background(scheme == .light ? Color(white: 0.85) : Color(white: 0.25), in: .circle)
                Text("HoldFn Recording").font(.caption2)
            }
            .padding(12)
            .background(scheme == .light ? Color(white: 0.75) : Color(white: 0.08)),
                   scheme, dir, "control-controlcenter-\(suffix)")
            render(Image(systemName: "mic")
                .font(.title3)
                .frame(width: 50, height: 50)
                .background(.ultraThinMaterial, in: .circle)
                .padding(12)
                .background(scheme == .light ? Color(red: 0.55, green: 0.65, blue: 0.8) : Color(red: 0.1, green: 0.15, blue: 0.3)),
                   scheme, dir, "control-lockscreen-\(suffix)")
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
        render(VStack(spacing: Studio.Space.s) {
            HStack(alignment: .top) {
                IslandMark().frame(width: 36, height: 36).padding(.leading, Studio.Space.xs)
                Spacer()
                ElapsedTime(state: recording, font: .title2).fixedSize().padding(.trailing, Studio.Space.xs)
            }
            IslandExpandedBottom(state: recording)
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
