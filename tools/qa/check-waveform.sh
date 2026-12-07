#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d="$(mktemp -d "${TMPDIR:-/tmp}/narrator-waveform.XXXXXX")"
trap 'rm -rf "$d"' EXIT
swiftc -parse-as-library -swift-version 6 \
  Sources/NarrationCore/StudioLocalization.swift \
  Sources/AirflowNarrator/WaveformView.swift tools/qa/VoiceWaveformCheck.swift \
  -o "$d/voice-wave-test"
"$d/voice-wave-test"
