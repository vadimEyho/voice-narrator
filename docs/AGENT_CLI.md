# Voice Narrator: Agent CLI

Voice Narrator is a local English/Russian TTS and voice-over tool for Apple Silicon Macs (macOS 26+). The release bundles `voice-narrator`, a headless command-line program. It needs no GUI, MCP server, API key, or hosted speech service.

## Discover and use voices

With the app in `/Applications`:

```sh
CLI="/Applications/Voice Narrator.app/Contents/MacOS/voice-narrator"
"$CLI" models
"$CLI" help
```

Set `CLI` to the actual bundle location if you extracted the app elsewhere. `models` provides voice IDs, languages, reference requirements and supported presets without downloading weights. Choose a voice explicitly. `prepare` may download model weights or set up local dependencies; for Vox and Qwen, install [uv](https://docs.astral.sh/uv/) first. The first render on some non-MLX engines can also download weights. Scripts, references, and audio are not sent to a speech provider.

```sh
"$CLI" prepare --voice am_adam
printf '%s\n' 'Check the first take before exporting the full track.' |
  "$CLI" render --voice am_adam --input - --out ./preview.wav --preview --quiet
```

Use a new output path or explicitly pass `--force` when replacement is intended. For a Russian starting voice, look for `M1` in the model catalog. Use `--input script.md` for line-based pauses and direction; see [script syntax](SCENARIO.md).

## Repeatable narration job for a video editor

Copy the [example job and script](../examples/agent-job/) into a writable project folder, then run:

```sh
"$CLI" video --job ./job.json --dry-run
"$CLI" prepare --voice voxENMale
"$CLI" video --job ./job.json --quiet > ./voice-result.json
```

Dry-run validates the manifest and inputs without loading a model or writing audio. `video` uses prepared VoxCPM2 or Qwen models. Relative paths in a manifest start at the JSON file's directory. It never overwrites an existing WAV; identical, intact jobs can return `reused: true` on filesystems supporting extended attributes. After edits, use a new job ID and output path.

## Read the result, not the console

- Keep stdout and stderr separate. Stdout is one JSON line with `schema_version: 1` for completed calls; stderr is for progress and diagnostics.
- Require exit code 0 and `ok: true` before using a result. Read the resulting `output` path rather than assuming it. A video result includes `sha256`, `sample_rate_hz`, `duration_seconds`, and `peak_dbfs` for a new or reused render.
- Handle `error.code` and the exit code, not human-readable prose. For `engine_busy`, queue the job and retry after the active MLX job finishes. For `model_not_prepared`, prepare the selected model first. Do not retry an output conflict by silently overwriting.
- Voice matching requires the speaker's own or explicitly authorized recording, an accurate transcript, and the consent flag. Never substitute a flag for actual consent; keep private references and scripts out of public repositories or external tools.

[Full bilingual CLI reference](CLI.md) · [Agent quick start](../AGENTS.md) · [Download for Apple Silicon](https://github.com/vadimEyho/voice-narrator/releases/latest)
