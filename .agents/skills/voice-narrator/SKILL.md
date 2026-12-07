---
name: voice-narrator
description: Render local English or Russian voice-over WAVs on Apple Silicon macOS with the Voice Narrator CLI. Use for text-to-speech, narration stems, and repeatable video voice-over jobs.
---

# Voice Narrator

1. Locate `voice-narrator` inside the installed app bundle at `Contents/MacOS/voice-narrator`.
2. Run `models` to select an installed or downloadable voice. Ask or follow the caller's instructions before downloading weights if approval is required.
3. For an ordinary script use `render --voice ID --input SCRIPT --out OUTPUT.wav`. For a repeatable VoxCPM2 or Qwen video job, start from `examples/agent-job/job.json`, validate with `video --job JOB.json --dry-run`, and run without `--dry-run` once the model is prepared.
4. Parse stdout as JSON and check `ok` and the exit code. Keep logs in stderr and pass the reported WAV path to the next step. Do not overwrite or publish audio unless requested.
5. For voice matching use only explicitly authorized audio and an accurate transcript. Never send local references to a hosted model.

See `docs/AGENT_CLI.md` and `docs/CLI.md` in the Voice Narrator repository for the complete contract.
