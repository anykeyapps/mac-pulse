# Architecture overview

> **How Mac Pulse is built:** the target dependency graph, runtime data flow, and a router into each subsystem.
> For operational rules ("what must I do?"), see [`../conventions/`](../conventions/README.md). For rationale ("why?"), see [`adrs/`](./adrs/README.md). For wire formats and schemas, see [`../contracts/`](../contracts/README.md).

## TL;DR

Mac Pulse runs as a single Dock-less macOS menu bar app (`LSUIElement = true`, Apple Silicon `arm64`, macOS 26.0+) paired with a passive WidgetKit extension (`PulseWidget.appex`) and a short-lived auxiliary CLI helper (`ClaudeBridge`). One `@MainActor` scheduler (`Coordinator`) drives system sampling, single-flight CLI quota requests, Claude FIFO event ingestion, local alert evaluation, offscreen menu bar rendering, and atomic JSON snapshot publication to the shared App Group container.

## Target & module graph

`Package.swift` defines `MacPulseKit` (`PulseCore`, `PulseSources`). `MacPulse.xcodeproj` compiles the three executables and shares UI/App Group files from `Shared/` between `App` and `Widget`.

```mermaid
flowchart TD
    App["App (MacPulse.app)"]
    Widget["Widget (PulseWidget.appex)"]
    Bridge["ClaudeBridge (Contents/MacOS/ClaudeBridge)"]
    Shared["Shared/ (SwiftUI widget face, marks, SharedGroup, xcstrings)"]
    Sources["PulseSources (Mach, sysctl, IOKit/AppleSMC, AgentClient, ClaudeProfile, Sessions)"]
    Core["PulseCore (Models, Policies, History, MenuLayout, Language, WidgetSnapshot)"]

    App --> Shared
    App --> Sources
    App --> Core
    Widget --> Shared
    Widget --> Core
    Shared --> Core
    Bridge --> Sources
    Sources --> Core
```

| Target / Folder | Role | Allowed dependencies |
| --- | --- | --- |
| `Sources/PulseCore/` | Pure domain models, `Observed` states, `History`, `RefreshPolicy`, `AlertPolicy`, `UpdatePolicy`, `Preferences`, `MenuLayout`, `Language`/`Display`, `AppRoute`, `WidgetSnapshot`. | `Foundation` only (no AppKit, SwiftUI, IOKit, or subprocesses). |
| `Sources/PulseSources/` | Hardware and OS readers (`SystemReader`, `ThermalSensors`, `Power`, `DeviceInfo`) and CLI integrations (`AgentClient`, `AgentParser`, `ClaudeProfile`, `Sessions`). | `PulseCore`, `Foundation`, `Darwin`, `IOKit`. |
| `Shared/` | Files compiled into both `App` and `Widget`: `SharedGroup`, `WidgetFace`, `QuotaBar`, `AgentIcon`, `Marks.xcassets`, `Localizable.xcstrings`. | `PulseCore`, `SwiftUI`, `Foundation`. |
| `App/` | `@main Launch`, `AppBootstrap`, `AppEnvironment`, `Coordinator`, domain monitors, AppKit `MenuDrawing`, `WindowRouter`, `Panel`, `Settings`, `Notifications`, `Updates`, `WidgetPublisher`. | `PulseCore`, `PulseSources`, `Shared`, `AppKit`, `SwiftUI`, `UserNotifications`, `ServiceManagement`, `WidgetKit`. |
| `Widget/` | Sandboxed WidgetKit extension (`PulseWidget`, `AppIntents` configuration, timeline `Schedule`). Never spawns processes or polls sensors. | `PulseCore`, `Shared`, `WidgetKit`, `AppIntents`, `SwiftUI`. |
| `ClaudeBridge/` | Short-lived helper copied to `~/.claude/mac-pulse/bridge` that parses Claude Code `statusLine` stdin and writes NDJSON events to FIFO (or runs `--disconnect`). | `PulseSources`, `Foundation`. |

## Runtime data flow

```mermaid
flowchart LR
    Kernel["Mach / sysctl / IOKit / AppleSMC"] --> Sampler["LiveSystemSampler (actor)"]
    CLI["codex / agy / claude CLIs"] <--> Slot["AgentClient (ProcessSlot)"]
    ClaudeTap["Claude statusLine -> ClaudeBridge"] --> FIFO["~/.claude/mac-pulse/events (FIFO)"]
    GitHub["GitHub Releases API"] <--> Upd["Updates (ephemeral URLSession)"]

    Sampler --> Coord["Coordinator (@MainActor)"]
    Slot --> Coord
    FIFO --> Coord
    HW["HardwareObserver (sleep, screens, power, pressure, thermal)"] --> Coord

    Coord --> Menu["Launch + MenuDrawing (NSStatusItem)"]
    Coord --> Router["WindowRouter (Panel NSPopover / Settings / About)"]
    Coord --> Alerts["AlertCoordinator -> UNUserNotificationCenter"]
    Coord --> Pub["WidgetPublisher -> pulse-v1.json"]
    Pub --> WK["PulseWidget (WidgetKit timeline)"]
    Upd --> Router
```

## Subsystem map

| Page | When to read |
| --- | --- |
| [`scheduler-and-lifecycle.md`](./scheduler-and-lifecycle.md) | Bootstrapping (`live` / `--demo` / `XCTest` / `PULSE_BENCHMARK`), `Coordinator.tick()`, `RefreshPolicy` intervals, battery saving, display/system sleep, monotonic clock, and `Job` retry backoff. |
| [`system-and-thermal-sampling.md`](./system-and-thermal-sampling.md) | How RAM, swap, swap-out rate, CPU busy %, memory pressure, thermal state, AppleSMC CPU temperatures, and 15-minute segmented `History` series are computed. |
| [`agent-monitoring.md`](./agent-monitoring.md) | CLI discovery, account-switch resets, single-flight `ProcessSlot` + `RequestTicket` cancellation, multi-group `ProviderReading` projection, foreground `Sessions` filter, and `ClaudeProfile` FIFO listening. |
| [`ui-surfaces-and-routing.md`](./ui-surfaces-and-routing.md) | Offscreen `MenuDrawing` & `SwapAnimation`, `WindowRouter` (`NSPopover`, `SettingsWindow`, `AboutWindow`), `AppRoute` (`macpulse://`), `WidgetPublisher` → `PulseWidget`, alerts, and `Updates`. |
| [`adrs/README.md`](./adrs/README.md) | Architectural choices with real alternatives and the rules for recording new decisions. |

## Stale-check

Update this overview in the same change whenever:
- `Package.swift` or `MacPulse.xcodeproj` adds, renames, or re-wires a target;
- a new external data source, helper binary, or IPC channel is introduced;
- a new subsystem page lands under `docs/architecture/`.

## Sources

- `Package.swift`, `MacPulse.xcodeproj/project.pbxproj`
- `Config/App.plist`, `Config/Widget.plist`, `Config/App.entitlements`, `Config/Widget.entitlements`
- `App/`, `Shared/`, `Widget/`, `ClaudeBridge/`, `Sources/`
