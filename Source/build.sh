#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
CONFIGURATION="${CONFIGURATION:-release}"
BUILD="${BUILD:-$PWD/.build}"
APP="${APP:-$PWD/../Cloud Studio.app}"
mkdir -p "$BUILD"
BEA="$BUILD/libbeatrice.a"
flags=()
if [[ "$BUILD" != "$PWD/"* ]]; then
  flags=(-Xswiftc -file-prefix-map -Xswiftc "$PWD=." -Xcc "-ffile-prefix-map=$PWD=.")
fi
checkLib() {
  [[ -f "$1" && "$(shasum -a 256 "$1" | cut -d ' ' -f 1)" = b95eade8fe474d02cb3b42c9ee67a1b26c7f6c463fb9dc3de72445dd1032db79 ]]
}
if [[ "${CLOUD_AI:-0}" = 1 ]]; then
if ! checkLib "$BEA"; then
  curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 'https://huggingface.co/fierce-cats/beatrice-2.0.0-alpha/resolve/rc.2/rc.0/libbeatrice.a' -o "$BEA.part"
  checkLib "$BEA.part" || exit 1
  mv "$BEA.part" "$BEA"
fi
swift build --scratch-path "$BUILD" -c "$CONFIGURATION" ${flags[@]+"${flags[@]}"} -Xcxx -DCLOUD_WITH_BEATRICE -Xlinker "$BEA"
else
swift build --scratch-path "$BUILD" -c "$CONFIGURATION" ${flags[@]+"${flags[@]}"}
fi
BIN=$(swift build --scratch-path "$BUILD" -c "$CONFIGURATION" ${flags[@]+"${flags[@]}"} --show-bin-path)
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/CloudStudio" "$APP/Contents/MacOS/CloudStudio"
if [[ "$CONFIGURATION" == release ]]; then
  strip -S -x "$APP/Contents/MacOS/CloudStudio"
fi
cp Info.plist "$APP/Contents/"
cp Resources/* "$APP/Contents/Resources/"
if [[ "${CLOUD_AI:-0}" != 1 ]];then
  for color in Red Blue Black Pink Purple White;do
    if [[ -e "$APP/Contents/Resources/$color.png" ]];then
      echo "Use a clean public source tree without private images." >&2
      exit 1
    fi
  done
fi
plutil -lint "$APP/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"
