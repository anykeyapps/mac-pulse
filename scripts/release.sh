#!/bin/bash
# Build, sign, verify, and package MacPulse.dmg for distribution.
# Default v1.0 mode disables PulseWidget.appex and App Group entitlements so builds sign cleanly
# with a Personal Team ("Apple Development") certificate without device-locked provisioning profiles.
set -euo pipefail
cd "$(dirname "$0")/.."

usage() {
  cat <<'EOF'
Usage: scripts/release.sh [options]

Options:
  --identity <NAME|SHA1>  Signing identity (auto-detects Developer ID Application or Apple Development)
  --team <TEAM_ID>        10-character Apple Team ID (auto-extracted from certificate OU when omitted)
  --adhoc                 Sign ad hoc (-) for local packaging tests without a Keychain certificate
  --widgets               Embed PulseWidget.appex and App Group entitlements (requires paid Developer ID team)
  --notarize <PROFILE>    Submit DMG via 'xcrun notarytool' using stored keychain profile and staple ticket
  --output <PATH>         Destination DMG path (default: .build/distribution/MacPulse.dmg)
  --overwrite             Overwrite destination DMG if it already exists
  --skip-tests            Skip 'scripts/verify.sh' pre-flight test run
  -h, --help              Show this help
EOF
}

identity=""
team=""
adhoc=false
widgets=false
notarize_profile=""
dest=".build/distribution/MacPulse.dmg"
overwrite=false
skip_tests=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity) identity=${2:?Missing value for --identity}; shift 2 ;;
    --team) team=${2:?Missing value for --team}; shift 2 ;;
    --adhoc) adhoc=true; shift ;;
    --widgets) widgets=true; shift ;;
    --notarize) notarize_profile=${2:?Missing value for --notarize}; shift 2 ;;
    --output) dest=${2:?Missing value for --output}; shift 2 ;;
    --overwrite) overwrite=true; shift ;;
    --skip-tests) skip_tests=true; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ "$adhoc" == true && -n "$identity" ]]; then
  echo "Cannot combine --adhoc with --identity." >&2
  exit 2
fi

if [[ "$adhoc" == true && -n "$notarize_profile" ]]; then
  echo "Cannot notarize an ad hoc signed build." >&2
  exit 2
fi

identity_label="-"
sign_id="-"
if [[ "$adhoc" == false ]]; then
  keychain_list=$(security find-identity -v -p codesigning 2>/dev/null || true)
  if [[ -n "$identity" ]]; then
    match=$(grep -F "$identity" <<<"$keychain_list" | head -n 1 || true)
  else
    match=$(grep -F "Developer ID Application:" <<<"$keychain_list" | head -n 1 || true)
    if [[ -z "$match" ]]; then
      match=$(grep -F "Apple Development:" <<<"$keychain_list" | head -n 1 || true)
    fi
  fi
  if [[ -z "$match" ]]; then
    untrusted=$(security find-identity -p codesigning 2>/dev/null |
      grep -E '"(Developer ID Application|Apple Development):' | head -n 1 || true)
    if [[ -n "$untrusted" ]]; then
      echo "Found certificate in Keychain, but its intermediate Apple WWDR CA (G3) is missing:" >&2
      echo "  $untrusted" >&2
      wwdr="/Applications/Xcode.app/Contents/SharedFrameworks/DVTFoundation.framework/Versions/A/Resources/AppleWWDRCA-2030.cer"
      if [[ -f "$wwdr" ]]; then
        echo "Install Xcode's bundled Apple WWDR G3 intermediate certificate once, then re-run:" >&2
        echo "  security add-certificates -k ~/Library/Keychains/login.keychain-db \"$wwdr\"" >&2
      fi
      exit 1
    fi
    echo "No matching code-signing identity found in Keychain." >&2
    echo "Sign in under Xcode -> Settings -> Accounts -> Manage Certificates (+ Apple Development)," >&2
    echo "pass --identity '<Certificate Name>', or pass --adhoc for a local unsigned test image." >&2
    exit 1
  fi
  sign_id=$(awk '{print $2}' <<<"$match")
  identity_label=$(sed -E 's/^[^"]*"([^"]+)".*$/\1/' <<<"$match")
  if [[ -z "$team" ]]; then
    team=$(security find-certificate -a -c "$identity_label" -Z -p 2>/dev/null |
      awk -v target="$sign_id" '
        /^SHA-1 hash:/ { hash = $3 }
        /-----BEGIN CERTIFICATE-----/ { in_cert = (hash == target) }
        in_cert { print }
        /-----END CERTIFICATE-----/ { in_cert = 0 }
      ' |
      openssl x509 -noout -subject -nameopt RFC2253 2>/dev/null |
      sed -nE 's/.*(^|,)OU=([A-Z0-9]{10})(,|$).*/\2/p' | head -n 1 || true)
  fi
