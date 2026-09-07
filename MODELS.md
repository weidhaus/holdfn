# Model weights

parrot **does not redistribute model weights**. They are downloaded by the
user, on first use, directly from Hugging Face. This file records what those
weights are licensed under, because "the user downloads it" shrinks the
question to *"is commercial use permitted"* — it does not remove it.

Verified 2026-09-04. Re-check before any release that changes the model set.

| Model | Downloaded from | Licence | Commercial use | Gated |
|---|---|---|---|---|
| Parakeet TDT 0.6B v3 (default) | `FluidInference/parakeet-tdt-0.6b-v3-coreml` | CC-BY-4.0 | Yes — upstream card says "ready for commercial/non-commercial use" | No |
| Parakeet TDT 0.6B v2 | `FluidInference/parakeet-tdt-0.6b-v2-coreml` | CC-BY-4.0 | Yes — same wording | No |
| Whisper (all sizes, incl. large-v3-turbo) | `argmaxinc/whisperkit-coreml` | MIT | Yes | No |

Upstream sources: Parakeet weights are NVIDIA's (`nvidia/parakeet-tdt-0.6b-v3`
and `-v2`), converted to Core ML by FluidInference. Whisper weights are
OpenAI's (MIT), converted to Core ML by Argmax.

## What this obliges us to do

**CC-BY-4.0 requires attribution.** Both Parakeet models carry it, so shipping
parrot — paid or free — means crediting NVIDIA somewhere the user can see it.
`parrot models list` and the README both name the model; that is the
attribution surface. Do not remove it.

MIT (Whisper) requires the copyright notice be included — see `NOTICE`.

## Open item

`FluidInference/parakeet-tdt-0.6b-v3-coreml` is internally inconsistent: the
card's metadata says `cc-by-4.0` while its prose says "Apache 2.0". Both permit
commercial use, so nothing is blocked either way, and the upstream NVIDIA
licence (CC-BY-4.0) governs the weights regardless. Worth one email to
FluidInference to have it stated consistently before you take money.
