import Foundation

/// Round 7, storage: models out of ~/Documents, and files never lost to a bad read.
extension SelfTest {
    func r7Storage(_ c: Checks) throws {
        offlineOrUnreachable(c)
    }

    /// M4: only no network is offline; anything else can be tried again.
    private func offlineOrUnreachable(_ c: Checks) {
        print("\nModelFailure, offline or unreachable")
        let offline = [URLError(.notConnectedToInternet), URLError(.networkConnectionLost), URLError(.dataNotAllowed)]
        let unreachable: [Error] = [URLError(.timedOut), URLError(.cannotConnectToHost), URLError(.cannotFindHost),
                                    URLError(.dnsLookupFailed), NSError(domain: NSPOSIXErrorDomain, code: Int(ENETUNREACH))]
        c.expect(offline.map(ModelFailure.kind) + unreachable.map(ModelFailure.kind),
                 [.offline, .offline, .offline, .unreachable, .unreachable, .unreachable, .unreachable, .unreachable],
                 "no internet, the connection lost, data not allowed: offline; a timeout or a host that does not answer: not")
        c.expect(ModelFailure.text(URLError(.timedOut)), "couldn't reach Hugging Face. Try again in a moment.",
                 "which says so, beside Try Again")
    }
}
