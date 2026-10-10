import SwiftUI

/// Recordings, the root (§5.2): grouped by day, newest first; search; swipe
/// to delete; the capture bar over the list.
struct LibraryView: View {
    @Environment(Engine.self) private var engine
    @Binding var sheet: Sheet?
    @Binding var holding: Bool
    /// A hold released after 0.4 s: open the new recording.
    let open: (Recording.ID) -> Void
    /// `-HoldFnSearch <terms>` starts with a search, for screenshots.
    @State private var search = UserDefaults.standard.string(forKey: "HoldFnSearch") ?? ""
    /// While searching: each match's best line, its terms in semibold.
    @State private var matches: [Recording.ID: AttributedString?]?
    @State private var renaming: Recording?
    @State private var copies = 0

    var body: some View {
        let shown = matches.map { found in engine.recordings.filter { found[$0.id] != nil } } ?? engine.recordings
        List {
            ForEach(Self.days(shown), id: \.0) { day, recordings in
                Section(Format.day(day)) {
                    ForEach(recordings) { recording in
                        NavigationLink(value: recording.id) {
                            LibraryRow(recording: recording, match: matches?[recording.id] ?? nil)
                        }
                        .swipeActions {
                            // No confirmation: Recently Deleted undoes it (§5.2, §7).
                            Button("Delete", systemImage: "trash", role: .destructive) { Task { await engine.delete(recording) } }
                        }
                        .contextMenu { menu(recording) }
                    }
                }
            }
        }
        .overlay {
            if engine.recordings.isEmpty {
                ContentUnavailableView("No Recordings", systemImage: "mic",
                                       description: Text("Tap the record button, or touch and hold it to record while you hold."))
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
            }
        }
        .navigationTitle("Recordings")
        // Under the title, revealed by pulling down: at the bottom, iOS 26 would put it
        // below the capture bar; always shown, it would collapse the large title.
        .searchable(text: $search, placement: .navigationBarDrawer, prompt: "Search recordings")
        .task(id: SearchKey(query: search, recordings: engine.recordings)) {
            matches = await LibrarySearch.run(search, in: engine.recordings)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Settings", systemImage: "gearshape") { sheet = .settings }
            }
        }
        .safeAreaBar(edge: .bottom) { CaptureBar(sheet: $sheet, holding: $holding, open: open) }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .modifier(RenameAlert(recording: $renaming))
        .sensoryFeedback(.success, trigger: copies)
    }

    /// Copy Transcript, Share…, Rename…, Delete (§5.2).
    @ViewBuilder private func menu(_ recording: Recording) -> some View {
        if recording.preview?.isEmpty == false {
            Button("Copy Transcript", systemImage: "doc.on.doc") {
                guard let text = try? Transcript.read(from: recording.dir).plainText else { return }
                copy(text)
                copies += 1
            }
            ShareLink(items: recording.markdownFiles) { Label("Share…", systemImage: "square.and.arrow.up") }
        }
        Button("Rename…", systemImage: "pencil") { renaming = recording }
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await engine.delete(recording) } }
    }

    /// Newest day first; within a day, newest first (the store's order).
    private static func days(_ recordings: [Recording]) -> [(Date, [Recording])] {
        Dictionary(grouping: recordings) { Calendar.current.startOfDay(for: $0.meta.started) }
            .sorted { $0.key > $1.key }
            .map { ($0.key, $0.value) }
    }
}

private struct SearchKey: Equatable {
    let query: String
    let recordings: [Recording]
}

