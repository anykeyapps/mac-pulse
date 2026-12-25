# ADR-0005: Verified AppleSMC CPU sensor intersection across `iSMC` and `Stats`

- **Status:** accepted
- **Tier:** Pattern
- **Date:** 2026-12-24

## Context

Apple does not publish official AppleSMC four-character temperature key tables for Apple Silicon SoCs (`M1` through `M6` and `A18 Pro`), while `ProcessInfo.processInfo.thermalState` exposes only a coarse four-level qualitative bucket (`nominal`, `fair`, `serious`, `critical`) with no degree reading.

Open-source macOS hardware monitors (notably `iSMC` and `Stats`) maintain reverse-engineered key tables, but they face two hazards:
1. **Unbounded SMC scanning (`#KEY` enumeration)** reads hundreds of keys per sample, increasing IOKit call overhead and risking misinterpreting non-float or non-thermal registers.
2. **Disputed key labels across tools** — certain `T*` channels correspond to GPU clusters, NAND/storage, power rails, or SoC fabric rather than CPU cores, and third-party tables occasionally disagree (for example, `Tf*` fabric blocks on M3 and `Te0c`, `Te0h`, `Te0i` on M6). Including a hotter GPU or fabric probe under "CPU temperature" misleads users; averaging probes hides single-core thermal throttling.

## Decision

Read AppleSMC CPU temperature in `ThermalSensors` using **static per-chip allowlists (`M1`–`M6`, `A18`, plus explicit `hw.model` overrides such as `Mac18,5`) restricted strictly to the intersection of CPU die channels corroborated by both `iSMC` and `Stats`**, and report the **maximum valid reading (`1...130 °C`)**.

- Exclude all GPU, ANE, storage, battery/power, and fabric channels, as well as any probe whose CPU classification differs between `iSMC` and `Stats` (`Tf*` on M3; `Te0c`, `Te0h`, `Te0i` on M6).
- Validate each allowlisted key once per chip/model against AppleSMC command `.info` (`4`-byte `"flt "` type) and cache supported keys in `ValidatedKeyCache` so steady-state samples perform only direct `.read` calls over a single `AppleSMC` connection with reused 80-byte buffers.
- When a Mac model has no verified map or all readings fall outside `1...130 °C`, report temperature as `.missing` (`— °C`) rather than guessing keys or substituting `0 °C`, while continuing to report macOS `Heat` (`thermalState`) independently.

## Consequences

- **Trustworthy readings:** every displayed `°C` value comes from a cross-verified `"flt "` CPU probe, and reporting the maximum reflects peak core heat.
- **Minimal IOKit overhead:** no SMC key-table enumeration occurs at runtime, and temperature reads are further gated by `RefreshPolicy.sensor` (`10 s` / `30 s`) and consumer visibility.
- **Maintenance rule:** supporting a future Apple Silicon generation requires cross-checking its CPU keys against at least two independent hardware references (or hardware verification) before adding an entry to `ThermalSensors.verifiedChipFamilies`.

## References

- **Sources:** `Sources/PulseSources/ThermalSensors.swift`, `Tests/PulseSourcesTests/SystemMetricsTests.swift`
- **Related docs:** [`../system-and-thermal-sampling.md`](../system-and-thermal-sampling.md), [`../../conventions/performance.md`](../../conventions/performance.md), [`../../conventions/ui-and-localization.md`](../../conventions/ui-and-localization.md)
