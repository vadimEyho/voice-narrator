# Voice Narrator for agents

This project provides a local macOS voice-over CLI for AI agents, shell scripts, editing pipelines, and other automation. It runs on Apple Silicon (macOS 26+) and returns versioned machine-readable JSON.

- Start with the [English CLI quick start](docs/AGENT_CLI.md) and [full CLI reference](docs/CLI.md).
- Find the binary at `Voice Narrator.app/Contents/MacOS/voice-narrator` in the [release ZIP](https://github.com/vadimEyho/voice-narrator/releases/latest), or build it from source.
- Run `models` to discover voice IDs, then `prepare --voice ID` if needed. Use `render` for a WAV or `video --job FILE --dry-run` before a repeatable timed video job.
- Read one JSON result from stdout and keep diagnostics in stderr. Check the exit code, `ok`, and `error.code`; use unique output paths.
- Model downloads are separate from synthesis. Do not upload unpublished scripts, private voice references, or audio. A consent flag is not authorization to clone someone else's voice.

[Runnable example job](examples/agent-job/) · [Optional agent skill](.agents/skills/voice-narrator/SKILL.md) · [Plain-text index](llms.txt)
