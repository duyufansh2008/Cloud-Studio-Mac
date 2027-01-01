#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
dest="${1:-$PWD/build}"
d="$dest/CloudSurround.driver"
mkdir -p "$d/Contents/"{MacOS,Resources}
clang -mmacosx-version-min=15 -arch arm64 -O2 -bundle -fblocks -std=gnu11 \
  -framework CoreAudio -framework CoreFoundation -framework Accelerate \
  -Wl,-exported_symbol,_CloudSurroundCreate "$src/Loopback.c" -o "$d/Contents/MacOS/CloudSurround"
cp "$src/Info.plist" "$d/Contents/"
cp "$src/Console.icns" "$d/Contents/Resources/"
plutil -lint "$d/Contents/Info.plist"
codesign --force -s - --timestamp=none "$d"
codesign --verify --strict --deep "$d"
clang -O2 "$src/Probe.c" -framework CoreFoundation -framework CoreAudio -o "$dest/probe"
"$dest/probe" "$d/Contents/MacOS/CloudSurround"
