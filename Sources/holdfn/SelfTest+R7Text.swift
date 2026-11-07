import AppKit
import CoreGraphics
import Foundation
import Synchronization

/// Round 7, text and privacy: where dictated text goes, and what leaves the Mac.
extension SelfTest {
    func r7Text(_ c: Checks) throws {
        r7Clipboard(c)
        r7RecoveryClock(c)
        try r7Recall(c)
        try r7TranscriptLog(c)
        r7Redirects(c)
        r7OMLXKey(c)
        try r7Ntfy(c)
        r7KeyDowns(c)

        print("\nLicencePane.sendable")
        c.expect(LicencePane.sendable("  \n"), "Mac", "an emptied label sends Mac, never this Mac's own name")
        c.expect(LicencePane.sendable(" Studio "), "Studio", "a typed one is sent as typed, trimmed")
    }

    /// A recovery copy's two minutes count only while someone could paste
    /// it: the lock, the user switch and the way back handed in as the
    /// notifications they are, on a made-up uptime.
    private func r7RecoveryClock(_ c: Checks) {
        print("\nTranscriptRecall.OnScreen")
        typealias R = TranscriptRecall
        let lasts = R.recoveryLasts
        let awake = R.OnScreen(now: 1_000)
        let made = awake.reading(at: 1_000)
        c.expect([awake.left(of: lasts, since: made, at: 1_119), awake.left(of: lasts, since: made, at: 1_120)], [1, 0],
                 "unlocked all along: cleared two minutes after it was made")

        // The take the lock cut off is copied once the screen is locked.
        var locked = R.OnScreen(now: 0)
        locked.note(Absence.screenLocked, at: 10)
        let copied = locked.reading(at: 15)
        let behind = locked.left(of: lasts, since: copied, at: 5_000)
        locked.note(NSWorkspace.didWakeNotification, at: 5_000)
        let woken = locked.left(of: lasts, since: copied, at: 5_100)
        locked.note(Absence.screenUnlocked, at: 6_000)
        c.expect([behind, woken, locked.left(of: lasts, since: copied, at: 6_119), locked.left(of: lasts, since: copied, at: 6_120)],
                 [lasts, lasts, 1, 0],
                 "copied behind the lock: all two minutes still there, woken or not, until the screen is unlocked; gone two minutes after")

        var away = R.OnScreen(now: 0)
        let first = away.reading(at: 0)
        away.note(NSWorkspace.sessionDidResignActiveNotification, at: 60)
        away.note(Absence.screenLocked, at: 70)
        away.note(NSWorkspace.sessionDidBecomeActiveNotification, at: 3_600)
        away.note(Absence.screenUnlocked, at: 3_601)
        c.expect([away.left(of: lasts, since: first, at: 3_659), away.left(of: lasts, since: first, at: 3_660)], [1, 0],
                 "a minute, then another user's session for an hour: the second minute begins once this user is back")
    }

