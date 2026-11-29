#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
app="$PWD/dist/BTC 灵动岛.app"

mkdir -p "$app/Contents/MacOS"
install -m 755 "$binary_dir/PriceIsland" "$app/Contents/MacOS/PriceIsland"
install -m 644 macOS/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '%s\n' "$app"
