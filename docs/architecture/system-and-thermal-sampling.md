# System and thermal sampling

> **How hardware readings and 15-minute histories are measured:** `LiveSystemSampler`, `SystemReader`, `ThermalSensors`, and `History`.
> Refresh intervals live in [`scheduler-and-lifecycle.md`](./scheduler-and-lifecycle.md); benchmark tooling lives in [`../conventions/performance.md`](../conventions/performance.md).

## Off-main-thread sampling (`LiveSystemSampler` & `SystemReader`)

`AppEnvironment.live` wraps `SystemReader` inside the private `LiveSystemSampler` actor (`App/Environment/AppEnvironment.swift`), keeping Mach, `sysctl`, and IOKit calls off `@MainActor`.

On each `SystemReader.read(period:temperature:at:uptime:)` call (`Sources/PulseSources/SystemMetrics.swift`):

1. **Gap detection** — If `uptime - lastTime > 2 * max(period, previousPeriod)`, `interrupt()` clears `previous` CPU ticks, `swapouts`, and `lastTime`, and increments the `segment` counter on every `History` series so rates and sparklines never bridge across sleep or paused intervals.
2. **CPU load (`SystemMetric.cpu`)** — Reads `host_statistics64(HOST_CPU_LOAD_INFO)`. Busy percentage across all logical cores is `100 * (deltaTotal - deltaIdle) / deltaTotal` (`100%` means every logical core was busy throughout the interval). Returns `nil` (`SourceState.missing`) on the first sample after launch or interruption because two tick snapshots are required.
3. **Used RAM (`SystemMetric.ram`)** — Reads `host_statistics64(HOST_VM_INFO64)` and system page size (`getpagesize()`). Computed in 128-bit integer arithmetic (`Counters.ram`) as:
   `(internal_page_count - purgeable_count + wire_count + compressor_page_count) * pageSize`, validated against `physicalMemory`.
4. **Swap usage & swap-out rate (`SystemMetric.swap`, `.swapRate`, `.swapDelta`)** — Active and allocated swap (`xsu_used`, `xsu_total`) come from `sysctlbyname("vm.swapusage")`. `swapRate` (bytes/sec) computes `(nowSwapouts - prevSwapouts) * pageSize / elapsed` from `vm_statistics64.swapouts`; memory compression alone does not count as disk swap-out. `swapDelta` records the 5-minute (`300 s`) change from `history[.swap]`.
5. **Memory pressure & thermal state (`.pressure`, `.thermal`)** — Reads `sysctlbyname("kern.memorystatus_vm_pressure_level")` (`1` normal, `2` warning, `4` critical) and `ProcessInfo.processInfo.thermalState` (`0...3` → `Heat`).

Every Mach host port obtained from `mach_host_self()` is immediately released via `mach_port_deallocate(mach_task_self_, host)` to prevent Mach port leaks over multi-day runs.

## CPU temperature

`ThermalSensors` (`Sources/PulseSources/ThermalSensors.swift`) resolves the current Mac (`hw.model` override first, then `DeviceInfo.current.chip` tokens from `IODeviceTree:/product` / `machdep.cpu.brand_string`) to a curated set of four-character AppleSMC keys covering **M1, M2, M3, M4, M5, M6** (including `Mac18,5`), and **A18 Pro** (rationale: [ADR-0005](./adrs/0005-verified-applesmc-cpu-sensor-intersection.md)).

### Sensor selection rules

- Each chip map contains **only CPU die channels corroborated across both third-party references** ([iSMC](https://github.com/dkorunic/iSMC/blob/master/src/temp.txt) and [Stats](https://github.com/exelban/stats/blob/master/Modules/Sensors/values.swift#L428-L604)).
- Non-CPU and disputed probes are excluded: GPU, storage, power, and fabric sensors — specifically `Tf*` fabric blocks on M3 and `Te0c`, `Te0h`, `Te0i` on M6 where public sensor classifications disagree.
- On the first read for a chip/model key, `SMCReader` queries AppleSMC command `9` (`.info`) over an 80-byte fixed byte buffer (`IOConnectCallStructMethod` index `2`) and caches only keys reporting 4-byte `"flt "` (`0x666C_7420`) payloads in `ValidatedKeyCache`.
- Each subsequent sample opens a single `AppleSMC` IOKit connection, reads the cached float keys (command `5`), filters readings to **`1...130 °C`**, and returns the **highest valid probe**.
- If the chip has no verified map, `AppleSMC` cannot be opened, or all readings fall outside `1...130 °C`, temperature is recorded as `.missing` (`— °C`) while `Heat` (`ProcessInfo.thermalState`) continues independently.

## 15-minute segmented `History`

`History` (`Sources/PulseCore/History.swift`) maintains in-memory series for `.ram`, `.swap`, and `.cpu`:
- **Retention** — Rolling `900 s` (`PulseConstants.historyWindow`), capped at `451` points (`900 s / 2 s + 1`). No historical samples are written to disk.
- **5-minute delta (`delta(period:)`)** — Finds the point closest to `last.time - 300 s` *within the current `segment`* whose distance from the target does not exceed `max(period, nearest.period)`. Returns `nil` until 5 continuous minutes exist in the active segment.
- **Min-max sparkline downsampling (`plot(columns:)`)** — Buckets points by horizontal pixel/column across the 15-minute window, emitting `(min, max)` pairs in chronological order per column and flushing across `segment` boundaries so spikes remain visible without allocating intermediate arrays (`keepingCapacity: true`).

## Sources

- `Sources/PulseSources/SystemMetrics.swift`, `Sources/PulseSources/ThermalSensors.swift`
- `Sources/PulseSources/DeviceInfo.swift`, `Sources/PulseSources/Power.swift`
- `Sources/PulseCore/History.swift`, `Sources/PulseCore/Models.swift`
- `App/Environment/AppEnvironment.swift`, `App/Monitoring/SystemMonitor.swift`
