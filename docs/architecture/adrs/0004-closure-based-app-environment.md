# ADR-0004: Closure-based `AppEnvironment` for dependency injection

- **Status:** accepted
- **Tier:** Core
- **Date:** 2026-12-24

## Context

`Coordinator` and its domain monitors (`SystemMonitor`, `AgentMonitor`, `AlertCoordinator`) coordinate nine external side-effect surfaces: wall-clock `Date`, continuous monotonic `uptime`, HID `idleSeconds`, Mach/IOKit sampling, CLI subprocesses, power source reads, WidgetKit configuration counts, `ClaudeProfile` file/FIFO operations, `UNUserNotificationCenter`, and `SMAppService` Login Items.

Mac Pulse must run across four distinct execution modes without touching real user state outside normal runs:
1. **Production (`live`)** — real kernel readers, CLIs, `UserDefaults.standard`, notifications, WidgetKit, and `ClaudeBridge`.
2. **Interactive `--demo` (`--errors`, `--probe`)** — synthetic telemetry, isolated `UserDefaults`, zero network or CLI activity.
3. **Resource benchmark (`PULSE_BENCHMARK`)** — live system sensors + synthetic `Fixtures/` CLIs, isolated `UserDefaults`, and all external system integrations disabled.
4. **Unit tests (`AppTests`)** — deterministic virtual clocks (`now`, `uptime`, `idle`) advancing multi-hour schedules in milliseconds without `Task.sleep`.

Modeling nine side-effect surfaces as separate protocols (`SystemSamplerProtocol`, `ClockProtocol`, `PowerReaderProtocol`, …) plus mock classes per test suite adds boilerplate across targets and encourages partial wiring where a forgotten default hits live host state.

## Decision

Consolidate all runtime side effects for the app target into a single `@MainActor struct AppEnvironment` (`App/Environment/AppEnvironment.swift`) composed of explicit value fields and closures, injected into `Coordinator.init(environment:notices:)`.

- Provide two canonical factories on `AppEnvironment`: `.live(defaults:client:notices:enableExternalIntegrations:)` (shared by production and, with `enableExternalIntegrations: false`, `PULSE_BENCHMARK`) and `.demo(defaults:)`.
- Keep `Coordinator` and monitors free of direct calls to `Date()`, `ProcessInfo.processInfo.systemUptime`, `UserDefaults.standard`, `SMAppService.mainApp`, `WidgetCenter.shared`, or global singletons.
- In `AppTests`, construct `AppEnvironment(...)` directly (or mutate individual closures on a base environment) to drive virtual clocks and capture side effects inline.

## Consequences

- **Guaranteed test & demo safety:** initializing `AppEnvironment` forces every side-effect slot to be supplied explicitly, preventing accidental writes to `UserDefaults.standard`, `~/.claude/`, or Login Items.
- **Fast, flake-free scheduler tests:** `CoordinatorSchedulerTests` verifies battery transitions, 30-minute idle thresholds, rate-limit `retryAfter` across sleep, and alert deduplication synchronously via virtual `uptime` closures.
- **Zero protocol ceremony:** adding or stubbing a capability requires one closure field on `AppEnvironment` instead of a new protocol, production adapter, and mock type hierarchy.

## References

- **Sources:** `App/Environment/AppEnvironment.swift`, `App/Bootstrap/AppBootstrap.swift`, `App/Coordinator.swift`, `AppTests/CoordinatorSchedulerTests.swift`
- **Related ADRs:** [ADR-0001](./0001-single-process-and-passive-widget-snapshot.md)
- **Related docs:** [`../scheduler-and-lifecycle.md`](../scheduler-and-lifecycle.md), [`../../conventions/code-and-targets.md`](../../conventions/code-and-targets.md), [`../../conventions/testing-and-verification.md`](../../conventions/testing-and-verification.md)