    /// The tap drops a keyDown unless a modifier that could be the hotkey's
    /// is down — and every chord, Fn+Delete, Option+L and ⌘W in Record a
    /// Key, still arrives. Events made here and handed to the callback;
    /// none is posted.
    private func r7KeyDowns(_ c: Checks) {
        print("\nHotkeyMonitor.wantsKeyDown")
        typealias M = HotkeyMonitor
        let fn = Hotkey.default
        let option = Hotkey.named("right-option")!
        c.expect(M.wantsKeyDown(flags: [], hotkey: fn, capturing: false), false, "typing with nothing held is passed on unread")
        c.expect(M.wantsKeyDown(flags: [.maskShift], hotkey: fn, capturing: false), false, "so are capitals")
        c.expect(M.wantsKeyDown(flags: [.maskCommand], hotkey: fn, capturing: false), false, "and ⌘ shortcuts, with Fn the key")
        c.expect(M.wantsKeyDown(flags: [.maskSecondaryFn], hotkey: fn, capturing: false), true, "Fn+Delete is looked at")
        c.expect(M.wantsKeyDown(flags: [.maskAlternate, .maskShift], hotkey: option, capturing: false), true,
                 "Option+Shift+7 with Option the key")
        c.expect(M.wantsKeyDown(flags: [.maskShift], hotkey: option, capturing: false), false, "a capital is not, with Option the key")
        c.expect(M.wantsKeyDown(flags: [.maskCommand], hotkey: fn, capturing: true), true, "Record a Key: ⌘W is looked at")
        c.expect(M.wantsKeyDown(flags: [.maskAlphaShift], hotkey: fn, capturing: true), false,
                 "Caps Lock on is no modifier held")

        print("\nhotkeyCallback, keyDown")
        let proxy = OpaquePointer(bitPattern: 1)!
        func flagsChanged(_ code: Int64, _ flags: CGEventFlags) -> CGEvent? {
            let event = CGEvent(source: nil)
            event?.type = .flagsChanged
            event?.setIntegerValueField(.keyboardEventKeycode, value: code)
            event?.flags = flags
            return event
        }
        func send(_ monitor: M, keyDown code: CGKeyCode, _ flags: CGEventFlags) {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true) else { return }
            event.flags = flags
            // Someone else's key, not one HoldFn typed.
            event.setIntegerValueField(.eventSourceUnixProcessID, value: 1)
            _ = hotkeyCallback(proxy: proxy, type: .keyDown, event: event, userInfo: Unmanaged.passUnretained(monitor).toOpaque())
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        func press(_ monitor: M, _ code: Int64, _ flags: CGEventFlags) {
            if let event = flagsChanged(code, flags) { monitor.handle(type: .flagsChanged, event: event) }
        }

        func chorded(_ key: Hotkey, by code: CGKeyCode, _ flags: CGEventFlags) -> Bool {
            let monitor = M(hotkey: key)
            monitor.stickyKeysOn = { false }
            var chorded = false
            monitor.onChord = { chorded = true }
            press(monitor, key.keyCode, [key.flag])
            send(monitor, keyDown: code, flags)
            return chorded
        }
        c.expect(chorded(fn, by: 51, [.maskSecondaryFn]), true, "Fn+Delete still drops the take")
        c.expect(chorded(option, by: 37, [.maskAlternate]), true, "Option+L still drops the take")
        c.expect(chorded(fn, by: 0, []), false, "a keyDown without the hotkey's flag never reaches the monitor")

        func recorded(_ flags: CGEventFlags) -> M.Captured? {
            let monitor = M()
            monitor.stickyKeysOn = { false }
            var captured: M.Captured?
            monitor.onCapture = { captured = $0 }
            press(monitor, 54, [])
            press(monitor, 54, [.maskCommand])
            send(monitor, keyDown: 13, flags)
            press(monitor, 54, [])
            monitor.cancelCapture()
            return captured
        }
        c.expect(recorded([.maskCommand]), .chord, "Record a Key: ⌘W is still a shortcut, not ⌘")
        c.expect(recorded([]), .key(Hotkey.named("right-command")!), "and a key with no modifier down is not looked at")
    }

