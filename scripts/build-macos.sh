#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest="${1:-$HOME/Desktop/Voice Narrator.app}"
configuration="${CONFIGURATION:-debug}"
[[ "$dest" == *.app ]] || { echo "Target must end in .app" >&2; exit 2; }
swift build -c "$configuration" --product AirflowNarrator -j 4
swift build -c "$configuration" --product voice-narrator -j 4
bin=$(swift build -c "$configuration" --show-bin-path)
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Voice Narrator.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/AirflowNarrator" "$bin/voice-narrator" "$app/Contents/MacOS/"
# SwiftUI/AppKit uses linked SDK metadata to choose compatibility appearance.
linked_sdk="$(xcrun vtool -show-build "$app/Contents/MacOS/AirflowNarrator" | awk '$1 == "sdk" { print $2; exit }')"
if ! [[ "$linked_sdk" =~ ^[0-9]+([.][0-9]+)*$ ]] || (( ${linked_sdk%%.*} < 26 )); then
  echo "Voice Narrator must link against macOS SDK 26 or newer (got ${linked_sdk:-none})." >&2
  exit 2
fi
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
root="$app/Contents/Resources"
cp README.md README.en.md README.ru.md THIRD_PARTY_NOTICES.md docs/DEEPFILTER.md docs/CLI.md docs/SWIFTUI_STYLE.md docs/SCENARIO.md docs/RNNOISE.md Resources/qwen_worker.py Resources/VoiceNarrator.icns Resources/OpticalGlass.jpg "$root/"
for lang in en ru; do
  ditto "Resources/$lang.lproj" "$root/$lang.lproj"
done
cp docs/AGENT_CLI.md AGENTS.md llms.txt "$root/"
ditto docs "$root/docs"
ditto examples "$root/examples"
if [[ -d Resources/Examples ]]; then ditto Resources/Examples "$root/Examples"; fi
ditto "$bin/FluidAudio_LuxTtsG2pResources.bundle" "$root/FluidAudio_LuxTtsG2pResources.bundle"
# Keep the release ZIP self-contained for copyright notices; optional weights are not bundled.
ditto LICENSES "$root/LICENSES"
bash scripts/build-rnnoise.sh "$app/Contents/Frameworks" "$root"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
test ! -e "$dest" || { echo "Already exists: $dest" >&2; exit 2; }
ditto "$app" "$dest"
codesign --verify --deep --strict "$dest"
echo "$dest"
