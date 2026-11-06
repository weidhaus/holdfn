import AppKit
import SwiftUI

/// Borderless, click-through pill near the bottom of the active screen.
/// Driven by the daemon's hotkey + transcription lifecycle.
@MainActor
final class RecordingOverlay {
    enum State: Equatable {
        case hidden
        case recording
        case transcribing
    }

    private var window: NSPanel?
    private let model = OverlayModel()

    func show(_ state: State) {
        ensureWindow()
        if state == .recording {
            model.resetLevels()
            model.liveText = ""
            model.warning = nil
        }
        guard let window else { return }
        let needsAppear = !window.isVisible
        if needsAppear {
            positionAtBottomCenter(window)
            window.orderFrontRegardless()
            // Defer the state change so SwiftUI lays out in the .hidden style
            // first, then animates to the visible style on the next runloop tick.
            DispatchQueue.main.async { [model] in
                model.state = state
            }
        } else {
            model.state = state
        }
    }

    func hide() {
        model.state = .hidden
        // Let the SwiftUI scale+fade animation play out before yanking the
        // window — otherwise it just pops away.
        let window = self.window
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            window?.orderOut(nil)
        }
    }

    /// Say, in the pill and while the key is still held, that the mic is not
    /// delivering. Cleared by the first buffer that carries any signal.
    func showWarning(_ text: String) {
        model.warning = text
    }

    /// Push a new audio level (0…~1). Safe to call from any thread.
    nonisolated func pushLevel(_ level: Float) {
        Task { @MainActor in
            self.model.pushLevel(level)
        }
    }

    /// Push a live transcript hypothesis. Safe to call from any thread. The
    /// pill capsule grows to show the words; the window is already wide and
    /// transparent, so only the shadow needs recomputing.
    nonisolated func pushLiveText(_ text: String) {
        Task { @MainActor in
            self.model.liveText = text
            self.window?.invalidateShadow()
        }
    }

    /// Debug: print render diagnostics and cache the pill's content view to a
    /// PNG so the overlay can be inspected headlessly (see `overlay-test`).
    func debugSnapshot(to path: String) {
        guard let window, let view = window.contentView else {
            FileHandle.standardError.write(Data("overlay snapshot: no window/content\n".utf8))
            return
        }
        let d = "overlay: visible=\(window.isVisible) frame=\(window.frame) "
            + "state=\(model.state) liveText=\(model.liveText.count) chars\n"
        FileHandle.standardError.write(Data(d.utf8))
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }

    private func ensureWindow() {
        if window != nil { return }
        // Wide transparent window; the capsule sizes to its content and sits
        // centered inside, so showing live text needs no frame juggling.
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 64),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false

        // Fix the root view's size: NSHostingView imposes its content's ideal
        // size on the window, so an unconstrained pill collapses the panel to
        // waveform-only width and later live text gets squeezed to nothing.
        // With an explicit 560x64 stage, the capsule grows freely inside it.
        let host = NSHostingView(rootView: OverlayPill(model: model).frame(width: 560, height: 64))
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        panel.contentView = host

        window = panel
    }

    private func positionAtBottomCenter(_ window: NSPanel) {
        guard let screen = NSScreen.main else { return }
        let frame = window.frame
        let visible = screen.visibleFrame
        let x = visible.midX - frame.width / 2
        let y = visible.minY + 32
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

/// Observable state for the SwiftUI pill.
@MainActor
final class OverlayModel: ObservableObject {
    static let barCount = 6
    /// Per-bar height multiplier — center bars peak higher than edge bars.
    private static let envelope: [Float] = [0.55, 0.85, 1.0, 1.0, 0.85, 0.55]

    @Published var state: RecordingOverlay.State = .hidden
    @Published var levels: [Float] = Array(repeating: 0, count: barCount)
    @Published var liveText: String = ""
    @Published var warning: String?

    func pushLevel(_ level: Float) {
        if level > 0, warning != nil { warning = nil }
        let shaped = min(1.0, sqrt(max(0, level)) * 3.4)
        var next = [Float]()
        next.reserveCapacity(Self.barCount)
        for i in 0..<Self.barCount {
            // Small per-bar jitter so the bars don't all move in lockstep.
            let jitter = Float.random(in: 0.78...1.0)
            next.append(shaped * Self.envelope[i] * jitter)
        }
        levels = next
    }

    func resetLevels() {
        levels = Array(repeating: 0, count: Self.barCount)
    }
}

private struct OverlayPill: View {
    @ObservedObject var model: OverlayModel

    var body: some View {
        content
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(
                Capsule()
                    .fill(Color(red: 16/255, green: 18/255, blue: 18/255))
            )
            .scaleEffect(model.state == .hidden ? 0 : 1)
            .animation(
                .timingCurve(0.16, 1, 0.3, 1, duration: 0.3),
                value: model.state
            )
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .hidden, .recording:
            HStack(spacing: 10) {
                Waveform(levels: model.levels)
                    .frame(width: 54, height: 22)
                liveWords(dimmed: false)
            }
        case .transcribing:
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.8)
                    .frame(width: 54, height: 22)
                liveWords(dimmed: true)
            }
        }
    }

    /// The last stretch of the live hypothesis, tail kept visible. Until the
    /// first pass lands, a grey hint stands in while recording.
    @ViewBuilder
    private func liveWords(dimmed: Bool) -> some View {
        if model.liveText.isEmpty {
            if model.state == .recording, let warning = model.warning {
                Text(warning)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.orange)
            } else if model.state == .recording {
                Text("What's on your mind?")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
            }
        } else {
            Text(model.liveText)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(dimmed ? 0.55 : 0.92))
                .lineLimit(2)
                .truncationMode(.head)
                .frame(maxWidth: 440, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Waveform: View {
    let levels: [Float]
    private let color = Color(red: 181/255.0, green: 209/255.0, blue: 255/255.0)

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(color)
                    .frame(width: 2.5)
                    .frame(maxHeight: .infinity)
                    .scaleEffect(y: max(0.10, CGFloat(level)), anchor: .center)
                    .animation(.easeOut(duration: 0.09), value: level)
            }
        }
    }
}
