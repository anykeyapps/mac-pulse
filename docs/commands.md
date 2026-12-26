# Commands

> Every build, launch, test, verification, benchmark, and packaging command in the repository.
> [`AGENTS.md`](../AGENTS.md) carries only the daily gate; this page is the complete lookup sheet.

## Package & app builds

```sh
# Build the MacPulseKit Swift package (PulseCore + PulseSources)
swift build

# Build the default Release app bundle (MacPulse.app + ClaudeBridge; widgets omitted unless PULSE_ENABLE_WIDGETS=YES)
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination 'platform=macOS' \
  -derivedDataPath .build/Xcode -configuration Release build
```

Build on Apple Silicon (`arm64`) with **Xcode 26 or later** and its bundled macOS SDK. The app, widget, helper, and Swift package target **macOS 26.0**. The package requires Swift 6.2 or later. [Metric reordering](./architecture/ui-surfaces-and-routing.md#reordering-menu-bar-metrics) works with both the macOS 26 and 27 SDKs.

## Interactive runs & launch flags

Pass launch arguments to `MacPulse.app` (or directly to `Contents/MacOS/MacPulse`):

```sh
# Interactive demo with synthetic data, temporary UserDefaults, and no network or CLI calls
open .build/Xcode/Build/Products/Release/MacPulse.app --args --demo --panel

# Preview missing-sensor and failed-agent error states in demo mode
open .build/Xcode/Build/Products/Release/MacPulse.app --args --demo --panel --errors

# Automated UI smoke probe in demo mode (opens popover, switches to Settings, prints geometry, exits)
.build/Xcode/Build/Products/Release/MacPulse.app/Contents/MacOS/MacPulse --demo --probe

# Print current macOS UNUserNotificationCenter authorization status and exit
.build/Xcode/Build/Products/Release/MacPulse.app/Contents/MacOS/MacPulse --notification-status
```

Quit any running `--demo` instance before launching `MacPulse.app` normally for live readings.

## Tests

```sh
# Run all Swift Testing suites (PulseCoreTests + PulseSourcesTests)
swift test

# Run a single Swift Testing suite or test case
swift test --filter PolicyTests

# Run Xcode app unit tests (AppTests via XCTest)
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination 'platform=macOS' \
  -derivedDataPath .build/Xcode test
```

How tests isolate state and mock external dependencies: [`conventions/testing-and-verification.md`](./conventions/testing-and-verification.md).

## Full verification gate

```sh
scripts/verify.sh
```

With multiple Xcode versions installed, select one for a single run, for example `DEVELOPER_DIR=/Applications/Xcode-26.app/Contents/Developer scripts/verify.sh`. Use the path to your copy of Xcode.

Runs in order:
1. `bash -n` syntax checks on `scripts/*.sh` and `Tests/Fixtures/Agents/*`.
2. `clang -Wall -Wextra -Werror -fsyntax-only scripts/measure.c`.
3. `plutil -lint` on `Config/*.plist`, `Config/*.entitlements`, and `MacPulse.xcodeproj/project.pbxproj`.
4. `swift build` and `swift test`.
5. `xcodebuild ... test` (`AppTests`) and `xcodebuild ... -configuration Release` builds in both `PULSE_ENABLE_WIDGETS=YES` and default (`PULSE_ENABLE_WIDGETS=NO`) modes.
6. Validate bundle IDs, `PulseGroup`/`PulseTeam` App Group parity (when widgets are enabled) and clean omission of `PulseWidget.appex`, `embedded.provisionprofile`, and `application-groups` (in default builds), plus `codesign --verify --deep --strict`. Check that all binaries are `arm64` with the same minimum macOS version and no `get-task-allow` entitlement.
7. `git diff --check` and `git diff --cached --check`.

## Formatting

```sh
# Check or format Swift sources using .swift-format (4-space indent, 112-char line length)
xcrun swift-format lint --recursive App AppTests ClaudeBridge Shared Sources Tests Widget scripts/dmg
xcrun swift-format format --in-place --recursive App AppTests ClaudeBridge Shared Sources Tests Widget scripts/dmg
```

## Resource benchmarks

Close any running `MacPulse.app` instance before measuring so only one status item exists:

```sh
scripts/measure.sh smoke       # 60 s warm-up + 60 s background run
scripts/measure.sh filter      # 60 s warm-up + 60 s with running-agent filter enabled (--filter)
scripts/measure.sh panel       # 60 s warm-up + 300 s with popover panel held open (--panel)
scripts/measure.sh background  # 60 s warm-up + 1800 s background run
```

Builds a dedicated `Release` binary with `-DPULSE_BENCHMARK` into `.build/BenchXcode`, copies it to `.build/measure.XXXXXX/`, binds synthetic `codex` and `agy` fixtures, and samples `proc_pid_rusage` via `scripts/measure.c`. Interpretation and budget rules: [`conventions/performance.md`](./conventions/performance.md).

## DMG packaging & release signing

```sh
# Package an already built MacPulse.app into a verified read-only DMG
scripts/dmg.sh [path/to/MacPulse.app] [path/to/output.dmg]

# Full pre-flight verify, signed Release build (Apple Development or Developer ID), and DMG creation
scripts/release.sh [--identity "Apple Development"] [--team TEAM_ID] [--widgets] [--notarize PROFILE] [--overwrite]
```

`scripts/dmg.sh` defaults to `.build/Xcode/Build/Products/Release/MacPulse.app` → `.build/distribution/MacPulse.dmg`. Requires [`uv`](https://docs.astral.sh/uv/) (`uvx dmgbuild==2.0.0`). Renders 1×/2× Finder backgrounds via `scripts/dmg/Background.swift`, builds and mounts the read-only image in `${TMPDIR:-/tmp}`, verifies `.DS_Store`, `.background.tiff`, `/Applications` symlink, and strict code signatures, then copies the verified DMG to the destination without overwriting existing files or notarizing.

`scripts/release.sh` runs `scripts/verify.sh`, resolves a signing identity from Keychain (or `--adhoc` for local packaging checks), builds a clean `Release` bundle (`PULSE_ENABLE_WIDGETS=NO` by default so Personal Team `Apple Development` builds carry no restricted App Group entitlements; pass `--widgets` with a paid Developer ID team to embed `PulseWidget.appex`, and `--notarize <profile>` to submit to `notarytool` and staple), packages and signs `MacPulse.dmg`, and prints the SHA-256 digest. Widget flag contract: [`contracts/storage-widget-and-releases.md`](./contracts/storage-widget-and-releases.md#widget-snapshot-pulse-v1json--app-group).

## Claude status-line manual disconnect

```sh
~/.claude/mac-pulse/bridge --disconnect
```

Restores `~/.claude/settings.json` from `~/.claude/mac-pulse/original.json` even if `MacPulse.app` has been removed. Details: [`contracts/claude-bridge-ipc.md`](./contracts/claude-bridge-ipc.md).

## Sources

- `Package.swift`, `.swift-format`
- `scripts/verify.sh`, `scripts/measure.sh`, `scripts/measure.c`, `scripts/dmg.sh`, `scripts/release.sh`
- `App/Bootstrap/AppBootstrap.swift`, `ClaudeBridge/main.swift`
