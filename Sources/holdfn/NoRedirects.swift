import Foundation

/// A redirect is answered, never followed. URLSession otherwise follows a
/// 307 or 308 with the same body and headers to wherever it points: a take's
/// audio and the oMLX key, a licence key, an ntfy token — to a host nobody
/// typed. The 3xx comes back as the answer instead, which each caller already
/// treats as a server saying something unexpected.
final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

extension URLSession {
    /// oMLX, Polar and ntfy. Ephemeral too: nothing they say is cached or
    /// kept as a cookie on disk.
    static let noRedirects = refusingRedirects(.ephemeral)

    static func refusingRedirects(_ configuration: URLSessionConfiguration) -> URLSession {
        URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }
}
