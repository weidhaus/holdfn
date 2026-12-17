# Model weights

HoldFn **does not redistribute model weights**. They are downloaded by the
user, on first use, directly from Hugging Face. This file records what those
weights are licensed under, because "the user downloads it" shrinks the
question to *"is commercial use permitted"* — it does not remove it.

Verified 2026-09-04. Re-check before any release that changes the model set.

| Model | Downloaded from | Licence | Commercial use | Gated |
|---|---|---|---|---|
| Parakeet TDT 0.6B v3 (default) | `FluidInference/parakeet-tdt-0.6b-v3-coreml` | CC-BY-4.0 | Yes — upstream card says "ready for commercial/non-commercial use" | No |
| Parakeet TDT 0.6B v2 | `FluidInference/parakeet-tdt-0.6b-v2-coreml` | CC-BY-4.0 | Yes — same wording | No |
| Whisper (all sizes, incl. large-v3-turbo) | `argmaxinc/whisperkit-coreml` | MIT | Yes | No |
| Qwen3 4B Instruct 2507, 4-bit MLX (iPhone summaries, only after Download is tapped; row added 2026-10-11) | `mlx-community/Qwen3-4B-Instruct-2507-4bit`, revision `50d427756c6b1b2fe0c0a10f67fbda1fc8e82c1b` | Apache-2.0 (Qwen's card for `Qwen/Qwen3-4B-Instruct-2507`) | Yes | No |
| TranslateGemma 4B, GGUF Q4_K_M (Translate, Pro; only after Download is pressed; row added 2026-12-17) | `mradermacher/translategemma-4b-it-GGUF`, file `translategemma-4b-it.Q4_K_M.gguf`, revision `d37868f759d2f817a43d28dd80cf9f982ffa62fd`, 2,489,909,760 bytes, sha256 checked | Gemma Terms of Use (Google's `google/translategemma-4b-it`) | Yes, within the Gemma Prohibited Use Policy. Downloaded by the user, not redistributed; the NOTICE line below is shown in About › Acknowledgements | No (the quantised copy is not gated) |
| Speaker model (iPhone conversations; row added 2026-10-10) | `FluidInference/speaker-diarization-coreml`, the offline Community-1 files | CC-BY-4.0 (the card's metadata says `scoped-cc-by-4.0`; its NOTICE.md gives the scope) | Yes | No |

Upstream sources: Parakeet weights are NVIDIA's (`nvidia/parakeet-tdt-0.6b-v3`
and `-v2`), converted to Core ML by FluidInference. Whisper weights are
OpenAI's (MIT), converted to Core ML by Argmax. The speaker model is
pyannote's `speaker-diarization-community-1` (with its WeSpeaker embedding),
converted to Core ML by FluidInference.

**HoldFn for iPhone** downloads Parakeet v3 and the speaker model the same way,
through FluidAudio, and the summary model, Qwen's weights converted to MLX by
mlx-community, through swift-huggingface when the owner taps Download, into its own container (`iOS/`, design/holdfn-ios-spec.md
§7). Its attribution surface is Settings › About › Acknowledgements.

## What this obliges us to do

**CC-BY-4.0 requires attribution.** Both Parakeet models carry it, so shipping
HoldFn — paid or free — means crediting NVIDIA somewhere the user can see it.
`holdfn models list` and the README both name the model; that is the
attribution surface. Do not remove it.

MIT (Whisper) requires the copyright notice be included — see `NOTICE`.

**Gemma Terms of Use** (TranslateGemma) require passing on the notice
"Gemma is provided under and subject to the Gemma Terms of Use found at
ai.google.dev/gemma/terms" and the use restrictions of the Prohibited Use
Policy. HoldFn does not redistribute the weights; the notice is in `NOTICE`
and in About › Acknowledgements. The model runs with llama.cpp (MIT, `NOTICE`).

## Open item

`FluidInference/parakeet-tdt-0.6b-v3-coreml` is internally inconsistent: the
card's metadata says `cc-by-4.0` while its prose says "Apache 2.0". Both permit
commercial use, so nothing is blocked either way, and the upstream NVIDIA
licence (CC-BY-4.0) governs the weights regardless. Worth one email to
FluidInference to have it stated consistently before you take money.
