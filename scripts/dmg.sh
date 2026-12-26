#!/bin/bash
# Create an image from an already built app. No signing, upload or publication.
set -euo pipefail
cd "$(dirname "$0")/.."
app=${1:-.build/Xcode/Build/Products/Release/MacPulse.app}
dest=${2:-.build/distribution/MacPulse.dmg}
if [[ -e "$dest" || -L "$dest" ]]; then
  echo "Output already exists: $dest" >&2
  exit 2
fi
test -x "$app/Contents/MacOS/MacPulse"
test -x "$app/Contents/MacOS/ClaudeBridge"
group=$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")
if [[ -n "$group" ]]; then
  test -x "$app/Contents/PlugIns/PulseWidget.appex/Contents/MacOS/PulseWidget"
else
  test ! -e "$app/Contents/PlugIns/PulseWidget.appex"
fi
test ! -e "$app/Contents/embedded.provisionprofile"
codesign --verify --deep --strict --verbose=2 "$app"
if ! command -v uvx >/dev/null; then
  echo "Install uv to run dmgbuild (https://docs.astral.sh/uv/)." >&2
  exit 1
fi
mkdir -p "$(dirname "$dest")"
# Mount on the system volume even when the checkout is on removable storage.
work=$(mktemp -d "${TMPDIR:-/tmp}/MacPulse-DMG.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/mount"
xcrun swift scripts/dmg/Background.swift "$work"
uvx dmgbuild==2.0.0 -s scripts/dmg/Finder.py -D "app=$app" -D "background=$work/background.png" \
  "Mac Pulse" "$work/MacPulse.dmg"
hdiutil verify "$work/MacPulse.dmg"
diskutil image attach --readOnly --nobrowse --mountPoint "$work/mount" "$work/MacPulse.dmg"
trap 'diskutil eject "$work/mount" && rm -rf "$work"' EXIT
test -s "$work/mount/.DS_Store"
test -s "$work/mount/.background.tiff"
test "$(readlink "$work/mount/Applications")" = /Applications
codesign --verify --deep --strict --verbose=2 "$work/mount/MacPulse.app"
ditto "$work/MacPulse.dmg" "$dest"
cmp "$work/MacPulse.dmg" "$dest"
echo "Verified image at $dest"
