# Testing and verification

> **How to write isolated unit tests, verify UI states with synthetic data, and run the release gate.**
> Exact CLI commands live in [`../commands.md`](../commands.md); resource benchmark rules live in [`performance.md`](./performance.md).

## Test suites & frameworks

Mac Pulse splits automated tests across two runners so pure logic tests execute in sub-second SwiftPM runs while AppKit/SwiftUI integration runs inside Xcode:

| Location | Runner & framework | Scope |
| --- | --- | --- |
| `Tests/PulseCoreTests/` | `swift test` (`import Testing`, `@Test`, `#expect`) | Pure domain logic: `Observed`, `QuotaWindow`, `ProviderReading`, `History`, `RefreshPolicy`, `Job`, `AlertPolicy`, `UpdatePolicy`, `WidgetSnapshot`. |
| `Tests/PulseSourcesTests/` | `swift test` (`import Testing`, `@Test`, `#expect`) | CLI output parsing (`AgentParser`), `AgentClient` subprocess timeouts/cancellation against synthetic scripts, `ClaudeProfile` temp-folder install/restore/FIFO, `SystemReader` counters, `ThermalSensors` maps, `Sessions` matching. |
| `AppTests/` | `xcodebuild ... test` (`import XCTest`, `@testable import MacPulse`) | `@MainActor` `Coordinator` virtual-clock scheduling, `MenuDrawing` pixel/geometry layout, `Panel` / `Settings` / `WidgetFace` rendering, `UpdateBanner`, `LaunchOptions`, and `WindowRouter` navigation. |

`AppBootstrap.isRunningUnderXCTest` short-circuits `Launch.applicationDidFinishLaunching` during `xcodebuild test` so hosting `MacPulse.app` never touches the real menu bar, `UserDefaults.standard`, or live CLIs.

## Enforced & observed test rules

- **Zero host mutation (strict isolation):**
  - Always allocate a unique `UserDefaults` suite per test (`let suite = "MacPulse.test." + UUID().uuidString`) and clean it up with `defer { store.removePersistentDomain(forName: suite) }`.
  - Always create filesystem fixtures (`ClaudeProfile`, `WidgetSnapshot`, temporary CLI scripts, rendered snapshots) under a unique directory in `FileManager.default.temporaryDirectory` and remove it in `defer`.
  - Never invoke real installed user CLIs, never read `~/.claude/`, and never make live network requests in tests.
- **Deterministic virtual clocks (no `Task.sleep` flakiness for scheduling):**
  - Inject mutable `now: { now }`, `uptime: { uptime }`, and `idleSeconds: { idle }` closures into `AppEnvironment` (`AppTests/CoordinatorSchedulerTests.swift`) and advance virtual time explicitly instead of waiting on wall-clock timers.
- **Synthetic CLI fixtures (`Tests/Fixtures/Agents/`):**
  - Executable bash stand-ins (`agy`, `codex`) validate CLI invocation contracts and drive `scripts/measure.sh`. Keep them syntax-checked (`bash -n`) and completely deterministic.

## Interactive UI verification (`--demo`)

Automated model tests do not replace checking real macOS `NSStatusItem`, `NSPopover`, vibrancy, and light/dark appearance behavior:

- Launch the Release app with `--args --demo --panel` (and `--errors` for missing-sensor / stale-agent / retry UI) to inspect changes against synthetic data without touching user preferences, Login Items, or notification permissions.
- Check both light and dark macOS appearances, `en` and `ru` languages in **Settings → General**, narrow menu bar truncation, and VoiceOver labels when altering UI surfaces.

## Pre-handoff gate (`scripts/verify.sh`)

Run `scripts/verify.sh` before reporting completion on any code, plist, entitlement, project, or script change. It validates shell/C/plist syntax, `swift build`, `swift test`, `AppTests`, a full `Release` (`arm64`) build, bundle identifier/version/entitlement consistency across `MacPulse.app`, `PulseWidget.appex`, and `ClaudeBridge`, absence of `get-task-allow`, strict `codesign` verification, and `git diff --check`. If an environment constraint prevents running part of the gate, report the exact skipped check and what was verified independently.

## Sources

- `scripts/verify.sh`
- `Tests/PulseCoreTests/`, `Tests/PulseSourcesTests/`, `Tests/Fixtures/Agents/`
- `AppTests/`, `App/Bootstrap/AppBootstrap.swift`
