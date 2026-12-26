#!/bin/bash
# Local checks use synthetic data. They do not start a production collector.
set -euo pipefail
cd "$(dirname "$0")/.."
for file in scripts/*.sh Tests/Fixtures/Agents/*; do bash -n "$file"; done
clang -Wall -Wextra -Werror -fsyntax-only scripts/measure.c
plutil -lint Config/*.plist Config/*.entitlements MacPulse.xcodeproj/project.pbxproj
swift build
swift test
build=(xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination platform=macOS -derivedDataPath .build/Xcode)
"${build[@]}" test

check_binary() {
  local binary=$1 minimum=$2 allow_groups=$3
  test -x "$binary"
  test "$(lipo -archs "$binary")" = arm64
  local minos
  minos=$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')
  if [[ "$minos" != "$minimum" ]]; then
    echo "Expected macOS $minimum, found $minos in $binary" >&2
    exit 1
  fi
  local entitlements
  entitlements=$(codesign --display --entitlements - --xml "$binary" 2>/dev/null || true)
  if [[ -n "$entitlements" ]]; then
    if debug=$(plutil -extract 'com\.apple\.security\.get-task-allow' raw - <<<"$entitlements" 2>/dev/null) &&
        [[ "$debug" == true ]]; then
      echo "Release binary has get-task-allow enabled: $binary" >&2
      exit 1
    fi
    if [[ "$allow_groups" == false ]] &&
        plutil -extract 'com\.apple\.security\.application-groups' xml1 -o /dev/null - <<<"$entitlements" 2>/dev/null; then
      echo "Widget-disabled binary still carries application-groups entitlement: $binary" >&2
      exit 1
    fi
  fi
}

app=.build/Xcode/Build/Products/Release/MacPulse.app
widget="$app/Contents/PlugIns/PulseWidget.appex"
helper="$app/Contents/MacOS/ClaudeBridge"

# 1. Verify opt-in widget integration parity (PULSE_ENABLE_WIDGETS=YES).
"${build[@]}" -configuration Release PULSE_ENABLE_WIDGETS=YES build
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
test "$minimum" = 26.0
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.anykey.MacPulse
test "$(plutil -extract CFBundleIdentifier raw "$widget/Contents/Info.plist")" = com.anykey.MacPulse.Widget
team=$(plutil -extract PulseTeam raw "$app/Contents/Info.plist")
group=$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")
if [[ -n "$team" ]]; then
  test "$group" = "${team}.com.anykey.MacPulse.shared"
else
  test "$group" = com.anykey.MacPulse.shared
fi
for bundle in "$app" "$widget"; do
  signed=$(codesign --display --entitlements - --xml "$bundle" |
    plutil -extract 'com\.apple\.security\.application-groups.0' raw -)
  test "$signed" = "$group"
done
for binary in "$app/Contents/MacOS/MacPulse" "$widget/Contents/MacOS/PulseWidget" "$helper"; do
  check_binary "$binary" "$minimum" true
done
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion PulseGroup PulseTeam; do
  value=$(plutil -extract "$key" raw "$app/Contents/Info.plist")
  test "$(plutil -extract "$key" raw "$widget/Contents/Info.plist")" = "$value"
done
codesign --verify --deep --strict --verbose=2 "$app"

# 2. Build and verify the default Release bundle (PULSE_ENABLE_WIDGETS=NO).
"${build[@]}" -configuration Release build
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
test "$minimum" = 26.0
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.anykey.MacPulse
test "$(plutil -extract LSApplicationCategoryType raw "$app/Contents/Info.plist")" = public.app-category.developer-tools
test -n "$(plutil -extract NSHumanReadableCopyright raw "$app/Contents/Info.plist")"
test -z "$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")"
test -z "$(plutil -extract PulseTeam raw "$app/Contents/Info.plist")"
test ! -e "$widget"
test ! -e "$app/Contents/embedded.provisionprofile"
for binary in "$app/Contents/MacOS/MacPulse" "$helper"; do
  check_binary "$binary" "$minimum" false
done
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion; do
  echo "$key $(plutil -extract "$key" raw "$app/Contents/Info.plist")"
done
codesign --verify --deep --strict --verbose=2 "$app"

git diff --check
git diff --cached --check
echo "SwiftPM, AppTests, Release (widget-enabled & default), bundle consistency and local code signature passed."
