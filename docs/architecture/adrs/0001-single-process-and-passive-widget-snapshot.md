# ADR-0001: Single app process and passive App Group snapshot for WidgetKit

- **Status:** accepted
- **Tier:** Core
- **Date:** 2026-12-24

## Context

Mac Pulse surfaces system health and AI coding agent quotas in two places: a live menu bar item with an interactive popover, and macOS desktop / Notification Center widgets (`PulseWidget.appex`).

Three runtime topologies were considered:
1. **A single menu bar app process (`LSUIElement`) writing an atomic JSON snapshot (`pulse-v1.json`) to a shared App Group container** read passively by the WidgetKit extension.
2. **A persistent background daemon / `LaunchAgent` (or XPC helper)** collecting metrics 24/7 independently of the UI process.
3. **Direct sampling and CLI execution inside `PulseWidget.appex`** during WidgetKit timeline reloads, or sampling only on popover open.

A background daemon adds installer/uninstaller complexity, IPC lifecycle management, and permanent background resource consumption even after the user quits the app. Sampling inside `PulseWidget.appex` conflicts with the WidgetKit App Sandbox (`com.apple.security.app-sandbox`), risks hitting tight extension memory/CPU budgets, and would spawn duplicate CLI subprocesses alongside the app. On-click-only sampling leaves both the menu bar and desktop widgets stale.

## Decision

Run all live collection, CLI subprocesses, FIFO listening, and scheduling inside **one menu bar application process (`MacPulse.app`)** driven by a single shared `@MainActor` scheduler (`Coordinator`), and feed `PulseWidget.appex` exclusively through a validated, atomic JSON snapshot (`pulse-v1.json`) in the shared App Group container (`SharedGroup`).

- `PulseWidget.appex` remains sandboxed and passive: it reads `pulse-v1.json`, computes timeline expiration dates from recorded timestamps and quota reset times, and never spawns subprocesses, opens IOKit connections, or makes network requests.
- Quitting `MacPulse.app` terminates all timers and child requests immediately and writes a final snapshot with `stopped = true` so widgets reflect the last known state cleanly without leaving background agents behind.
- Launch at login (`SMAppService.mainApp`) is strictly opt-in from **Settings → General**.

## Consequences

- **Zero hidden footprint:** installing is drag-and-drop from DMG, and quitting stops 100% of Mac Pulse work on the machine.
- **No duplicate polling:** adding multiple desktop widgets never multiplies Mach/SMC reads or CLI invocations; `Coordinator` merely enables periodic widget snapshot publication (`5 min` normal / `10 min` battery saving) when `WidgetCenter` reports `widgetCount > 0`.
- **Expected trade-off:** in-memory 15-minute sparkline history and live widget updates pause while `MacPulse.app` is quit, and live widget container sharing requires both targets to be signed with a valid Apple Developer Team App Group (`PulseTeam` + `PulseGroup`).
- **Evolution path:** because `PulseWidget` depends only on the `WidgetSnapshot` file contract, any future opt-in collector would only need to produce `pulse-v1.json` without changing widget views.

## References

- **Sources:** `App/Coordinator.swift`, `App/WidgetPublisher.swift`, `Shared/Group.swift`, `Sources/PulseCore/WidgetSnapshot.swift`, `Widget/PulseWidget.swift`
- **Related ADRs:** [ADR-0002](./0002-local-cli-and-statusline-bridge-without-credentials.md), [ADR-0004](./0004-closure-based-app-environment.md)
- **Related docs:** [`../README.md`](../README.md), [`../scheduler-and-lifecycle.md`](../scheduler-and-lifecycle.md), [`../../contracts/storage-widget-and-releases.md`](../../contracts/storage-widget-and-releases.md), [`../../conventions/performance.md`](../../conventions/performance.md)
