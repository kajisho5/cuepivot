#!/bin/bash
# Local, ad-hoc signed test build. No upload, notarization or SDK installation.
set -euo pipefail
cd "$(dirname "$0")/.."
args=()
mode=demo
if [[ -n "${ATEM_INCLUDE:-}" || -n "${ATEM_DISPATCH:-}" ]]; then
    if [[ ! -f "${ATEM_INCLUDE:-}/BMDSwitcherAPI.h" || ! -f "${ATEM_DISPATCH:-}" ]]; then
        echo "Specify ATEM_INCLUDE (directory) and ATEM_DISPATCH (SDK dispatch .cpp file)." >&2
        exit 2
    fi
    mode=device
    mkdir -p .build/device
    object="$PWD/.build/device/dispatch.o"
    xcrun clang++ -std=c++17 -mmacosx-version-min=26.0 -I"$ATEM_INCLUDE" \
        -c "$ATEM_DISPATCH" -o "$object"
    args=(-Xcxx -DCUEPIVOT_ATEM -Xcxx "-I$ATEM_INCLUDE"
          -Xlinker "$object" -Xlinker -framework -Xlinker CoreFoundation)
fi
dir="$PWD/.build/$mode"
# macOS ships Bash 3.2, which treats an empty array as unbound under set -u.
swift build --scratch-path "$dir" -c release --product CuePivot ${args[@]+"${args[@]}"}
app="$dir/CuePivot.app"
mkdir -p "$app/Contents/MacOS"
cp "$dir/release/CuePivot" "$app/Contents/MacOS/"
mkdir -p "$app/Contents/Resources"
cp docs/licenses/atem-connection.txt "$app/Contents/Resources/"
resources="$app/Contents/Resources"
mkdir -p "$resources/scripts" "$resources/Tools/Osmo"
cp scripts/osmo.sh "$resources/scripts/"
cp scripts/*.command "$resources/"
cp Tools/Osmo/{advanced,controls,launch,motion}.py "$resources/Tools/Osmo/"
cp scripts/Info.plist "$app/Contents/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
