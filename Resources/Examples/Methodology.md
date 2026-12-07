# A/B demo methodology

Every pair is the same synthesized take with the same sample rate and sample count. Original uses the export safety level without equalization, de-essing, compression or mastering. Studio applies the Voice Narrator Studio preset to that exact WAV. Switching variants in a card seeks to the same position. An audible level difference is part of mastering, so do not equate louder with better.

English cards (Kokoro Adam, LuxTTS using synthetic Adam seed, VoxCPM2 designed male): “The plane flew beautifully, right up until the ocean turned into a rectangle. That's not a feature. That's my bug report.”

Russian cards (Supertonic M1, Qwen3 with synthetic Adam seed): “Самолёт летел прекрасно, пока океан не превратился в прямоугольник. Это не фича. Это мой баг-репорт.” Both use the built-in normalizer. No private record or actual user's reference is included.

Timings: Mac M4, model files installed; first short clip after model preparation. Synthesis includes on-demand inference initialization, but not preparation time. MLX requests may also load the model process. These are sample times, not a quality ranking or a long-script benchmark. VoxCPM2 BF16 is the quality-first option because it runs the unquantized 4.96 GB checkpoint locally, supports RU/EN voice design, emits native 48 kHz, and passed the local demos; parameter count alone does not select the best model.
