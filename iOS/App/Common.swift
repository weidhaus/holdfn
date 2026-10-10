import AVFoundation
import SwiftUI

/// Chronato's formats (§2): durations `m:ss` or `h:mm:ss`; "14:20" today,
/// else "Fri, 9 Oct, 17:30". Fixed patterns in English, as the UI (D8): the
/// region's would make "Thu 8. Oct" and "0:40", which reads as a duration.
enum Format {
    /// English, as the UI (D8), in the iPhone's region, for spoken durations.
    static let locale = Locale(identifier: "en_" + (Locale.current.region?.identifier ?? "US"))

    static func duration(_ seconds: TimeInterval) -> String { Transcript.clock(Int(max(0, seconds)) * 1000) }

    static func time(_ date: Date) -> String { date.clockTime }

    /// The Library's sections: Today, Yesterday, else "Fri, 9 Oct".
    static func day(_ date: Date) -> String {
        if Calendar.current.isDateInToday(date) { return "Today" }
        if Calendar.current.isDateInYesterday(date) { return "Yesterday" }
        return dayFormat.string(from: date)
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, d MMM"
        return f
    }()

    /// "Today, 14:20", "Yesterday, 18:02", else "Fri, 9 Oct, 17:30".
    static func dayAndTime(_ date: Date) -> String { "\(day(date)), \(time(date))" }

    /// "14:20" today, else "Fri, 9 Oct, 17:30".
    static func when(_ date: Date) -> String {
        Calendar.current.isDateInToday(date) ? time(date) : dayAndTime(date)
    }

    /// "42 seconds", "1 hour, 5 minutes", for VoiceOver.
    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(max(0, seconds))).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide).locale(locale))
    }

    /// "40 %", as the spec writes it; only for what is measured (§5.8).
    static func percent(_ fraction: Double) -> String { "\(Int(min(1, max(0, fraction)) * 100)) %" }
}

/// An error: the symbol and words, both `errorInk` (§2).
struct Problem: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text).foregroundStyle(Studio.errorInk)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Studio.errorInk)
        }
    }
}

/// A warning: the system's orange symbol, the words in `textPrimary` (§2).
struct Warning: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Label {
            Text(text).foregroundStyle(Studio.textPrimary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
    }
}

/// A command row, as Chronato's: a `textPrimary` title with a tinted symbol,
/// never tinted text (§2).
struct CommandLabel: View {
    @Environment(\.isEnabled) private var isEnabled
    let title: String
    let systemImage: String

    init(_ title: String, _ systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(Studio.textPrimary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.tint)
        }
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// The recording dot, `recordingInk`, never alone: always beside the word
/// *Recording* and a ticking time (§2).
struct RecordingDot: View {
    var size: CGFloat = 8

    var body: some View {
        Image(systemName: "circle.fill")
            .font(.system(size: size))
            .foregroundStyle(Studio.recordingInk)
            .accessibilityHidden(true)
    }
}

/// The app icon, large once: 88 pt in onboarding, 56 pt in Settings › About
/// (§2). An image set copied from Branding/AppIcon-iOS-1024.png.
struct AppIconImage: View {
    let size: CGFloat

    var body: some View {
        Image("Brandmark")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.separator, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }
}

/// The live words (§5.3): finalised in `textPrimary`, the volatile tail in
/// `textSecondary`. Only the last few hundred characters, so the newest words
/// stay in view without scrolling.
struct LiveWords: View {
    let text: LivePreview.Text

    var body: some View {
        let finalized = text.finalized.count > 400 ? "…" + text.finalized.suffix(400) : text.finalized
        Text("\(Text(finalized).foregroundStyle(Studio.textPrimary))\(Text(text.volatile).foregroundStyle(Studio.textSecondary))")
    }
}

/// Six level bars in `accentInk`, newest last; hidden from VoiceOver. With
/// Reduce Motion they are drawn still: the ticking time and *Recording* show
/// the mic is live (§5.9).
struct LevelBars: View {
    let levels: [Float]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let still: [Float] = [0.3, 0.55, 0.75, 0.45, 0.65, 0.4]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array((reduceMotion ? Self.still : levels).enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Studio.accentInk)
                    .frame(width: 6, height: 6 + 30 * CGFloat(level))
            }
        }
        .frame(height: 36)
        .accessibilityHidden(true)
    }
}

extension MeetingSummary {
    /// The Summary tab as plain text, for Copy and Share (§5.4).
    var plainText: String {
        var blocks = overview.isEmpty ? [] : [overview]
        func list(_ heading: String, _ items: [String]) {
            if !items.isEmpty { blocks.append(([heading] + items.map { "• \($0)" }).joined(separator: "\n")) }
        }
        list("Key points", keyPoints)
        list("Decisions", decisions)
        list("Action items", actionItems.map(\.line))
        return blocks.joined(separator: "\n\n")
    }
}

extension MeetingSummary.ActionItem {
    /// Prose; the owner after a dash (§5.4).
    var line: String { owner.map { "\(task) — \($0)" } ?? task }
}

/// Copy (§5.4, §5.8): "Copied" only after the pasteboard write.
@MainActor func copy(_ text: String) {
    UIPasteboard.general.string = text
    AccessibilityNotification.Announcement("Copied").post()
}

/// Share › Audio (§5.4): an `.m4a` exported from the recording's audio only
/// when it is shared.
struct AudioToShare: Transferable {
    let recording: Recording

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .mpeg4Audio) { item in
            SentTransferredFile(try await Engine.shared.audioToShare(item.recording))
        }
    }
}

extension Recording {
    /// The folder's Markdown, for Share › Markdown: transcript.md and summary.md, when there.
    var markdownFiles: [URL] {
        ["summary.md", "transcript.md"].map { dir.appending(path: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Rename… (§5.2, §5.4): an empty name goes back to the summary's title or the time.
struct RenameAlert: ViewModifier {
    @Environment(Engine.self) private var engine
    @Binding var recording: Recording?
    @State private var name = ""

    func body(content: Content) -> some View {
        content
            .alert("Rename Recording", isPresented: Binding { recording != nil } set: { if !$0 { recording = nil } }) {
                TextField("Name", text: $name)
                Button("Rename") {
                    if let recording { Task { await engine.rename(recording, to: name) } }
                }
                Button("Cancel", role: .cancel) {}
            }
            .onChange(of: recording) { _, new in if let new { name = new.title } }
    }
}

/// Microphone not allowed (§5.3): no sheet, an alert with Open Settings.
struct MicrophoneAlert: ViewModifier {
    @Environment(Engine.self) private var engine
    @Environment(\.openURL) private var openURL
    /// Off while a sheet is up that shows its own.
    var enabled = true

    func body(content: Content) -> some View {
        content.alert("HoldFn can't use the microphone",
                      isPresented: Binding { enabled && engine.capture?.phase == .micDenied } set: { if !$0 { engine.dismissCapture() } }) {
            Button("Open Settings") { openURL(URL(string: UIApplication.openSettingsURLString)!) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow it in Settings › Apps › HoldFn.")
        }
    }
}
