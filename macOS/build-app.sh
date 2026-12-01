#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
swift build -c release
binary_dir="$(swift build -c release --show-bin-path)"
app="$PWD/dist/cryptorui灵动岛.app"
icon_source="iOS/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
icon_dir="$(mktemp -d "${TMPDIR:-/tmp}/price-island-icon.XXXXXX")"
trap 'rm -rf "$icon_dir"' EXIT
icon_set="$icon_dir/AppIcon.iconset"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icon_set"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$icon_source" --out "$icon_set/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" "$icon_source" --out "$icon_set/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icon_set" -o "$app/Contents/Resources/AppIcon.icns"
install -m 755 "$binary_dir/PriceIsland" "$app/Contents/MacOS/PriceIsland"
install -m 644 macOS/IBKR.md "$app/Contents/Resources/IBKR.txt"
install -m 644 macOS/ibkr_market.py "$app/Contents/Resources/ibkr_market.py"
install -m 644 macOS/ibkr_relay.py "$app/Contents/Resources/ibkr_relay.py"
install -m 644 macOS/Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
printf '%s\n' "$app"