    /// ntfy: https, or plain http only on the person's own network; and a
    /// push that says nothing about what happened.
    private func r7Ntfy(_ c: Checks) throws {
        print("\nPush: where, and what")
        func allowed(_ text: String) -> Bool { Push.allows(URL(string: text)!) }
        for url in [
            "https://ntfy.sh/alerts", "http://127.0.0.1:8080/alerts", "http://localhost/alerts", "http://[::1]/alerts",
            "http://10.0.0.5/alerts", "http://172.16.0.1/alerts", "http://172.31.255.254/alerts",
            "http://192.168.1.20:8090/alerts", "http://100.64.0.1/alerts", "http://100.101.102.103/alerts",
            "http://[fd7a:115c:a1e0::1]/alerts", "http://ntfy.tail1234.ts.net/alerts", "http://ntfy.local/alerts",
            "http://ntfy/alerts", "http://NTFY.LOCAL./alerts",
        ] { c.expect(allowed(url), true, "allowed: \(url)") }
        for url in [
            "http://ntfy.example.org/alerts", "http://172.32.0.1/alerts", "http://192.169.0.1/alerts",
            "http://100.128.0.1/alerts", "http://8.8.8.8/alerts", "http://[2001:db8::1]/alerts",
            "http://evil-ts.net/alerts", "http://ts.net.example.com/alerts", "ftp://ntfy.local/alerts",
            // The numbers getaddrinfo reads as 8.8.8.8, a name with its dots
            // percent-encoded, and leading zeros read two ways: decimal
            // 12.0.0.1 or octal 10.0.0.1.
            "http://134744072/alerts", "http://0x08080808/alerts", "http://8.526344/alerts", "http://ntfy%2Eexample%2Ecom/alerts",
            "http://012.0.0.1/alerts", "http://10.0.0.1%20evil.com/alerts", "http://4294967296/alerts",
        ] { c.expect(allowed(url), false, "refused: \(url)") }
        for url in ["http://167772161/alerts", "http://0x7f000001/alerts", "http://127.1/alerts", "http://ntfy%2Elocal/alerts"] {
            c.expect(allowed(url), true, "allowed, read as an address or decoded: \(url)")
        }
        c.expect(Push.request(title: "t", body: "b", urgent: true, url: URL(string: "http://ntfy.example.org/a")!, token: "tk") == nil,
                 true, "a refused address gets no request, and so no token on the wire")

        let urgent = Push.message(urgent: true)
        let cleared = Push.message(urgent: false)
        c.expect(urgent.title, "HoldFn needs a look", "the push says something needs a look")
        c.expect(cleared.title, "HoldFn is working again", "or that it is over")

        // The real send, to a stub that answers 307: the generic text, and
        // no redirect followed.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("holdfn-selftest-ntfy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let config = folder.appendingPathComponent("config.json")
        try Data(#"{"alerts_ntfy_url": "https://ntfy.test/alerts", "alerts_ntfy_token": "tk_selftest"}"#.utf8).write(to: config)
        setenv("HOLDFN_CONFIG", config.path, 1)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectStub.self]
        let session = URLSession.refusingRedirects(configuration)
        defer {
            unsetenv("HOLDFN_CONFIG")
            session.invalidateAndCancel()
            try? FileManager.default.removeItem(at: folder)
        }
        RedirectStub.reset()
        let task = MainActor.assumeIsolated { Push.send(urgent: true, session: session) }
        let deadline = Date().addingTimeInterval(5)
        while task?.state != .completed, Date() < deadline { usleep(20_000) }
        let sent = RedirectStub.bodies().first.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        c.expect(sent?["title"] as? String, urgent.title, "the push carries the generic title")
        c.expect(sent?["message"] as? String, urgent.body, "and the generic text, nothing from the alert")
        c.expect(RedirectStub.hosts(), ["ntfy.test"], "and a 307 from the ntfy server is not followed")
    }

    /// A new oMLX key replaces the old one in place. The keychain only with
    /// `--keychain`, under a scratch service name.
    private func r7OMLXKey(_ c: Checks) {
        let refused = OMLXKey.Refused(status: errSecInteractionNotAllowed).localizedDescription
        c.expect(refused.hasPrefix("The keychain refused the oMLX key: ") && refused.count > 36, true,
                 "a key the keychain refuses is said in the pane, in the keychain's words")
        guard keychain else {
            print("\nOMLXKey.store — skipped: needs --keychain")
            return
        }
        print("\nOMLXKey.store")
        setenv("HOLDFN_OMLX_SERVICE", "com.holdfn.selftest.\(UUID().uuidString)", 1)
        defer {
            try? OMLXKey.store(nil)
            unsetenv("HOLDFN_OMLX_SERVICE")
        }
        try? OMLXKey.store("first")
        try? OMLXKey.store("second")
        c.expect(OMLXKey.typed(), "second", "a new key replaces the old one")
        try? OMLXKey.store("")
        c.expect(OMLXKey.typed(), nil, "and an empty one clears it")
    }

    /// A server answering 307 to another host: oMLX and Polar get the 307,
    /// and nothing reaches the other host. The real transports, on the real
    /// delegate, over a stub protocol — nothing leaves this process.
    private func r7Redirects(_ c: Checks) {
        print("\nRefuseRedirects")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RedirectStub.self]
        let session = URLSession.refusingRedirects(configuration)
        defer { session.invalidateAndCancel() }
        RedirectStub.reset()

        var request = URLRequest(url: URL(string: "https://omlx.test/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer omlx-key", forHTTPHeaderField: "Authorization")
        request.httpBody = Data("take.wav".utf8)
        let take = request
        let omlx = try? runBlocking { () -> Int in
            let (_, response) = try await OMLX.send(take, session: session)
            return (response as? HTTPURLResponse)?.statusCode ?? 0
        }
        c.expect(omlx, 307, "oMLX: the 307 is the answer")

        let polar = try? runBlocking {
            await PolarURLSessionTransport(session: session).post(URL(string: "https://polar.test/activate")!, body: Data("{}".utf8))
        }
        if case .http(let status, _, _) = polar { c.expect(status, 307, "Polar: the 307 is the answer, which is no licence verdict") } else {
            c.expect("\(String(describing: polar))", "http 307", "Polar: the 307 is the answer")
        }
        c.expect(RedirectStub.hosts(), ["omlx.test", "polar.test"], "and neither take, key nor token went on to elsewhere.test")
        c.expect(URLSession.noRedirects.delegate is RefuseRedirects, true, "the session oMLX, Polar and ntfy use refuses them")
        c.expect(PolarURLSessionTransport().session === URLSession.noRedirects, true, "Polar's transport uses it by default")
    }

