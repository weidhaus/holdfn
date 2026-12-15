import Foundation

/// Snippets: a phrase said in a take typed as the user's own text.
extension SelfTest {
    func snippets(_ c: Checks) throws {
        print("\nSnippets.expand")
        let mine = [
            Snippet(trigger: "my email", text: "me@example.com"),
            Snippet(trigger: "My phone number", text: "+49 30 1234567"),
            Snippet(trigger: "my phone", text: "PHONE"),
            Snippet(trigger: "", text: "nothing said"),
            Snippet(trigger: "my address", text: ""),
        ]
        func expand(_ text: String) -> String { Snippets.expand(text, with: mine) }
        c.expect(expand("My email."), "me@example.com", "a take that is only the trigger is the snippet, without the full stop")
        c.expect(expand("Send it to my email, please."), "Send it to me@example.com, please.",
                 "inside a sentence, the punctuation around it stays")
        c.expect(expand("Call my phone number tomorrow."), "Call +49 30 1234567 tomorrow.",
                 "the longest trigger wins over a shorter one at the same word")
        c.expect(expand("My e-mail"), "me@example.com", "a word the model hyphenated still matches")
        c.expect(expand("my e mail and my phone-number"), "me@example.com and +49 30 1234567",
                 "so does one it split, and two in one take")
        c.expect(expand("Emailing my team"), "Emailing my team", "a trigger's words in a row, not parts of words")
        c.expect(expand("My address is here"), "My address is here", "a snippet with no text changes nothing")
        c.expect(Snippets.expand("my email", with: []), "my email", "no snippets, nothing changed")

        print("\nSnippets file")
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("holdfn-selftest-snippets-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let url = dir.appendingPathComponent("snippets.json")
        var file = SnippetFile()
        c.expect([file.refresh(url: url), file.snippets.isEmpty], [false, true], "no file: no snippets")
        try Snippets.write(Array(mine.prefix(2)), to: url)
        c.expect(Snippets.read(url), Array(mine.prefix(2)), "written and read back as they were")
        c.expect((try? fm.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int), 0o600,
                 "written owner-only: it holds the user's own details")
        c.expect([file.refresh(url: url), file.refresh(url: url)], [true, false], "picked up once it appears, read once")
        try fm.removeItem(at: url)
        c.expect([file.refresh(url: url), file.snippets.isEmpty], [true, true], "dropped when the file goes")
    }
}
