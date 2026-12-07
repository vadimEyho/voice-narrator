#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
d="$(mktemp -d "${TMPDIR:-/tmp}/narrator-locale.XXXXXX")"
trap 'rm -rf "$d"' EXIT
app="$d/LocaleCheck.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable LocaleCheck' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier studio.eikhols.voice-narrator.locale-check' "$app/Contents/Info.plist"
for lang in en ru; do
    ditto "Resources/$lang.lproj" "$app/Contents/Resources/$lang.lproj"
done
cat > "$d/main.swift" <<'SWIFT'
import Foundation
let lang = CommandLine.arguments.last!
let expected = lang == "ru" ? "ru" : "en"
precondition(StudioLocalization.language == expected)
precondition(studioText("Создать", "Generate") == (expected == "ru" ? "Создать" : "Generate"))
precondition(SoundPreset.studio.rawValue == "Студия · YouTube")
precondition(SoundPreset.studio.title == (expected == "ru" ? "Студия · YouTube" : "Studio · YouTube"))
let text = Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String ?? ""
precondition(text.hasPrefix(expected == "ru" ? "Чтобы записать" : "Record a short reference"))
print("Localization PASS: \(lang) → \(expected), with localized microphone permission and stable preset ID")
SWIFT
swiftc -swift-version 6 Sources/NarrationCore/{StudioLocalization,Sound}.swift "$d/main.swift" -o "$app/Contents/MacOS/LocaleCheck"
for language in en ru fr; do
    "$app/Contents/MacOS/LocaleCheck" -AppleLanguages "($language)" "$language"
done
