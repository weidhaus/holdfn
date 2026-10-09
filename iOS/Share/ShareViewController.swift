import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// HoldFn in the share sheet for audio and video files (§6.5), named in
/// Config/HoldFnShare-Info.plist. It copies each file into the App Group's
/// Inbox/ and does nothing heavy: the app moves Inbox files into recordings
/// and transcribes them at its next launch or foreground.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        let model = ShareImport()
        let host = UIHostingController(rootView: ShareSheet(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)

        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        Task { await model.run(providers) }
    }
}

/// One shared file and what became of it.
struct SharedFile: Identifiable {
    let id = UUID()
    var name: String
    /// nil while copying; "" when added; else why not.
    var problem: String?
}

@MainActor @Observable
final class ShareImport {
    private(set) var files: [SharedFile] = []
    private(set) var done = false

    /// The App Group the app reads (Shared/Store.swift's `AppGroup`).
    nonisolated static let inbox = FileManager.default
        .containerURL(forSecurityApplicationGroupIdentifier: "group.com.holdfn.HoldFn")?
        .appending(path: "Inbox", directoryHint: .isDirectory)

    func run(_ providers: [NSItemProvider]) async {
        for provider in providers {
            guard let type = provider.registeredTypeIdentifiers.first(where: {
                UTType($0)?.conforms(to: .audiovisualContent) == true
            }) else { continue }
            files.append(SharedFile(name: provider.suggestedName ?? "Recording"))
            let index = files.count - 1
            let (name, problem) = await Self.add(provider, type: type)
            files[index].name = name ?? files[index].name
            files[index].problem = problem
        }
        done = true
    }

    /// Copies the file out of the provider into the extension's temporary
    /// folder, checks that AVFoundation can read its audio, then moves it to
    /// Inbox/. Returns the file name and "" or the problem.
    private static func add(_ provider: NSItemProvider, type: String) async -> (String?, String) {
        let staged: URL
        do {
            staged = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                    // The provider's file exists only during this call.
                    guard let url else { return continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                    let copy = FileManager.default.temporaryDirectory
                        .appending(path: UUID().uuidString, directoryHint: .isDirectory)
                        .appending(path: url.lastPathComponent)
                    do {
                        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try FileManager.default.copyItem(at: url, to: copy)
                        continuation.resume(returning: copy)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } catch {
            return (nil, error.localizedDescription)
        }
        let name = staged.lastPathComponent
        defer { try? FileManager.default.removeItem(at: staged.deletingLastPathComponent()) }

        let tracks = (try? await AVURLAsset(url: staged).loadTracks(withMediaType: .audio)) ?? []
        guard !tracks.isEmpty else { return (name, "HoldFn can't read this file.") }
        guard let inbox else { return (name, "HoldFn can't reach its folder.") }
        do {
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: staged, to: unique(name, in: inbox))
            return (name, "")
        } catch {
            return (name, error.localizedDescription)
        }
    }

    /// "Memo.m4a", else "Memo 2.m4a", "Memo 3.m4a".
    private static func unique(_ name: String, in folder: URL) -> URL {
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appending(path: name)
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appending(path: ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}

/// The file name, "Added to HoldFn. It's transcribed when you open HoldFn."
/// or why not, and Done (§6.5).
private struct ShareSheet: View {
    let model: ShareImport
    let done: () -> Void

    var body: some View {
        NavigationStack {
            List(model.files) { file in
                VStack(alignment: .leading, spacing: 4) {
                    Text(file.name).font(.body.weight(.semibold))
                    switch file.problem {
                    case nil:
                        ProgressView().accessibilityLabel("Adding")
                    case ""?:
                        Text("Added to HoldFn. It's transcribed when you open HoldFn.").foregroundStyle(.secondary)
                    case let problem?:
                        Label(problem, systemImage: "exclamationmark.triangle.fill")
                    }
                }
                .padding(.vertical, 4)
            }
            .overlay {
                if model.done, model.files.isEmpty {
                    ContentUnavailableView("No Audio", systemImage: "waveform", description: Text("HoldFn can't read this file."))
                }
            }
            .navigationTitle("HoldFn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: done).disabled(!model.done)
                }
            }
        }
    }
}
