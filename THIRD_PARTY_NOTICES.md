# Third-party notices

## Distributed in the source snapshot or macOS ZIP

| Component | Origin and license |
| --- | --- |
| FluidAudio, pinned at `5be40c5efd544dfa8dcc6feea22c8068e5a10763` | [Apache-2.0](LICENSES/FluidAudio-Apache-2.0.txt) · [pinned upstream](https://github.com/FluidInference/FluidAudio/tree/5be40c5efd544dfa8dcc6feea22c8068e5a10763). The release links its Swift TTS code and copies its LuxTTS English G2P bundle. |
| FluidAudio G2P, lexicons and other components documented by upstream | [Exact upstream G2P and lexicon notices](LICENSES/FluidAudio-ThirdParty/LuxTtsEnglishG2P-LICENSE.md) and [upstream third-party notice directory](LICENSES/FluidAudio-ThirdParty). These components have their own terms; they are not covered solely by the main FluidAudio license. |
| RNNoise v0.1.1, including its original embedded weights | [BSD-3-Clause (COPYING)](LICENSES/RNNoise-BSD-3-Clause.txt) · [Authors](LICENSES/RNNoise-AUTHORS.txt) · [upstream tag](https://github.com/xiph/rnnoise/tree/v0.1.1). The source snapshot carries the upstream tarball. The app includes the compiled dylib, not an independently redistributed model archive. |
| Synthetic A/B WAV demonstrations | Manufactured from built-in or synthetic voices using the engines below. [Methodology, source prompts, and processing](Resources/Examples/Methodology.md). These files do not contain the user's voice reference or real recordings. Model and upstream conditions still apply. |

The original application source, icon, and branding have no new license grant in this release. Third-party files retain their upstream rights and notices. No model checkpoint files, external service credentials, or personal voice data are included.

## Downloaded separately at the user's request

The five speech model checkpoints are **not shipped** with the app or in the source repository. Their published terms apply when downloading and using them.

| Download | Published terms |
| --- | --- |
| [Kokoro 82M Core ML](https://huggingface.co/FluidInference/kokoro-82m-coreml) | Apache-2.0 model card; separately attributed ANE conversions and text-processing inputs, see upstream notices. |
| [Supertonic 3 Core ML](https://huggingface.co/FluidInference/supertonic-3-coreml) | BigScience Open RAIL-M, including use restrictions; [upstream model license](https://huggingface.co/Supertone/supertonic-3/blob/main/LICENSE). |
| [LuxTTS Core ML](https://huggingface.co/FluidInference/luxtts-coreml) | Apache-2.0 model; see FluidAudio's separately licensed English text-processing bundle listed above. |
| [Qwen3-TTS 1.7B Base 8-bit MLX](https://huggingface.co/mlx-community/Qwen3-TTS-12Hz-1.7B-Base-8bit/tree/e7dd0585652209fa0d7783659aad4e8a324de11c) | Apache-2.0. |
| [VoxCPM2 BF16 MLX](https://huggingface.co/mlx-community/VoxCPM2-bf16/tree/a7fb80d9056983135a54ca3f71fcc5a637ccddf5) | Apache-2.0. |
| [MLX Audio 0.6.9](https://pypi.org/project/mlx-audio/0.6.9/) and its dependencies | Installed into a local environment with uv when requested, not copied into the app. MLX Audio: MIT (installed package metadata); transitive packages retain their own terms. |
| [DeepFilterNet 0.5.6](https://github.com/Rikorose/DeepFilterNet/releases/tag/v0.5.6) | Optional upstream Apple Silicon binary; the project states MIT or Apache-2.0 for its code and weights. Downloaded separately and checked by hash; not redistributed here. |

Apple system frameworks including SwiftUI, AppKit, AVFoundation, Speech, and Core ML are provided by macOS, not bundled copies.