/// One row: the title, the metadata, then the state line or the preview
/// (§5.2, §5.7). One VoiceOver element.
struct LibraryRow: View {
    @Environment(Engine.self) private var engine
    let recording: Recording
    /// While searching: the matching line.
    var match: AttributedString?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(recording.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(Studio.textPrimary)
            metadata
            if let match {
                Text(match).font(.subheadline).foregroundStyle(Studio.textSecondary).lineLimit(2)
            } else {
                stateLine
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// "👥 11:05 · 24:40 · Deutsch": person.2 for conversations, a tray for imports.
    private var metadata: some View {
        var parts = [Format.time(recording.meta.started)]
        if recording.meta.ended != nil { parts.append(Format.duration(recording.duration)) }
        parts.append(recording.language.name)
        if recording.meta.recovered == true { parts.append("Recovered") }
        return HStack(spacing: Studio.Space.xs) {
            switch recording.kind {
            case .conversation: Image(systemName: "person.2").accessibilityLabel("Conversation")
            case .imported: Image(systemName: "square.and.arrow.down").accessibilityLabel("Imported")
            case .note: EmptyView()
            }
            Text(parts.joined(separator: " · "))
        }
        .font(.subheadline)
        .foregroundStyle(Studio.textSecondary)
    }

    /// The state line replaces the preview while there is something to say (§5.7).
    @ViewBuilder private var stateLine: some View {
        Group {
            switch engine.status(of: recording) {
            case .recording:
                if case .recording(let since)? = engine.capture?.phase {
                    HStack(spacing: Studio.Space.xs) {
                        RecordingDot()
                        Text("Recording")
                        Text(timerInterval: since ... .distantFuture, countsDown: false).monospacedDigit()
                    }
                    .foregroundStyle(Studio.recordingInk)
                } else {
                    Text("Starting…")
                }
            case .saving: Text("Saving…")
            case .waitingForModel: Text("Waiting for the \(recording.language.english) speech model")
            case .waitingToTranscribe: Text("Waiting to transcribe")
            case .transcribing(let fraction): Text("Transcribing… \(Format.percent(fraction))").monospacedDigit()
            case .summarising: Text("Summarising…")
            case .noSpeech: Text("No speech")
            case .transcribeFailed: Problem("Couldn't transcribe")
            case .ready:
                Text(recording.summary?.overview.nonEmpty ?? recording.preview ?? "").lineLimit(2)
            }
        }
        .font(.subheadline)
        .foregroundStyle(Studio.textSecondary)
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}

/// The capture bar (§5.1, §5.3): the language menu, the record button and
/// Conversation, over the list, all glass, never glass-prominent. The thumb
/// doesn't move: the Capture sheet's Stop takes the record button's place.
struct CaptureBar: View {
    @Environment(Engine.self) private var engine
    @Binding var sheet: Sheet?
    @Binding var holding: Bool
    let open: (Recording.ID) -> Void
    /// Settings' language: changing it here changes the default too.
    @AppStorage(Prefs.language) private var language = Language.preferred

    var body: some View {
        VStack(spacing: Studio.Space.s) {
            // Above the button while it is held; the button itself doesn't move.
            if holding, let capture = engine.capture, capture.isLive {
                HoldPanel(capture: capture)
            }
            bar
        }
        .padding(.horizontal, Studio.Space.l)
        .padding(.bottom, Studio.Space.s)
    }

    private var bar: some View {
        HStack {
            Menu {
                Picker("Language", selection: $language) {
                    ForEach(Language.allCases) { Text($0.name).tag($0) }
                }
            } label: {
                // As Conversation: without room, the chevrons drop, then the name shortens.
                ViewThatFits(in: .horizontal) {
                    Label(language.name, systemImage: "chevron.up.chevron.down").labelStyle(TrailingIcon())
                    Text(language.name)
                    Text(language.locale.language.languageCode?.identifier.uppercased() ?? language.name)
                }
                .lineLimit(1)
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Language, \(language.name)")
            .frame(maxWidth: .infinity, alignment: .leading)

            RecordButton(isRecording: holding && engine.capture?.isLive == true) {
                holding = true
                Task { await engine.record(.note, language: language) }
            } release: { held in
                holding = false
                // Released sooner, it was a tap: the recording goes on and the sheet opens.
                if held >= 0.4, let id = engine.stop() { open(id) }
            } tap: {
                Task { await engine.record(.note, language: language) }
            }

            Button {
                // The consent sheet first (§4), while it is on.
                if Ask.isEnabled { sheet = .consent } else { Task { await engine.record(.conversation, language: language) } }
            } label: {
                // A 402 pt iPhone leaves each side about 140 pt beside the centred
                // button: without room, the symbol drops first, then the word.
                ViewThatFits(in: .horizontal) {
                    Label("Conversation", systemImage: "person.2")
                    Text("Conversation")
                    Image(systemName: "person.2")
                }
            }
            .buttonStyle(.glass)
            .accessibilityLabel("Conversation")
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
}

/// HoldFn's key, on glass (§5.3): a 72 pt circle; a 26 pt `recordingInk`
/// circle at rest, a 22 pt rounded square while recording. It records from
/// touch-down, so it is a gesture on the glass rather than a Button, which
/// fires on touch-up. VoiceOver: "Record" or "Stop"; a double-tap is a tap,
/// and touch and hold isn't offered (§5.10).
struct RecordButton: View {
    let isRecording: Bool
    /// Touch-down.
    let press: () -> Void
    /// Touch-up, after this many seconds.
    let release: (TimeInterval) -> Void
    /// VoiceOver's double-tap: hands-free.
    let tap: () -> Void
    @GestureState private var pressed = false
    @State private var downAt = Date.distantPast
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        RecordGlyph(isRecording: isRecording)
            .frame(width: 72, height: 72)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
            // GestureState resets on lift and on cancel alike, so a release is never missed.
            .gesture(DragGesture(minimumDistance: 0).updating($pressed) { _, state, _ in state = true }, isEnabled: !voiceOver)
            .onChange(of: pressed) { _, down in
                if down {
                    downAt = .now
                    press()
                } else {
                    release(Date.now.timeIntervalSince(downAt))
                }
            }
            .accessibilityElement()
            .accessibilityLabel(isRecording ? "Stop" : "Record")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tap() }
    }
}

/// The dot at rest, the rounded square while recording.
struct RecordGlyph: View {
    let isRecording: Bool

    var body: some View {
        if isRecording {
            RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Studio.recordingInk).frame(width: 22, height: 22)
        } else {
            Circle().fill(Studio.recordingInk).frame(width: 26, height: 26)
        }
    }
}

/// Touch and hold (§5.3): a glass panel above the button with the level bars
/// and the live words, the Mac overlay's grammar.
private struct HoldPanel: View {
    let capture: Engine.Capture

    var body: some View {
        VStack(alignment: .leading, spacing: Studio.Space.s) {
            if case .recording = capture.phase {
                LevelBars(levels: capture.levels)
            } else {
                HStack(spacing: Studio.Space.s) {
                    ProgressView()
                    Text("Starting…").foregroundStyle(Studio.textSecondary)
                }
                .frame(height: 36)
            }
            if !capture.live.finalized.isEmpty || !capture.live.volatile.isEmpty {
                LiveWords(text: capture.live).lineLimit(4)
            }
        }
        .padding(Studio.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 24))
    }
}

/// The title, then the symbol: "Deutsch ⌃⌄", as a menu's value reads.
private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Studio.Space.xs) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}

