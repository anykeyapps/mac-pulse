# AGENTS.md

Guidance for coding agents working in this repository.

**This file is loaded into every session — keep it short.** It holds orientation, non-negotiable ground rules, the verification gate, and a router. Detailed facts, rules, and wire schemas live in [`docs/`](./docs/README.md): add new guidance to the matching topic page and link it here.

## Project context

[Mac Pulse](./README.md) is a lightweight native macOS menu bar monitor for system metrics (RAM, memory pressure, swap, CPU load, AppleSMC CPU temperature) and AI coding agent quotas (**Codex**, **Antigravity**, **Claude Code**). Targets Apple Silicon (`arm64`) on macOS 26.0+.

`MacPulse.xcodeproj` builds `MacPulse.app`, the `PulseWidget` WidgetKit extension, and the `ClaudeBridge` status-line helper. The local Swift 6.2 package `MacPulseKit` (`Package.swift`) provides pure domain logic (`PulseCore`) and system/CLI readers (`PulseSources`).

## Documentation map — fetch the slice you need

| Read | When |
| --- | --- |
| [`docs/architecture/README.md`](./docs/architecture/README.md) | Target graph, runtime data flow, and where each subsystem lives. |
| [`docs/architecture/scheduler-and-lifecycle.md`](./docs/architecture/scheduler-and-lifecycle.md) | Touching `Coordinator`, `RefreshPolicy`, battery saving, idle/sleep handling, `Job` backoff, or `AppBootstrap` modes. |
| [`docs/architecture/system-and-thermal-sampling.md`](./docs/architecture/system-and-thermal-sampling.md) | Touching `SystemReader`, Mach/`sysctl` formulas, `ThermalSensors` (AppleSMC key maps), or 15-minute `History`. |
| [`docs/architecture/agent-monitoring.md`](./docs/architecture/agent-monitoring.md) | Touching `AgentMonitor`, CLI discovery, `AgentClient`/`ProcessSlot`, multi-group quotas, `Sessions`, or `ClaudeProfile`. |
| [`docs/architecture/ui-surfaces-and-routing.md`](./docs/architecture/ui-surfaces-and-routing.md) | Touching `Launch`, `MenuDrawing`, `Panel`, `Settings`, `WindowRouter`, `AppRoute`, widgets, alerts, or `Updates`. |
| [`docs/architecture/adrs/README.md`](./docs/architecture/adrs/README.md) | Non-trivial changes in areas covered by ADRs (single-process/widget model, CLI/bridge credential boundary, AppKit menu rendering, `AppEnvironment` DI, AppleSMC key maps, GitHub updates), or proposing a new ADR. |
| [`docs/contracts/README.md`](./docs/contracts/README.md) | Crossing process, file, App Group, URL, or HTTP boundaries (overview + security limits). |
| [`docs/contracts/agent-cli-protocols.md`](./docs/contracts/agent-cli-protocols.md) | Changing CLI invocations, `codex app-server` JSON-RPC, `agy usage --json`, `claude auth status`, or quota parsing. |
| [`docs/contracts/claude-bridge-ipc.md`](./docs/contracts/claude-bridge-ipc.md) | Touching `~/.claude/settings.json` wrapping, `~/.claude/mac-pulse/` files, FIFO events, or `ClaudeBridge`. |
| [`docs/contracts/storage-widget-and-releases.md`](./docs/contracts/storage-widget-and-releases.md) | Touching `pulse-v1.json`, `SharedGroup` entitlements, `macpulse://` URLs, `UserDefaults` keys, or GitHub release checks. |
| [`docs/conventions/README.md`](./docs/conventions/README.md) | Writing or reviewing code — index of `Enforced` and `Observed` project rules. |
| [`docs/conventions/documentation.md`](./docs/conventions/documentation.md) | **Before adding, editing, splitting, or moving any page in `docs/` or an ADR.** |
| [`docs/conventions/code-and-targets.md`](./docs/conventions/code-and-targets.md) | Placing files across targets, Swift 6.2 concurrency (`@MainActor` / `Sendable`), `AppEnvironment` DI, formatting, plists. |
| [`docs/conventions/performance.md`](./docs/conventions/performance.md) | **Before changing timers, polling, sensors, drawing, or subprocesses** — lightweight invariants and `scripts/measure.sh`. |
| [`docs/conventions/privacy-and-process-safety.md`](./docs/conventions/privacy-and-process-safety.md) | Handling CLI processes, user files, account identity, permissions, or network requests. |
| [`docs/conventions/ui-and-localization.md`](./docs/conventions/ui-and-localization.md) | Menu bar geometry/contrast, units (`kb`/`mb`/`gb`/`mb/s`), `0` vs `—`, `Localizable.xcstrings` (`en`/`ru`), VoiceOver. |
| [`docs/conventions/testing-and-verification.md`](./docs/conventions/testing-and-verification.md) | Writing Swift Testing or XCTest suites, synthetic fixtures, isolated `UserDefaults`, or running release checks. |
| [`docs/commands.md`](./docs/commands.md) | Full command reference: builds, demo flags, test filters, `verify.sh`, `measure.sh`, `dmg.sh`, `release.sh`. |
| [`docs/glossary.md`](./docs/glossary.md) | Project-specific terms and types (`ProcessSlot`, `RequestTicket`, `MenuGroup`, `SharedGroup`, `Heat` vs AppleSMC, …). |

## Verification gate

```sh
scripts/verify.sh    # Shell/C/plist lint, swift build & test, Xcode AppTests, Release arm64 bundle & codesign check
```

Run the relevant fast checks (`swift test`, `xcodebuild ... test`) while iterating, and run `scripts/verify.sh` before finishing code changes. When touching sampling, scheduling, rendering, or CLI execution, measure resource impact via `scripts/measure.sh` ([`performance.md`](./docs/conventions/performance.md)).

## Ground rules

- **Start with `git status --short --branch`** and preserve existing work.
- **Load only the skills relevant to the task** from `.agents/skills/`.
- **Keep Mac Pulse lightweight.** One shared scheduler drives all work; never add background pollers, redundant redraws, blocking main-thread calls, or idle wakeups ([`performance.md`](./docs/conventions/performance.md)).
- **Isolate tests and benchmarks.** Use isolated `UserDefaults` suites, temporary directories, and synthetic data/fixtures for tests. Keep any live collector, user CLI sessions, and remote access running untouched.
- **Respect privacy and local state.** Never read chat logs or auth tokens, never persist account identifiers, and keep local settings, logs, real snapshots, and reports out of Git.
- **Track bugs and deferred work in GitHub Issues** — do not create in-repo tech-debt files, and discuss ADRs with the owner before recording them ([`documentation.md`](./docs/conventions/documentation.md)).
- **Run the available checks** for your changes and report any gaps.
