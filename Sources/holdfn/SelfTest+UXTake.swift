import AppKit
import ApplicationServices
import Foundation

/// Checks for the UX round's take work. Kept in its own file so the two
/// halves of the round never edit the same lines of SelfTest.swift.
extension SelfTest {
    func uxTake(_ c: Checks) throws {
        print("\nUX · take")
        previewTrimming(c)
        shortHolds(c)
        focusLock(c)
        clipboardPlan(c)
        pillPlacement(c)
        try vocabularyReload(c)
        liveSettings(c)
        takeCopy(c)
    }

    private func previewTrimming(_ c: Checks) {
        print("\nRecordingOverlay.trimPreview")
        // Ten points a character, spaces included: a line of 100 holds ten.
        let measure: (String) -> CGFloat = { CGFloat($0.count * 10) }
        func trim(_ text: String) -> String { RecordingOverlay.trimPreview(text, width: 100, measure: measure) }
        let long = "one two three four five six seven eight nine ten"
        let trimmed = trim(long)
        c.expect(trimmed, "… eight nine ten", "a long hypothesis keeps its newest words, behind an ellipsis")
        c.expect(trimmed.hasSuffix("ten"), true, "the newest word is always visible")
        let words = Set(long.split(separator: " ").map(String.init))
        c.expect(
            trimmed.split(separator: " ").dropFirst().allSatisfy { words.contains(String($0)) }, true,
            "and never cut mid-word")
        c.expect(
            RecordingOverlay.lineCount(trimmed.split(separator: " ").map(String.init), width: 100, measure: measure),
            2, "it fills the two lines it has")
        c.expect(trim("hello world"), "hello world", "what fits is left whole, with no ellipsis")
        c.expect(trim(""), "", "nothing is nothing")
        c.expect(trim("Let’s"), "Let’s", "one word is one word")

        let first: CGFloat = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.setPreview("Let’s")
            return model.previewTextWidth
        }
        c.expect(first < 80, true, "the first word is set at its own width, not the full pill (\(first) pt)")
        let full: CGFloat = MainActor.assumeIsolated {
            let model = OverlayModel()
            model.setPreview(String(repeating: "dictation goes on ", count: 30))
            return model.previewTextWidth
        }
        c.expect(full, OverlayModel.previewWidth, "a long one stops at the pill's measure")
    }

    private func shortHolds(_ c: Checks) {
        print("\nTakeSession.classify, short holds")
        typealias Signal = AudioCapture.TakeSignal
        let quiet = Signal(buffers: 30, peak: 0.004, leadingZeroSeconds: 0, signalSeen: true)
        let zeros = Signal(buffers: 30, peak: 0, leadingZeroSeconds: 0.5, signalSeen: false)
        let speech = Signal(buffers: 30, peak: 0.3, leadingZeroSeconds: 0, signalSeen: true)
        func classify(_ signal: Signal, held: Double) -> TakeSession.Outcome {
            TakeSession.classify(signal: signal, seconds: held, held: held)
        }
        c.expect(classify(quiet, held: 0.8), .tap, "a silent “never mind” under a second is not a failure")
        c.expect(classify(zeros, held: 0.6), .tap, "nor is a short hold of spin-up zeros")
        c.expect(classify(Signal(), held: 0.9), .tap, "nor a short hold with no buffers")
        c.expect(classify(speech, held: 0.6), .transcribe(realAudio: true), "a short “yes” is still typed")
        c.expect(classify(quiet, held: 1.2), .failed(.silence(peak: 0.004)), "a held silent take still fails")
        c.expect(classify(zeros, held: 2), .failed(.noSignal), "and exact zeros on a held take are a dead mic")
        c.expect(classify(Signal(), held: 2), .failed(.noBuffers), "as is no audio at all")
        c.expect(TakeSession.Outcome.tap.verdict, .inconclusive, "a short hold says nothing about the device")
    }

    private func focusLock(_ c: Checks) {
        print("\nTakeSession.shouldType")
        func target(_ pid: pid_t, element: pid_t?) -> FocusTarget {
            FocusTarget(pid: pid, element: element.map { AXUIElementCreateApplication($0) })
        }
        let field = target(100, element: 100)
        c.expect(TakeSession.shouldType(from: field, to: target(100, element: 100)), true, "same app, same field: type")
        c.expect(TakeSession.shouldType(from: field, to: target(200, element: 200)), false, "another app: copy instead")
        c.expect(TakeSession.shouldType(from: field, to: target(100, element: 101)), false, "another field: copy instead")
        c.expect(
            TakeSession.shouldType(from: field, to: target(100, element: nil)), true,
            "an app that stops answering Accessibility is still typed into")
        c.expect(
            TakeSession.shouldType(from: target(100, element: nil), to: field), true,
            "and so is one that only started answering")
        c.expect(TakeSession.shouldType(from: nil, to: field), true, "no frontmost app at the start: no judgement")
    }

    private func clipboardPlan(_ c: Checks) {
        print("\nTranscriptRecall clipboard plan")
        typealias Entry = TranscriptRecall.Entry
        struct Board {
            var items: [TranscriptRecall.Item]
            var changes = 0
            mutating func apply(_ step: TranscriptRecall.Step) {
                guard case .write(let new) = step else { return }
                items = new
                changes += 1
            }
        }
        let text = "Let’s move the review"
        let rich: [TranscriptRecall.Item] = [
            [Entry(type: .rtf, data: Data("{\\rtf1 hi}".utf8)), Entry(type: .string, data: Data("hi".utf8))],
            [Entry(type: .png, data: Data([0x89, 0x50, 0x4E, 0x47]))],
        ]
        let password: [TranscriptRecall.Item] = [
            [Entry(type: .string, data: Data("hunter2".utf8)),
             Entry(type: TranscriptRecall.concealedType, data: Data())],
        ]
        let other: [TranscriptRecall.Item] = [[Entry(type: .string, data: Data("copied meanwhile".utf8))]]
        func take(_ previous: [TranscriptRecall.Item], enabled: Bool = true, typed: Bool, meanwhile: Bool = false) -> Board {
            var board = Board(items: previous)
            let before = TranscriptRecall.beforeTyping(previous: previous, text: text, enabled: enabled)
            board.apply(before)
            let copiedAt = before == .leave ? nil : board.changes
            if meanwhile { board.apply(.write(other)) }
            board.apply(TranscriptRecall.afterTyping(
                typed: typed, previous: previous, text: text, copied: copiedAt != nil,
                untouched: copiedAt == board.changes))
            return board
        }
        let transcript = [TranscriptRecall.transcriptItem(text)]
        c.expect(take(rich, typed: true).items, rich, "typed: every item and type the person had comes back")
        c.expect(take(rich, typed: false).items, transcript, "not typed: the transcript stays for ⌘V")
        c.expect(
            take(rich, typed: true, meanwhile: true).items, other,
            "something copied in between is newer than both, and is left alone")
        let guarded = take(password, typed: true)
        c.expect(guarded.changes, 0, "a password manager's concealed entry is never touched")
        c.expect(take(password, typed: false).items, transcript, "unless the text would otherwise be lost")
        c.expect(take(rich, enabled: false, typed: true).changes, 0, "clipboard off: a typed take never touches it")
        c.expect(take(rich, enabled: false, typed: false).items, transcript, "a failed one still leaves the text")
        c.expect(take([], typed: true).items, [], "an empty clipboard is given back empty")
        let markers = transcript[0].map(\.type)
        c.expect(
            markers.contains(TranscriptRecall.transientType) && markers.contains(TranscriptRecall.concealedType), true,
            "holdfn's copy is marked transient and concealed for clipboard managers")
    }

    private func pillPlacement(_ c: Checks) {
        print("\nRecordingOverlay.placement")
        let laptop = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let wide = CGRect(x: 1440, y: -300, width: 5120, height: 2135)
        let screens = [laptop, wide]
        let stage = RecordingOverlay.stage
        let inset = RecordingOverlay.inset
        func place(caret: CGRect? = nil, window: CGRect? = nil) -> RecordingOverlay.Placement {
            RecordingOverlay.placement(
                anchors: .init(caret: caret, window: window), screens: screens, fallback: laptop)
        }
        /// Where the pill can reach at its tallest.
        func pill(_ p: RecordingOverlay.Placement) -> CGRect {
            let y = p.hangsFromTop
                ? p.origin.y + stage.height - inset - RecordingOverlay.tallest : p.origin.y + inset
            return CGRect(x: p.origin.x, y: y, width: stage.width, height: RecordingOverlay.tallest)
        }
        func clear(_ caret: CGRect) -> Bool { !pill(place(caret: caret)).intersects(caret) }
        func onScreen(_ p: RecordingOverlay.Placement, _ screen: CGRect) -> Bool {
            let r = pill(p)
            return r.minX >= screen.minX && r.maxX <= screen.maxX && r.minY >= screen.minY && r.maxY <= screen.maxY
        }

        let middle = CGRect(x: 700, y: 500, width: 2, height: 18)
        c.expect(
            place(caret: middle), .init(origin: CGPoint(x: 401, y: 388), hangsFromTop: true),
            "mid-screen: centred on the caret, its top 6 pt under the line")
        let nearBottom = CGRect(x: 700, y: 40, width: 2, height: 18)
        c.expect(place(caret: nearBottom).hangsFromTop, false, "near the bottom it flips above the line")
        c.expect(clear(nearBottom), true, "and still clears the caret line")
        let nearTop = CGRect(x: 700, y: 850, width: 2, height: 18)
        c.expect(place(caret: nearTop).hangsFromTop, true, "near the top it stays below")
        for caret in [middle, nearBottom, nearTop] {
            c.expect(clear(caret), true, "never over the caret line at y \(Int(caret.minY))")
            c.expect(onScreen(place(caret: caret), laptop), true, "and on the caret's screen at y \(Int(caret.minY))")
        }
        c.expect(place(caret: CGRect(x: 10, y: 500, width: 2, height: 18)).origin.x, 0, "at the left edge it slides on")
        c.expect(
            place(caret: CGRect(x: 1430, y: 500, width: 2, height: 18)).origin.x, 1440 - stage.width,
            "at the right edge too")

        let onWide = CGRect(x: 4000, y: 1000, width: 2, height: 20)
        c.expect(onScreen(place(caret: onWide), wide), true, "a caret on the ultrawide puts the pill there")
        c.expect(place(caret: onWide).origin.x, 3701, "centred on that caret")
        let wideBottom = CGRect(x: 4000, y: -280, width: 2, height: 20)
        c.expect(place(caret: wideBottom).hangsFromTop, false, "its bottom flips too, below the laptop's origin")
        c.expect(clear(wideBottom), true, "clear of the line there as well")

        let window = CGRect(x: 3000, y: 200, width: 1200, height: 800)
        c.expect(
            place(window: window), .init(origin: CGPoint(x: wide.midX - 300, y: wide.minY + 32 - inset), hangsFromTop: false),
            "no caret: bottom centre of the screen holding the focused window, not the main one")
        c.expect(
            place(), .init(origin: CGPoint(x: laptop.midX - 300, y: 32 - inset), hangsFromTop: false),
            "nothing known: bottom centre of the main screen")
        c.expect(
            place(caret: CGRect(x: -9000, y: -9000, width: 2, height: 18)).origin.x, laptop.midX - 300,
            "a caret on no screen is not believed")
    }

    private func vocabularyReload(_ c: Checks) throws {
        print("\nVocabularyFile")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-vocab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("vocabulary.txt")
        var file = VocabularyFile()
        c.expect(file.refresh(url: url), false, "no file at launch is no dictionary")
        c.expect(file.corrector == nil, true, "and nothing to correct with")
        try "Canton".write(to: url, atomically: true, encoding: .utf8)
        c.expect(file.refresh(url: url), true, "a file created after launch is picked up at the next take")
        c.expect(file.corrector?.count, 1, "with its term")
        c.expect(file.refresh(url: url), false, "an unchanged file is not read again")
        try "Canton\nMoltgraph".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: url.path)
        c.expect(file.refresh(url: url), true, "an edit is picked up by its modification time")
        c.expect(file.corrector?.count, 2, "with the new term")
        c.expect(file.corrector?.correct("cantun and moltgrap"), "Canton and Moltgraph", "which corrects at once")
        try FileManager.default.removeItem(at: url)
        c.expect(file.refresh(url: url), true, "a deleted file drops the dictionary")
        c.expect(file.corrector == nil, true, "entirely")
    }

    private func liveSettings(_ c: Checks) {
        print("\nTakeSession.Live.resolve")
        typealias Live = TakeSession.Live
        let file = Live(preview: true, keepFillers: false, stopPhrase: "over and out", clipboard: true, overlay: true)
        var edited = file
        edited.preview = false
        edited.stopPhrase = nil
        c.expect(
            Live.resolve(launch: file, fileAtLaunch: file, fileNow: edited), edited,
            "with no flags, the next take follows the file")
        var flagged = file
        flagged.preview = false
        flagged.stopPhrase = "done"
        let resolved = Live.resolve(launch: flagged, fileAtLaunch: file, fileNow: file)
        c.expect(resolved.preview, false, "--no-preview holds for the whole run")
        c.expect(resolved.stopPhrase, "done", "and so does --stop-phrase")
        c.expect(resolved.clipboard, true, "while the rest still follow the file")
    }

    private func takeCopy(_ c: Checks) {
        print("\nTakeSession copy")
        let failures: [TakeSession.TakeFailure] = [
            .noBuffers, .noSignal, .silence(peak: 0.003), .unstable("Jabra Link 390 kept reconfiguring"),
            .nothingRecognised(seconds: 2.4), .transcriptionFailed("Error Domain=FluidAudio Code=3"),
            .captureFailed("AUHAL failed (OSStatus -10875)"),
        ]
        for failure in failures {
            let message = TakeSession.message(for: failure, device: "Jabra Link 390", micGranted: true)
            let all = message.title + " " + message.body
            c.expect(message.title.hasPrefix("HoldFn"), true, "“\(message.title)” names HoldFn, capitalised")
            c.expect(
                all.contains("holdfn") || all.contains("0.003") || all.contains("Domain") || all.contains("OSStatus"),
                false, "and carries no raw error or measurement")
        }
        c.expect(
            TakeSession.pillLine(for: .noSignal, device: "Jabra Link 390", micGranted: true),
            "No signal from Jabra Link 390 · nothing typed", "the pill says what failed and that nothing was typed")
        c.expect(
            TakeSession.pillLine(for: .noSignal, device: "Jabra Link 390", micGranted: false),
            "Microphone access is off · nothing typed", "and blames the permission when that is it")
        c.expect(
            TakeSession.Delivery.blocked(holder: "Terminal", copied: true).pill,
            .ready("Terminal is blocking typing · copied, ⌘V"), "secure input names the app and the way out")
        c.expect(
            TakeSession.Delivery.focusMoved(copied: true).pill, .ready("Transcript ready · ⌘V"),
            "focus moved: the transcript waits on the clipboard")
        c.expect(
            TakeSession.Delivery.failed(copied: false).pill, .failed("Couldn’t type · nothing typed"),
            "no ⌘V when nothing was copied")
        c.expect(TakeSession.Delivery.typed.pill, nil, "a typed take just goes")

        typealias State = RecordingOverlay.State
        func lines(_ state: State, _ preview: String = "") -> String {
            let (main, helper) = state.lines(preview: preview)
            return [main, helper].compactMap { $0 }.joined(separator: " | ")
        }
        c.expect(lines(.recording(key: "Fn")), "Listening | Release Fn to finish", "listening, before any words")
        c.expect(lines(.recording(key: "Fn"), "Hi"), "Hi | Listening · release Fn to finish", "and with them")
        c.expect(
            lines(.handsFree(key: "Right Option", stopPhrase: "over and out"), "Hi"),
            "Hi | Hands-free · tap Right Option to finish or say “over and out”", "hands-free names key and phrase")
        c.expect(lines(.handsFree(key: "Fn", stopPhrase: nil)), "Hands-free | Tap Fn to finish", "no phrase, none named")
        c.expect(lines(.transcribing), "Transcribing", "transcribing says so")
        c.expect(State.ready("Copied · ⌘V").spoken, "Copied. Command V", "VoiceOver hears words, not symbols")
        c.expect(TakeSession.keyName(Hotkey.named("right-option")!), "Right Option", "keys are named as on the keyboard")
    }
}
