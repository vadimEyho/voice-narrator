#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d="$(mktemp -d "${TMPDIR:-/tmp}/narrator-history.XXXXXX")"
trap 'rm -rf "$d"' EXIT
swiftc -parse-as-library -swift-version 6 \
  Sources/NarrationCore/StudioLocalization.swift \
  Sources/AirflowNarrator/VoiceHistoryStore.swift tools/qa/VoiceHistoryCheck.swift \
  -o "$d/voice-history-test"
"$d/voice-history-test"
