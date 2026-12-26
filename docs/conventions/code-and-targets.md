# Code organization, targets, and Swift 6.2 rules

> **Where new Swift types go, which dependencies each target allows, and how concurrency, DI, formatting, and bundle metadata are enforced.**
> Target diagram and runtime overview live in [`../architecture/README.md`](../architecture/README.md).

## Enforced

- **Target dependency ladder (`Package.swift` & `MacPulse.xcodeproj`):**
  - `PulseCore` imports **`Foundation` only**. Never import `AppKit`, `SwiftUI`, `IOKit`, `WidgetKit`, or `UserNotifications`, and never touch files, sockets, or subprocesses in `PulseCore`.
  - `PulseSources` imports `PulseCore`, `Foundation`, `Darwin`, and `IOKit`. Keep UI frameworks out of `PulseSources`.
  - `Shared/` compiles into both `App` and `Widget` — it must stay compatible with the WidgetKit app-sandbox (`Config/Widget.entitlements`) and never import `PulseSources` or spawn subprocesses.
  - `ClaudeBridge` links `PulseSources` (and transitively `PulseCore`) only — keep it a tiny, fast-starting CLI binary without UI frameworks.
- **Swift 6.2 strict concurrency (`swift-tools-version: 6.2`):**
  - Value types crossing isolation boundaries (`SystemSnapshot`, `Observed`, `QuotaWindow`, `AgentReading`, `WidgetSnapshot`, `Preferences`, `RefreshPolicy`, `LaunchOptions`) conform to `Sendable`.
  - UI orchestrators, monitors, and routers (`Launch`, `Coordinator`, `SystemMonitor`, `AgentMonitor`, `AlertCoordinator`, `HardwareObserver`, `WindowRouter`, `MenuDrawing`, `Updates`, `WidgetPublisher`, `AppEnvironment`) are `@MainActor`-isolated.
  - Classes using manual synchronization (`ProcessSlot`, `CancellationFlag`, `ValidatedKeyCache`, `BundleBox`) mark `@unchecked Sendable` only when every mutable stored property is guarded by `NSLock` (or immutable after `init`), and **never sleep or await while holding a lock**.
- **Bundle & plist parity (`scripts/verify.sh`):**
  - The app, widget, and `ClaudeBridge` must each declare the [deployment target](../commands.md#package--app-builds) in the Mach-O `minos` field. The script compares all three binaries against the app’s `LSMinimumSystemVersion`.
  - In widget-enabled builds (`PULSE_ENABLE_WIDGETS=YES`), `MacPulse.app` (`com.anykey.MacPulse`) and `PulseWidget.appex` (`com.anykey.MacPulse.Widget`) must share identical `CFBundleVersion`, `CFBundleShortVersionString`, `LSMinimumSystemVersion`, `PulseGroup`, and `PulseTeam` values, signed with matching `com.apple.security.application-groups` entitlements. In default builds (`PULSE_ENABLE_WIDGETS=NO`), `MacPulse.app` omits `PulseWidget.appex`, `embedded.provisionprofile`, and `application-groups` entitlements. All `Release` binaries must be `arm64` with no `com.apple.security.get-task-allow` entitlement.
  - `plutil -lint` validates `Config/*.plist`, `Config/*.entitlements`, and `MacPulse.xcodeproj/project.pbxproj`; `clang -Wall -Wextra -Werror -fsyntax-only` validates `scripts/measure.c`; `bash -n` validates `scripts/*.sh` and `Tests/Fixtures/Agents/*`.

## Observed

- **Where to place new code:**
  - Pure math, policies, formatting, state machines, routes, or `Codable` models → `Sources/PulseCore/` (tested via `Tests/PulseCoreTests/`).
  - Kernel/IOKit readers, CLI parsers, subprocess management, or FIFO transport → `Sources/PulseSources/` (tested via `Tests/PulseSourcesTests/`).
  - Views or helpers shared by both app and widget → `Shared/`.
  - App-only `@Observable` monitors (`App/Monitoring/`), menu bar drawing (`App/Menu/`), popover (`App/Panel/`), settings (`App/Settings/`), update UI (`App/Updates/`), and bootstrap/DI (`App/Bootstrap/`, `App/Environment/`) → `App/`.
- **Side effects go through `AppEnvironment` (`App/Environment/AppEnvironment.swift`):**
  - `Coordinator` and monitors never read `Date()`, `ProcessInfo.processInfo.systemUptime`, `UserDefaults.standard`, `SMAppService`, `UNUserNotificationCenter`, or `AgentClient` singletons directly. Expose side effects as fields on `AppEnvironment` and provide safe no-op defaults in `AppEnvironment.demo` and `enableExternalIntegrations: false` (benchmark mode).
- **Formatting (`.swift-format`):**
  - `4`-space indentation, `112`-column line length, `maximumBlankLines = 1`, `respectsExistingLineBreaks = true`. Run `swift-format` before finalizing wide edits ([`../commands.md`](../commands.md#formatting)).
- **Versioning:**
  - User-facing versions follow strict three-part SemVer (`X.Y.Z`, no pre-release suffixes in `Release.parse`).

## Sources

- `Package.swift`, `.swift-format`, `MacPulse.xcodeproj/project.pbxproj`
- `Config/App.plist`, `Config/Widget.plist`, `Config/App.entitlements`, `Config/Widget.entitlements`, `Config/WidgetSandbox.entitlements`
- `App/Environment/AppEnvironment.swift`, `scripts/verify.sh`
