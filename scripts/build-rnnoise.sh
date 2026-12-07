#!/bin/bash
# Compile the pinned upstream code and in-tree pretrained model offline.
set -euo pipefail
if [ "$#" != 2 ]; then
  echo "Usage: $0 FRAMEWORKS_DIR RESOURCES_DIR" >&2
  exit 2
fi
root=$(cd "$(dirname "$0")/.." && pwd)
archive="$root/Resources/Vendor/rnnoise-v0.1.1.tar.gz"
fingerprint=1641712c9ae31f3b364e8b2f2e0ec3ce24330e76055c151f695941b0ea5d3987
actual=$(/usr/bin/shasum -a 256 "$archive" | /usr/bin/awk '{ print $1 }')
test "$actual" = "$fingerprint" || { echo "RNNoise source checksum mismatch." >&2; exit 1; }
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
/usr/bin/tar -xzf "$archive" -C "$scratch"
src="$scratch/rnnoise-0.1.1"
mkdir -p "$1" "$2"
dylib="$1/libVoiceNarratorRNNoise.dylib"
/usr/bin/xcrun clang -dynamiclib -O2 -arch arm64 -mmacosx-version-min=15.0 \
  -DRNNOISE_BUILD -fvisibility=hidden -I "$src/include" \
  -install_name '@rpath/libVoiceNarratorRNNoise.dylib' \
  -o "$dylib" \
  "$src/src/denoise.c" "$src/src/rnn.c" "$src/src/rnn_data.c" "$src/src/rnn_reader.c" \
  "$src/src/pitch.c" "$src/src/kiss_fft.c" "$src/src/celt_lpc.c"
/usr/bin/codesign --force --sign - "$dylib"
/usr/bin/codesign --verify --strict "$dylib"
/usr/bin/install -m 644 "$src/COPYING" "$2/RNNoise-LICENSE.txt"
/usr/bin/install -m 644 "$src/AUTHORS" "$2/RNNoise-AUTHORS.txt"