fi

if [[ "$widgets" == true ]]; then
  if [[ "$adhoc" == true || -z "$team" ]]; then
    echo "--widgets requires a valid 10-character --team ID." >&2
    exit 2
  fi
  if [[ "$identity_label" == "Apple Development:"* ]]; then
    echo "Personal Team ('Apple Development') certificates do not support App Groups on other Macs." >&2
    echo "Omit --widgets for Personal Team releases, or sign with 'Developer ID Application'." >&2
    exit 2
  fi
fi

if [[ -n "$notarize_profile" && "$identity_label" != "Developer ID Application:"* ]]; then
  echo "Apple Notarization requires a 'Developer ID Application' certificate (found: $identity_label)." >&2
  exit 2
fi

if [[ "$overwrite" == true && ( -e "$dest" || -L "$dest" ) ]]; then
  rm -f "$dest"
elif [[ -e "$dest" || -L "$dest" ]]; then
  echo "Output already exists: $dest (pass --overwrite to replace)" >&2
  exit 2
fi

if [[ "$skip_tests" == false ]]; then
  ./scripts/verify.sh
fi

derived=".build/ReleaseXcode"
rm -rf "$derived"
enable_widgets=$([[ "$widgets" == true ]] && echo YES || echo NO)
ts_flag=$([[ "$identity_label" == "Developer ID Application:"* ]] && echo "--timestamp" || echo "--timestamp=none")

echo "Building Release (widgets=$enable_widgets, identity=$identity_label, team=${team:-none})..."
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination platform=macOS \
  -derivedDataPath "$derived" -configuration Release \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_IDENTITY="$sign_id" \
  DEVELOPMENT_TEAM="$team" \
  PULSE_ENABLE_WIDGETS="$enable_widgets" \
  OTHER_CODE_SIGN_FLAGS="$ts_flag" \
  build

app="$derived/Build/Products/Release/MacPulse.app"
helper="$app/Contents/MacOS/ClaudeBridge"
widget="$app/Contents/PlugIns/PulseWidget.appex"

test ! -e "$app/Contents/embedded.provisionprofile"
if [[ "$widgets" == true ]]; then
  test -x "$widget/Contents/MacOS/PulseWidget"
  test "$(plutil -extract PulseTeam raw "$app/Contents/Info.plist")" = "$team"
  test "$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")" = "${team}.com.anykey.MacPulse.shared"
else
  test ! -e "$widget"
  test -z "$(plutil -extract PulseTeam raw "$app/Contents/Info.plist")"
  test -z "$(plutil -extract PulseGroup raw "$app/Contents/Info.plist")"
  for binary in "$app/Contents/MacOS/MacPulse" "$helper"; do
    ent=$(codesign --display --entitlements - --xml "$binary" 2>/dev/null || true)
    if [[ -n "$ent" ]] &&
        plutil -extract 'com\.apple\.security\.application-groups' xml1 -o /dev/null - <<<"$ent" 2>/dev/null; then
      echo "Unexpected application-groups entitlement in $binary" >&2
      exit 1
    fi
  done
fi

for binary in "$app/Contents/MacOS/MacPulse" "$helper"; do
  flags=$(codesign -dvvv "$binary" 2>&1 | awk -F'[()]' '/^CodeDirectory / {print $2}')
  if [[ "$flags" != *runtime* ]]; then
    echo "Hardened Runtime missing on $binary (flags: $flags)" >&2
    exit 1
  fi
done
codesign --verify --deep --strict --verbose=2 "$app"

./scripts/dmg.sh "$app" "$dest"

if [[ "$sign_id" != "-" ]]; then
  codesign --force --sign "$sign_id" "$ts_flag" "$dest"
  codesign --verify --verbose=2 "$dest"
fi

if [[ -n "$notarize_profile" ]]; then
  echo "Submitting $dest for Apple Notarization (profile: $notarize_profile)..."
  xcrun notarytool submit "$dest" --keychain-profile "$notarize_profile" --wait
  xcrun stapler staple "$dest"
  xcrun stapler validate "$dest"
fi

version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
sha=$(shasum -a 256 "$dest" | awk '{print $1}')
echo ""
echo "Release artifact ready:"
echo "  Version : $version"
echo "  Identity: $identity_label"
echo "  Team ID : ${team:-none}"
echo "  Widgets : $enable_widgets"
echo "  DMG     : $dest"
echo "  SHA-256 : $sha"
echo ""
echo "Publish to GitHub Releases:"
echo "  gh release create v${version} \"$dest\" --title \"Mac Pulse ${version}\" --generate-notes"
