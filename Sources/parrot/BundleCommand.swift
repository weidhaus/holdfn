import ArgumentParser
import Foundation

/// Build a distributable .app, without installing anything.
///
/// The same wrapper the installer makes — same Info.plist, same generated
/// icon, same identifier-pinned designated requirement — put somewhere of your
/// choosing and signed with whatever identity you name. A release artifact has
/// to be the bundle the daemon actually runs; rebuilding an approximation of
/// it in a shell script is how the two quietly drift apart.
struct BundleCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "bundle",
        abstract: "Build a signed parrot.app for distribution."
    )

    @Option(name: .long, help: "Directory to write parrot.app into.")
    var output: String

    @Option(
        name: .long,
        help: "Signing identity. Defaults to the local development certificate.")
    var identity: String?

    func run() throws {
        let installer = Install()
        let (identity, name) = try self.identity.map { ($0, $0) } ?? installer.defaultSigningIdentity()

        let fm = FileManager.default
        let directory = URL(
            fileURLWithPath: (output as NSString).expandingTildeInPath, isDirectory: true)
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)

        let binary = Bundle.main.executablePath ?? CommandLine.arguments[0]
        let destination = directory.appendingPathComponent("parrot.app", isDirectory: true)

        _ = try installer.makeAppBundle(
            binary: binary, destination: destination, identity: identity)

        print("✓ \(destination.path)")
        print("  signed by: \(name)\(name == identity ? "" : " (\(identity))")")
        if !Install.usesTimestamp(identity: identity) {
            print("  ! not timestamped — notarization needs a Developer ID identity")
        }
    }
}
