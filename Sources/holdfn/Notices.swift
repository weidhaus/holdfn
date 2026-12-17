import Foundation

/// Attribution required by the licences of what holdfn is built from.
///
/// Apache-2.0 and CC-BY-4.0 both require attribution to reach the user, not
/// merely to sit in a repository — so this is reachable from the app, not just
/// from GitHub. Apache-2.0 also requires stating whether a component was
/// modified; none are, and it says so. fastcluster's BSD licence asks for its
/// notice in full.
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
          Fluid Inference.
          https://github.com/FluidInference/FluidAudio
          https://www.apache.org/licenses/LICENSE-2.0

        VBx — Apache License 2.0
          Copyright 2021–2024 BUT Speech@FIT. Compiled into FluidAudio.
          https://github.com/BUTSpeechFIT/VBx
          https://www.apache.org/licenses/LICENSE-2.0

        fastcluster — BSD 2-Clause License
          Compiled into FluidAudio.

          Copyright:
            * Until package version 1.1.23: © 2011 Daniel Müllner
              <https://danifold.net>
            * All changes from version 1.1.24 on: © Google Inc.
              <https://www.google.com>
          All rights reserved.

          Redistribution and use in source and binary forms, with or without
          modification, are permitted provided that the following conditions
          are met:

            * Redistributions of source code must retain the above copyright
              notice, this list of conditions and the following disclaimer.
            * Redistributions in binary form must reproduce the above
              copyright notice, this list of conditions and the following
              disclaimer in the documentation and/or other materials provided
              with the distribution.

          THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
          "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
          LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS
          FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
          COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT,
          INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
          BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
          LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
          CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
          LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN
          ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
          POSSIBILITY OF SUCH DAMAGE.

        Sparkle — MIT License
          Copyright © 2006-2013 Andy Matuschak, © 2009-2013 Elgato Systems
          GmbH, © 2011-2014 Kornel Lesiński, © 2015-2017 Mayur Pawashe and
          others. Includes ed25519 by Orson Peters (zlib licence).
          https://github.com/sparkle-project/Sparkle

        llama.cpp — MIT License
          Copyright (c) 2023-2026 The ggml authors. Runs Translate's model.
          https://github.com/ggml-org/llama.cpp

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
          https://creativecommons.org/licenses/by/4.0/

        Parakeet TDT 0.6B v2 (Core ML) — CC BY 4.0
          NVIDIA, converted to Core ML by Fluid Inference.
          https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v2-coreml
          https://creativecommons.org/licenses/by/4.0/

        Whisper (Core ML) — MIT License
          OpenAI, converted to Core ML by Argmax.
          https://huggingface.co/argmaxinc/whisperkit-coreml

        Translation model

        Downloaded from Hugging Face only when you press Download on the
        Translate page, and stored on this Mac. Not redistributed with
        holdfn.

        TranslateGemma 4B (GGUF, Q4_K_M) — Gemma Terms of Use
          Google, quantised by mradermacher.
          https://huggingface.co/mradermacher/translategemma-4b-it-GGUF
          Gemma is provided under and subject to the Gemma Terms of Use
          found at ai.google.dev/gemma/terms
        """

    /// Written beside the app's other files so it can be opened, quoted in a
    /// support mail, or read without launching anything.
    static func write(to directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("ACKNOWLEDGEMENTS.txt")
        try text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
