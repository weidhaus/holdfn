import Foundation

/// Attribution required by the licences of what holdfn is built from.
///
/// Apache-2.0 and CC-BY-4.0 both require attribution to reach the user, not
/// merely to sit in a repository — so this is reachable from the app, not just
/// from GitHub. Apache-2.0 also requires stating whether a component was
/// modified; none are, and it says so.
///
/// The models are downloaded at runtime rather than redistributed, which
/// removes most redistribution obligations but not the attribution.
enum Notices {
    static let text = """
        holdfn

        Copyright © 2026 Justus-Constantin Weidhaus. All rights reserved.

        Recording

        holdfn records your microphone while you hold the push-to-talk key
        and transcribes it on this Mac. If you use it to capture anyone but
        yourself, laws on recording conversations differ by country, state
        and situation, and in many places every participant must consent.
        Complying with the law that applies to you is yours to do.

        Open source

        holdfn uses the following components, unmodified. Their licences are
        reproduced in full at the links given.

        FluidAudio — Apache License 2.0
          https://github.com/FluidInference/FluidAudio

        Sparkle — MIT License
          Copyright © 2006-2013 Andy Matuschak, © 2009-2013 Elgato Systems
          GmbH, © 2011-2014 Kornel Lesiński, © 2015-2017 Mayur Pawashe and
          others. Includes ed25519 by Orson Peters (zlib licence).
          https://github.com/sparkle-project/Sparkle

        swift-argument-parser, swift-asn1, swift-collections,
        swift-crypto — Apache License 2.0
          https://github.com/apple/swift-argument-parser
          Includes the NOTICE files distributed with swift-asn1 and
          swift-crypto.

        swift-transformers, swift-jinja — Apache License 2.0
          https://github.com/huggingface/swift-transformers

        WhisperKit — MIT License
          https://github.com/argmaxinc/WhisperKit

        yyjson — MIT License
          https://github.com/ibireme/yyjson

        Speech and speaker models

        Downloaded from Hugging Face when first needed, and stored on this
        Mac. They are not redistributed with holdfn.

        Parakeet TDT 0.6B v3 (Core ML) — CC BY 4.0
          NVIDIA, converted to Core ML by Fluid Inference.
          https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml

        Whisper (Core ML) — MIT License
          OpenAI, converted to Core ML by Argmax.
          https://huggingface.co/argmaxinc/whisperkit-coreml
        """

    /// Written beside the app's other files so it can be opened, quoted in a
    /// support mail, or read without launching anything.
    static func write(to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("ACKNOWLEDGEMENTS.txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
