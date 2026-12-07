# Voice Narrator

![Voice Narrator: local studio and agent CLI](docs/assets/voice-narrator.svg)

**Local English and Russian voice-over for Apple Silicon.** Direct a script in the native macOS studio, or call the bundled **`voice-narrator` CLI** from an AI agent, shell script, or video-editing pipeline. Get a WAV track and a machine-readable JSON result without sending text or voice references to a hosted TTS service.

[Download for macOS](https://github.com/vadimEyho/voice-narrator/releases/latest) · [Agent CLI quick start](docs/AGENT_CLI.md) · [Listen to demos](#listen-to-the-voices) · [По-русски](README.ru.md)

## Agent mode: script in, WAV and JSON out

The CLI runs without opening the app. No account, API key, or MCP server. Use `models` for discovery, `render` for a voice-over track, or `video --job` for repeatable narration jobs with prepared VoxCPM2 or Qwen models. Inspect the JSON result for output path, timing, and errors rather than parsing log text.

```sh
CLI="/Applications/Voice Narrator.app/Contents/MacOS/voice-narrator"
"$CLI" models
"$CLI" prepare --voice am_adam
printf 'One take, ready for the edit.\n' |
  "$CLI" render --voice am_adam --input - --out ./first-take.wav --preview --quiet
```

Install the app in Applications or adjust the binary path. Model preparation may download weights; synthesis runs locally.

[English CLI guide](docs/AGENT_CLI.md) · [Example video job](examples/agent-job/) · [AGENTS.md](AGENTS.md) · [Full command reference](docs/CLI.md)

## Listen to the voices

Each pair uses the **same generated take**. The first file keeps the original safe export level; the second applies the Studio mastering chain. Comparing at matched volume helps separate tonal changes from a louder output. These are synthetic examples, not recordings or voice clones of the app owner.

| Model | Voice sample | Original | Studio |
| --- | --- | --- | --- |
| VoxCPM2 BF16 | English, designed male voice | [Listen](Resources/Examples/vox.wav) | [Listen](Resources/Examples/vox-studio.wav) |
| Kokoro 82M | English, Adam | [Listen](Resources/Examples/kokoro.wav) | [Listen](Resources/Examples/kokoro-studio.wav) |
| Supertonic 3 | Russian, M1 | [Listen](Resources/Examples/supertonic.wav) | [Listen](Resources/Examples/supertonic-studio.wav) |
| LuxTTS | English, synthetic reference | [Listen](Resources/Examples/lux.wav) | [Listen](Resources/Examples/lux-studio.wav) |
| Qwen3-TTS 1.7B | Russian, synthetic reference | [Listen](Resources/Examples/qwen.wav) | [Listen](Resources/Examples/qwen-studio.wav) |

[Demo methodology and exact scripts](Resources/Examples/Methodology.md) · [Local timing samples](Resources/Examples/Model%20timings.json)

## Install and make a first take

- **Requirements:** Apple Silicon and macOS 26 or newer. The interface follows your macOS app language (English or Russian, with English fallback). Synthesis language is selected separately. Intel Macs are not tested or supported by this binary.
- Download the release ZIP, extract **Voice Narrator.app**, and move it to Applications if desired. The release is **ad-hoc signed, not Apple-notarized**. A downloaded copy may be blocked by Gatekeeper. If you prefer not to approve an unnotarized download, build the app locally from the tagged source below. Do not disable Gatekeeper globally.
- Open **Model Library** (Библиотека моделей), choose a model, and download it. Models are not included in the app. **Kokoro / Adam** is a quick English starting point. **Supertonic / M1** is an easy Russian option. **VoxCPM2** is the quality-first default; its roughly 5 GB checkpoint requires an additional local MLX setup. For VoxCPM2 and Qwen, install [uv](https://docs.astral.sh/uv/) and make Python 3.12 available via uv.
- Enter text on **Home** (Главная). Press **Generate** (Сгенерировать) for a preview, then **Play** to listen. Export the script as a WAV stem for your editor. Compare Original and Studio at the same playback position.
- **Voice Reference** lets you record or import your *own* voice, or a voice you have explicit permission to use. Check the exact transcript and consent before using matching. Recordings, profiles, drafts, and history stay on your Mac; models and optional backends are downloaded only when requested. An explicitly exported job can include a copy of the reference. Review it before sharing.

## Direct a script

Direction tags go on separate lines. They are not spoken. Use short phrases and leave room for the narration between anchors. The app reports an overrun instead of cutting words.

```text
[at: 00:01]
[delivery: conversational]
I expected a smooth flight. Then I saw the ocean.

[pause: 450]

[delivery: calm]
Well, that was not on the checklist.

[end: 00:18]
```

Use `[delivery: calm]`, `energetic`, `faster`, `slower`, `emphasis`, `question`, `short pauses`, or `long pauses` in real scripts. VoxCPM2 additionally accepts per-passage `[vox: ...]` guidance. See [the full guide](docs/SCENARIO.md).

## Build locally

Use Xcode with the macOS 26 SDK or newer and Swift 6.2 or newer. The build downloads the pinned Swift package on first use; the bundled RNNoise archive is verified during every build. The target path must not already exist.

```sh
CONFIGURATION=release ./scripts/build-macos.sh "$HOME/Desktop/Voice Narrator.app"
"$HOME/Desktop/Voice Narrator.app/Contents/MacOS/voice-narrator" --help
```

The local `voice-narrator video --job job.json` command renders a timed WAV with cached VoxCPM2 or Qwen. It does not open the studio or publish anything. See the [CLI guide](docs/CLI.md) for job fields and exit behavior.

## Licenses and credits

The original application code and branding are not relicensed by this release. Bundled libraries and optional downloaded weights have separate terms. See [Third-party notices](THIRD_PARTY_NOTICES.md) for bundled license texts, optional model terms, and the sources behind the demos.
