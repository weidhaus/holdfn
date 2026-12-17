import ArgumentParser
import Foundation

/// Translate a text through the take's own path (`Translator`): the
/// language read, the model, the guard. Hidden; for checking a model by
/// hand. `--download` fetches HoldFn's model first, as the page's Download
/// does.
struct TranslateText: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "translate", abstract: "Translate a text as a take would be (debug).", shouldDisplay: false)

    @Option(name: .long, help: "The language to write in: de, fr, es, …")
    var to: String

    @Option(name: .long, help: "\"holdfn\" (default) or an oMLX model as omlx:<name>.")
    var model: String?

    @Flag(name: .long, help: "Download HoldFn's model first, if it isn't here.")
    var download = false

    @Flag(name: .long, help: "Print the model's reply as it came, with no guard.")
    var raw = false

    @Option(name: .long, help: "With --raw: run it this many times in one process, timing each (the first loads the model).")
    var times = 1

    @Argument(help: "The text.")
    var text: String

    func run() throws {
        guard let target = TranslateLanguage.find(to) else {
            FileHandle.standardError.write(Data("unknown language: \(to)\n".utf8))
            throw ExitCode(1)
        }
        if download { try MainActor.assumeIsolated { try fetch() } }
        var settings = TranslateSettings()
        settings.on = true
        settings.target = target.code
        settings.model = TranslateModel(stored: model)
        settings.timeout = 120
        let request = TranslateRequest(target: target, settings: settings)
        let text = self.text
        if raw {
            let source = TranslatePlan.source(of: text, target: target.code, fallback: "en") ?? target
            let model = settings.model
            for run in 1...max(times, 1) {
                let started = Date()
                let reply = try runBlocking { try await Translation.attempt(text, from: source, to: target, model: model, timeout: 120) }
                FileHandle.standardError.write(Data(String(format: "run %d: %.2fs\n", run, Date().timeIntervalSince(started)).utf8))
                if run == 1 { print(reply) }
            }
            LocalTranslator.shared.unload()
            return
        }
        let result = try runBlocking { () -> (String, String?, Double) in
            let started = Date()
            let outcome = await Translator.run(text, request: request, vocabulary: [])
            return (outcome.text, outcome.fallback.map { $0.line() }, Date().timeIntervalSince(started))
        }
        LocalTranslator.shared.unload()
        print(result.0)
        FileHandle.standardError.write(Data(String(format: "%.2fs%@\n", result.2, result.1.map { " · \($0)" } ?? "").utf8))
    }

    @MainActor
    private func fetch() throws {
        let download = TranslateModelDownload.shared
        guard download.state != .ready else { return }
        download.start()
        var shown = -1
        while true {
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            switch download.state {
            case .downloading(let done):
                let percent = Int(done * 100)
                if percent / 10 != shown / 10 {
                    shown = percent
                    FileHandle.standardError.write(Data("downloading \(percent)%\n".utf8))
                }
            case .checking, .absent: continue
            case .ready:
                FileHandle.standardError.write(Data("downloaded \(TranslateGemma.path().path)\n".utf8))
                return
            case .failed(let why):
                FileHandle.standardError.write(Data("download failed: \(why)\n".utf8))
                throw ExitCode(1)
            }
        }
    }
}