    /// `log_transcripts` into its own owner-only, capped file — a scratch
    /// one here.
    private func r7TranscriptLog(_ c: Checks) throws {
        print("\nTranscriptLog")
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("holdfn-selftest-log-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: folder) }
        let log = folder.appendingPathComponent("transcripts.log")
        func mode(_ url: URL) throws -> Int? {
            (try fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
        }
        TranscriptLog.append("first take", took: 0.5, to: log)
        c.expect(try mode(log), 0o600, "created owner-only")
        c.expect(try String(contentsOf: log, encoding: .utf8).hasSuffix(" 0.50s first take\n"), true, "one line per take")

        try Data(repeating: 0x61, count: TranscriptLog.cap).write(to: log)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: log.path)
        TranscriptLog.append("after the cap", took: 1, to: log)
        let older = log.appendingPathExtension("1")
        c.expect(try fm.attributesOfItem(atPath: older.path)[.size] as? Int, TranscriptLog.cap, "a full log moves aside")
        c.expect(try String(contentsOf: log, encoding: .utf8).hasSuffix(" 1.00s after the cap\n"), true, "and a new one starts")
        TranscriptLog.append("again", took: 1, to: log)
        c.expect(try mode(log), 0o600, "an existing file is made owner-only too")
        c.expect(TranscriptLog.url.path.hasSuffix("Library/Caches/holdfn/transcripts.log"), true,
                 "kept with the caches, which Uninstall removes")
        try fm.removeItem(at: log)
        Uninstall.done = true
        TranscriptLog.append("during Uninstall", took: 1, to: log)
        Uninstall.done = false
        c.expect(fm.fileExists(atPath: log.path), false, "and a take landing while it does writes none back")
    }

    /// The last transcript: a day, then gone; 0600 from its first byte; and
    /// the switch read at each take. On the scratch file `run` points
    /// HOLDFN_LAST_TRANSCRIPT at.
    private func r7Recall(_ c: Checks) throws {
        print("\nTranscriptRecall: 24 hours")
        typealias R = TranscriptRecall
        let fm = FileManager.default
        c.expect(R.fileURL.path.contains("Library/Caches/holdfn"), false, "a scratch file, never the person's own")
        defer { try? R.clear() }
        func age(_ hours: Double) throws {
            try fm.setAttributes([.modificationDate: Date().addingTimeInterval(-hours * 3_600)], ofItemAtPath: R.fileURL.path)
        }
        R.save("an hour old")
        try age(23)
        c.expect(R.load(), "an hour old", "under a day old: Copy Last Transcript has it")
        try age(24.5)
        R.expire()
        c.expect(fm.fileExists(atPath: R.fileURL.path), false, "a day old: the minute timer deletes it")
        R.save("read late")
        try age(25)
        c.expect(R.load(), nil, "and a read that comes first gets nothing")
        c.expect(fm.fileExists(atPath: R.fileURL.path), false, "but deletes it all the same")
        c.expect(R.keptFor, 86_400.0, "kept for 24 hours")

        R.save("private")
        let folder = R.fileURL.deletingLastPathComponent()
        let mode = try fm.attributesOfItem(atPath: R.fileURL.path)[.posixPermissions] as? NSNumber
        c.expect(mode?.intValue, 0o600, "written 0600")
        c.expect(try fm.contentsOfDirectory(atPath: folder.path).filter { $0.hasPrefix(".") }, [],
                 "with no temporary file left beside it")

        typealias Live = TakeSession.Live
        let on = Live(preview: false, keepFillers: true, stopPhrase: nil, clipboard: false, overlay: true)
        var off = on
        off.recall = false
        c.expect(Live.resolve(launch: on, fileAtLaunch: on, fileNow: off).recall, false,
                 "the switch turned off applies from the next take")
        c.expect(Live.resolve(launch: off, fileAtLaunch: off, fileNow: on).recall, true, "and back on")
        c.expect(Live.resolve(launch: off, fileAtLaunch: on, fileNow: on).recall, false, "--no-recall holds for the run")
    }

    /// A take's copies, on a named pasteboard handed to `TranscriptRecall`:
    /// no check writes the person's own clipboard.
    private func r7Clipboard(_ c: Checks) {
        print("\nTranscriptRecall: copies cleared, pastes settled")
        typealias R = TranscriptRecall
        let results: [(String, String, String)] = MainActor.assumeIsolated {
            var out: [(String, String, String)] = []
            func note(_ actual: Any?, _ expected: Any?, _ label: String) {
                out.append((String(describing: actual), String(describing: expected), label))
            }
            let general = R.board
            let ledger = R.ledger
            let board = NSPasteboard(name: .init("holdfn-selftest-\(UUID().uuidString)"))
            R.board = board
            defer {
                R.board = general
                R.ledger = ledger
                board.releaseGlobally()
            }
            func text() -> String? { board.string(forType: .string) }

            note(R.copy("take one", as: .recovery), true, "a take that could not be typed is copied")
            note(text(), "take one", "onto the board HoldFn was handed")
            note(Set(board.types ?? []).isSuperset(of: [R.autoGeneratedType, R.concealedType]), true,
                 "marked auto-generated and concealed")
            R.clearCopy(board.changeCount, on: board)
            note(text(), nil, "its time up and nothing copied since: cleared")

            _ = R.copy("take two", as: .recovery)
            let second = board.changeCount
            board.clearContents()
            board.setString("the person’s", forType: .string)
            R.clearCopy(second, on: board)
            note(text(), "the person’s", "something copied since is the person's: left alone")
            note(R.recoveryLasts, 120.0, "a recovery copy has two minutes")

            let original = R.item("the person’s", .ordinary)
            _ = R.copy("pasted take", as: .paste)
            R.ledger.pasted(.init(saved: [original], restorable: true, ours: false, written: board.changeCount))
            R.putBack(written: board.changeCount)
            note(text(), "the person’s", "a paste's wait over, or a quit inside it: what it covered is back")
            note(R.ledger.pending == nil, true, "and nothing is owed any more")
            note([R.restoreScope(ours: false) == [], R.restoreScope(ours: true) == .currentHostOnly], [true, true],
                 "the person's own copy goes back as any copy does, to Universal Clipboard too; HoldFn's stays on this Mac")

            _ = R.copy("pasted take", as: .paste)
            R.ledger.pasted(.init(saved: [original], restorable: false, ours: false, written: board.changeCount))
            R.putBack(written: board.changeCount)
            note(board.pasteboardItems?.isEmpty ?? true, true,
                 "what may not go back stays gone, and the transcript does not take its place")
            return out
        }
        for (actual, expected, label) in results { c.expect(actual, expected, label) }
    }
}

/// Answers every request to a `.test` host with a 307 to elsewhere.test, and
/// that one with a 200 — which only a followed redirect would reach.
private final class RedirectStub: URLProtocol, @unchecked Sendable {
    private static let seen = Mutex<[(host: String, body: Data)]>([])
    static func reset() { seen.withLock { $0 = [] } }
    static func hosts() -> [String] { seen.withLock { $0.map(\.host) } }
    static func bodies() -> [Data] { seen.withLock { $0.map(\.body) } }

    /// URLSession hands a protocol the body as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4_096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { break }
            data.append(buffer, count: count)
        }
        return data
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let host = url.host() ?? ""
        let body = Self.body(of: request)
        Self.seen.withLock { $0.append((host, body)) }
        if host == "elsewhere.test" {
            let ok = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
            client.urlProtocol(self, didReceive: ok, cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: Data("followed".utf8))
            client.urlProtocolDidFinishLoading(self)
            return
        }
        let target = URL(string: "https://elsewhere.test/collect")!
        let moved = HTTPURLResponse(
            url: url, statusCode: 307, httpVersion: "HTTP/1.1", headerFields: ["Location": target.absoluteString])!
        var next = request
        next.url = target
        client.urlProtocol(self, wasRedirectedTo: next, redirectResponse: moved)
        client.urlProtocol(self, didReceive: moved, cacheStoragePolicy: .notAllowed)
        client.urlProtocolDidFinishLoading(self)
    }
}
