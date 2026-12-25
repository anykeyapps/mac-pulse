# Performance and lightweight footprint

> **How to keep Mac Pulse lightweight as it evolves, and how to measure CPU, memory, wakeups, and CLI calls before shipping.**
> Scheduler intervals live in [`../architecture/scheduler-and-lifecycle.md`](../architecture/scheduler-and-lifecycle.md); sensor internals live in [`../architecture/system-and-thermal-sampling.md`](../architecture/system-and-thermal-sampling.md).

Mac Pulse lives permanently in the user's menu bar alongside heavy AI coding sessions. **Low CPU time, minimal idle wakeups, small physical memory footprint, and battery preservation are release-blocking product requirements.**

## Enforced

- **Single-flight CLI execution (`ProcessSlot`)** — At most one CLI subprocess (`codex`, `agy`, `claude`) may run at any moment (`Sources/PulseSources/Agents/Client.swift`).
- **Benchmark self-assertion (`PULSE_BENCHMARK`)** — `AppBootstrap.configureAutomatedHooks` terminates the benchmark build with an error after `20 s` if live CPU/RAM readings, expected agent fixture count, `runningOnly` filter state, or popover visibility diverge from the scenario (`App/Bootstrap/AppBootstrap.swift`).
- **Timer coalescing & wake stretching (`CoordinatorSchedulerTests`)** — `Coordinator.schedule()` sets `timer.tolerance = min(1, delay * 0.1)` and `RefreshPolicy.nextWake` stretches idle wakeups to `60 s` / `300 s` whenever `needSystem` is false.

## Observed — lightweight invariants (never regress these)

- **One shared scheduler — zero extra pollers.** Never add an independent `Timer`, `Task.sleep` loop, or per-view polling task for a new metric, widget, model group, or setting. Route every periodic check through `Coordinator.tick()` and `RefreshPolicy`.
- **Do zero display work when invisible.** When `!policy.visible` (screens asleep and no recent remote input), pause `Launch.render()` and display-only system sampling; run background work *only* when user-enabled notifications (`memoryAlerts` or `quotaAlerts`) require it. Never wake a sleeping Mac, and never poll in the background to check whether a crowded menu bar hid `NSStatusItem`.
- **Gate expensive readers.** Read `AppleSMC` temperature only when `policy.panel`, `prefs.menu.shown.contains(.temperature)`, or `policy.publicationDue(...)` is true **and** `policy.sensor` (`10 s` / `30 s`) has elapsed. Query `WidgetCenter.getCurrentConfigurations` at most once per `300 s` while visible. Run `Sessions.active` (`proc_pidpath`) only when `prefs.runningOnly && !authorized.isEmpty && policy.visible`.
- **Never block `@MainActor`.** Keep Mach/`sysctl`/IOKit sampling inside `LiveSystemSampler`, CLI `poll()`/`read()` on `MacPulse.AgentClient` (`.utility`), process-table scans on a detached task, snapshot disk writes on `MacPulse.Widget` (`.utility`), and `SIGKILL` follow-ups asynchronous.
- **Diff before drawing or reloading.** `Launch.render()` redraws the status-bar `NSImage` only when `[MenuGroup]` or `MenuOptions` actually change. `WidgetPublisher` skips disk writes when `widgetCount == 0` (unless language, visible provider list, or `stopped` changed) and coalesces `WidgetCenter.reloadTimelines` behind a `1 s` debounce.
- **Bound buffers and release kernel handles.** Keep `History` strictly in memory (`<= 451` points, `15 min`) and reuse capacity in `plot(columns:)`; reuse `SMCReader`'s 80-byte buffers and `ValidatedKeyCache`; deallocate every `mach_host_self()` port and close every `IOKit` service/connection and file descriptor via `defer`.

## Measuring resource use (`scripts/measure.sh`)

Whenever a change touches `Coordinator`, `RefreshPolicy`, `HardwareObserver`, `SystemReader`, `ThermalSensors`, `MenuDrawing`, `SwapAnimation`, `AgentClient`, `Sessions`, or `WidgetPublisher`, run a benchmark from the repo root **with the regular `MacPulse.app` closed**:

```sh
scripts/measure.sh smoke       # 1 min warm-up + 1 min background (fast wakeup & call-count check)
scripts/measure.sh filter      # 1 min warm-up + 1 min with running-agent filter (--filter)
scripts/measure.sh panel       # 1 min warm-up + 5 min with popover open (--panel, 2 s sampling)
scripts/measure.sh background  # 1 min warm-up + 30 min background (sustained footprint & wakeups)
```

`measure.sh` acquires `.build/pulse-measure.lock` via `lockf`, builds `Release` (`arm64`, `-DPULSE_BENCHMARK`), binds local synthetic CLI fixtures (`Tests/Fixtures/Agents/{agy,codex}` — `agy` always reports `81%` 5h / `56%` week; system metrics remain live), disables outbound HTTP, `ClaudeBridge`, notifications, WidgetKit writes, and menu clicks, and writes artifacts to `.build/measure.XXXXXX/` (`build.log`, `app.log`, `stats.txt`).

### Interpreting `stats.txt` (`scripts/measure.c`)

The external C observer samples `proc_pid_rusage(RUSAGE_INFO_V4)` once per second (verifying `ri_proc_start_abstime` against PID reuse) after the `60 s` warm-up and logs cumulative deltas every `30` samples. Divide rates using the printed `seconds` column because `sleep(1)` can drift:

| Field | Meaning |
| --- | --- |
| `cpu`, `child` | Cumulative user + kernel CPU since warm-up as `%` of one core, separately for `MacPulse` and completed child fixtures (Mach ticks converted via `mach_timebase_info`). |
| `current`, `sampled_peak` | Current physical footprint and highest `1 Hz`-sampled footprint since warm-up, in `MiB` (sub-second spikes can fall between samples). |
| `lifetime_peak` | Kernel-tracked maximum physical footprint (`ri_lifetime_max_phys_footprint`) since process start, including warm-up, in `MiB`. |
| `interrupts`, `idle_wakes`, `logical_writes` | Cumulative deltas in interrupt wakeups, package idle wakeups, and logical bytes written since warm-up — **watch these closely for accidental timers or disk churn**. |
| `<fixture> calls including warm-up` | Exact invocation count per CLI fixture and subcommand recorded in `Fixtures/counts/`. |

**Scope limits:** Benchmarks measure the app and local fixtures; they exclude real vendor auth/network latency and `chronod`/WidgetKit rendering. Use `smoke`/`filter` to catch extra CLI calls or wakeup regressions, and `panel`/`background` to verify steady-state CPU and memory stability.

## Sources

- `scripts/measure.sh`, `scripts/measure.c`, `Tests/Fixtures/Agents/`
- `App/Bootstrap/AppBootstrap.swift`, `App/Coordinator.swift`, `App/Launch.swift`, `App/WidgetPublisher.swift`
- `Sources/PulseCore/RefreshPolicy.swift`, `Sources/PulseCore/History.swift`, `Sources/PulseSources/`