/// Library search (§5.2): titles, summaries, transcripts; case- and
/// diacritic-insensitive; every term must appear (Chronato's rule). Each
/// match comes with its best line, the terms in semibold, no colour.
enum LibrarySearch {
    /// nil while not searching.
    static func run(_ query: String, in recordings: [Recording]) async -> [Recording.ID: AttributedString?]? {
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !terms.isEmpty else { return nil }
        // ponytail: reads every transcript per search; cache them if a Library of hundreds feels slow.
        return await Task.detached {
            var found: [Recording.ID: AttributedString?] = [:]
            for recording in recordings {
                guard !Task.isCancelled else { break }
                let lines = Self.lines(of: recording)
                guard terms.allSatisfy({ term in ([recording.title] + lines).contains { $0.localizedStandardContains(term) } })
                else { continue }
                // The line with the most terms, the first on a tie; none when only the title matched.
                let best = lines.map { line in (line, terms.filter { line.localizedStandardContains($0) }.count) }
                    .max { $0.1 < $1.1 }
                found[recording.id] = best.flatMap { $0.1 > 0 ? highlight($0.0, terms) : nil }
            }
            return found
        }.value
    }

    private static func lines(of recording: Recording) -> [String] {
        var lines: [String] = []
        if let summary = recording.summary {
            lines += [summary.overview] + summary.keyPoints + summary.decisions + summary.actionItems.map(\.line)
        }
        lines += (try? Transcript.read(from: recording.dir))?.segments.map(\.text) ?? []
        return lines
    }

    /// The line from a little before its first match, the terms in semibold.
    static func highlight(_ line: String, _ terms: [String]) -> AttributedString {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        var text = line
        if let first = terms.compactMap({ line.range(of: $0, options: options)?.lowerBound }).min(),
           line.distance(from: line.startIndex, to: first) > 60 {
            text = "…" + line[line.index(first, offsetBy: -30)...]
        }
        var out = AttributedString(text)
        for term in terms {
            var from = out.startIndex
            while from < out.endIndex, let range = out[from...].range(of: term, options: options) {
                out[range].font = .subheadline.weight(.semibold)
                from = range.upperBound
            }
        }
        return out
    }
}
