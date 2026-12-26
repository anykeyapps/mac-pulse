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
"${build[@]}" -configuration Release build
app=.build/Xcode/Build/Products/Release/MacPulse.app
widget="$app/Contents/PlugIns/PulseWidget.appex"
helper="$app/Contents/MacOS/ClaudeBridge"
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
test "$minimum" = 26.0
test "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = com.anykey.MacPulse
test "$(plutil -extract CFBundleIdentifier raw "$widget/Contents/Info.plist")" = com.anykey.MacPulse.Widget
group=$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")
[[ "$group" == com.anykey.MacPulse.shared || "$group" == *.com.anykey.MacPulse.shared ]]
for bundle in "$app" "$widget"; do
  signed=$(codesign --display --entitlements - --xml "$bundle" |
    plutil -extract 'com\.apple\.security\.application-groups.0' raw -)
  test "$signed" = "$group"
done
for binary in "$app/Contents/MacOS/MacPulse" "$widget/Contents/MacOS/PulseWidget" "$helper"; do
  test -x "$binary"
  test "$(lipo -archs "$binary")" = arm64
  minos=$(xcrun vtool -show-build "$binary" | awk '$1 == "minos" {print $2}')
  if [[ "$minos" != "$minimum" ]]; then
    echo "Expected macOS $minimum, found $minos in $binary" >&2
    exit 1
  fi
  entitlements=$(codesign --display --entitlements - --xml "$binary")
  if debug=$(plutil -extract 'com\.apple\.security\.get-task-allow' raw - <<<"$entitlements" 2>/dev/null) &&
      [[ "$debug" == true ]]; then
    echo "Release binary has get-task-allow enabled: $binary" >&2
    exit 1
  fi
done
for key in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion PulseGroup; do
  value=$(plutil -extract "$key" raw "$app/Contents/Info.plist")
  test "$(plutil -extract "$key" raw "$widget/Contents/Info.plist")" = "$value"
  echo "$key $value"
done
codesign --verify --deep --strict --verbose=2 "$app"
git diff --check
git diff --cached --check
echo "SwiftPM, AppTests, Release, bundle consistency and local code signature passed."
