import Foundation

/// A swappable transcriber.
///
/// The daemon's closures capture the transcriber once and run for the life of
/// the process, so changing model from the menu needs a level of indirection.
/// Swapping only happens after the replacement has finished warming up, so a
/// take is never handed a model that is still loading — or worse, still
/// downloading.
final class TranscriberHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var _current: any Transcriber
    private var _modelID: String

    init(_ transcriber: any Transcriber, modelID: String) {
        _current = transcriber
        _modelID = modelID
    }

    var current: any Transcriber {
        lock.lock()
        defer { lock.unlock() }
        return _current
    }

    var modelID: String {
        lock.lock()
        defer { lock.unlock() }
        return _modelID
    }

    func swap(to transcriber: any Transcriber, modelID: String) {
        lock.lock()
        defer { lock.unlock() }
        _current = transcriber
        _modelID = modelID
    }
}
