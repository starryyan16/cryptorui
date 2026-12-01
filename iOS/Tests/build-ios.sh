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
test -n "$(plutil -extract NSAlarmKitUsageDescription raw -o - "$app/Info.plist")"
test -n "$(plutil -extract NSLocalNetworkUsageDescription raw -o - "$app/Info.plist")"
test "$(plutil -extract NSAppTransportSecurity.NSAllowsLocalNetworking raw -o - "$app/Info.plist")" = true
test -x "$app/PriceIslandPhone"
widget="$app/PlugIns/PriceIslandWidget.appex"
test -x "$widget/PriceIslandWidget"
for info in "$app/Info.plist" "$widget/Info.plist"; do
    test "$(plutil -extract UIDeviceFamily.0 raw -o - "$info")" = 1
    test "$(plutil -extract UIDeviceFamily.1 raw -o - "$info")" = 2
done
test "$(plutil -extract UISupportedInterfaceOrientations.0 raw -o - "$app/Info.plist")" = UIInterfaceOrientationPortrait
test "$(plutil -extract 'UISupportedInterfaceOrientations~ipad.2' raw -o - "$app/Info.plist")" = UIInterfaceOrientationLandscapeLeft
test "$(plutil -extract 'UISupportedInterfaceOrientations~ipad.3' raw -o - "$app/Info.plist")" = UIInterfaceOrientationLandscapeRight
printf '%s\n' 'iOS app and embedded Live Activity extension built successfully.'
