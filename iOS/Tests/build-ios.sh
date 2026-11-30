#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/price-island-ios-build.XXXXXX")"
trap 'rm -rf "$build_dir"' EXIT

xcodebuild -quiet -project iOS/PriceIsland.xcodeproj -scheme PriceIslandPhone \
    -destination 'generic/platform=iOS' -derivedDataPath "$build_dir" CODE_SIGNING_ALLOWED=NO build

app="$build_dir/Build/Products/Debug-iphoneos/PriceIslandPhone.app"
bundle_id="$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")"
test "$(plutil -extract BGTaskSchedulerPermittedIdentifiers.0 raw -o - "$app/Info.plist")" = "$bundle_id.quote-refresh"
test "$(plutil -extract UIBackgroundModes.0 raw -o - "$app/Info.plist")" = fetch
test -x "$app/PriceIslandPhone"
test -x "$app/PlugIns/PriceIslandWidget.appex/PriceIslandWidget"
printf '%s\n' 'iOS app and embedded Live Activity extension built successfully.'
