# Scheduler and lifecycle

> **How execution is scheduled across boot, power, idle, and sleep states:** `AppBootstrap`, `Coordinator`, `RefreshPolicy`, `HardwareObserver`, and `Job` backoff.
> Sensor formulas live in [`system-and-thermal-sampling.md`](./system-and-thermal-sampling.md); lightweight rules live in [`../conventions/performance.md`](../conventions/performance.md); rationale lives in [ADR-0001](./adrs/0001-single-process-and-passive-widget-snapshot.md) and [ADR-0004](./adrs/0004-closure-based-app-environment.md).

## Launch modes (`Launch` & `AppBootstrap`)

`Launch.main()` (`App/Launch.swift`) handles `--notification-status` as an immediate one-shot CLI query and otherwise starts `NSApplication` with `Launch` as delegate:

| Mode | Condition | Behavior |
| --- | --- | --- |
| **XCTest host** | `AppBootstrap.isRunningUnderXCTest` | `applicationDidFinishLaunching` returns immediately without creating a status item, windows, or timers so `AppTests` construct isolated `Coordinator` instances directly. |
| **Benchmark** | `#if PULSE_BENCHMARK` | Uses `UserDefaults(suiteName: "MacPulse.measure.<UUID>")`, binds `AgentClient` to adjacent `Fixtures/`, disables external integrations (`ClaudeBridge`, WidgetKit, notifications, Login Items, GitHub checks, status-bar clicks), and self-terminates at `20 s` if live CPU/RAM or fixture readings fail validation. |
| **Demo** | `--demo` (`--errors`, `--panel`, `--probe`) | Uses `AppEnvironment.demo` with `UserDefaults(suiteName: "MacPulse.demo.<UUID>")`, seeds synthetic `Coordinator.example(error:)`, and makes zero CLI or network calls. |
| **Live** | Default launch | Uses `UserDefaults.standard`, `AppEnvironment.live`, registers `HardwareObserver`, starts the Claude FIFO listener, renders the initial `NSStatusItem`, and enters `Coordinator.tick()`. |

## Single shared scheduler (`Coordinator` & `RefreshPolicy`)

`Coordinator` owns one non-repeating `Timer` on `RunLoop.main` (`.common` modes) with `tolerance = min(1.0, delay * 0.1)`. Adding desktop widgets, opening Settings, or switching Antigravity model groups never starts a separate poller.

`RefreshPolicy` (`Sources/PulseCore/RefreshPolicy.swift`) computes effective intervals from `Preferences` and live hardware state. **Save battery power** (`policy.saving`) activates only when `prefs.saving && power.builtIn && power.battery`; plugging into AC restores regular intervals without mutating saved preferences. User-configured intervals longer than the battery floor always win (`max(user, floor)`).

| Source | Default interval | Active battery-saving floor | Notes |
| --- | ---: | ---: | --- |
| System (RAM, swap, CPU) in background | `5 s` | `15 s` | Controlled by `prefs.background` (`min 2 s`). |
| System (RAM, swap, CPU) with panel open | `2 s` | `5 s` | Opening the panel triggers an immediate `sample()` and reschedules. |
| AppleSMC CPU temperature (`policy.sensor`) | `10 s` | `30 s` | Sampled only when the panel is open, `.temperature` is shown in the menu bar, or a widget publication is due. |
| System sample & snapshot for widgets (`policy.widget`) | `5 min` | `10 min` | Active only when `widgetCount > 0` and `policy.visible` (`WidgetCenter` count refreshed at most every `300 s`). |
| Codex & Antigravity while user is active | `5 min` | `5 min` | Controlled by `prefs.active` (`min 1 min`). |
| Codex & Antigravity after `15 min` user idle | `15 min` | `30 min` | Controlled by `prefs.idle`; idle seconds come from `CGEventSource` (`HardwareObserver.currentIdleSeconds()`). |
| CLI binary & auth re-discovery (`find()`) | `max(15 min, policy.quota)` | `30 min` (when idle) | Prevents background discovery from waking CLIs faster than the quota policy. |
| Running-agent process scan (`Sessions`) | `5 s` | `5 s` | Runs only when `prefs.runningOnly`, `!authorized.isEmpty`, and `policy.visible`. |
| GitHub release check (`UpdatePolicy`) | `24 h` | `24 h` | First check runs after the first system sample attempt completes; `1 h` retry on transient error. |

`RefreshPolicy.nextWake(...)` avoids short clock-polling heartbeats: when `needSystem` is false (for example, all system metrics hidden in the menu bar, panel closed, and memory alerts off), wake delay stretches to `60 s` (with agents or sleeping displays) or `300 s` (`5 s` only when `runningOnly` is actively filtering visible agents).

## Monotonic clock, sleep, and display visibility

- **Continuous monotonic clock** — `AppEnvironment.live` measures `uptime` with `clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)` so rate-limit cooldowns (`Job.restrictedUntil`) and due timestamps advance accurately across system sleep.
- **System sleep (`willSleep` / `didWake`)** — `willSleep` sets `sleeping = true`, invalidates the timer, marks `SystemMonitor` interrupted (incrementing its generation so in-flight samples are discarded), and cancels active CLI subprocesses. `didWake` refreshes power state, resets discovery/session/widget schedules, invalidates `Job` timers, and runs `tick()` to establish a fresh post-wake baseline.
- **Display sleep & remote sessions (`screensDidSleep` / `screensDidWake`)** — `policy.visible` is `displays || remote`, where `remote` is `!displays && idle < 30 s` (keeping sampling alive during active screen-sharing/remote input while displays are off; passive viewing without input is not detected). When `!policy.visible`, UI rendering pauses, display-only system sampling stops (`markSamplingPaused()`), and background work continues only for enabled memory or quota notifications.
- **Event-driven metrics** — `DispatchSourceMemoryPressure` and `ProcessInfo.thermalStateDidChangeNotification` update `SystemMonitor` immediately on `.main`, evaluate critical memory alerts without waiting for a poll, and prevent an in-flight background `SystemReader` sample from overwriting a newer event timestamp.

## Per-provider `Job` state & backoff

Each CLI provider tracks a `Job` (`Sources/PulseCore/RefreshPolicy.swift`) keyed by generation token:
- Consecutive failures cap at `3` and enforce linear backoff: `due = max(restrictedUntil, last + max(interval, Double(failures) * 600))` (`10 min`, `20 min`, `30 min`).
- When a CLI reports a rate-limit delay (`AgentFailure.limited(seconds)`), `restrictedUntil = uptime + retryAfter` blocks both automatic and manual retries until the server window expires.

## Sources

- `App/Launch.swift`, `App/Bootstrap/AppBootstrap.swift`, `App/Environment/AppEnvironment.swift`
- `App/Coordinator.swift`, `App/Monitoring/SystemMonitor.swift`, `App/Monitoring/HardwareObserver.swift`
- `Sources/PulseCore/RefreshPolicy.swift`, `Sources/PulseCore/Models.swift`
