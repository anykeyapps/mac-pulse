# Agent monitoring

> **How AI coding agent CLIs are discovered, queried, filtered, and projected into UI readings:** `AgentMonitor`, `AgentClient`, `ProcessSlot`, `Sessions`, and `ProviderReading`.
> Rationale lives in [ADR-0002](./adrs/0002-local-cli-and-statusline-bridge-without-credentials.md); exact CLI arguments, JSON payloads, and FIFO wire schemas live in [`../contracts/agent-cli-protocols.md`](../contracts/agent-cli-protocols.md) and [`../contracts/claude-bridge-ipc.md`](../contracts/claude-bridge-ipc.md).

## Providers & data acquisition paths

Mac Pulse tracks three `Provider` cases (`Sources/PulseCore/Models.swift`):
- **Codex (`.codex`)** & **Antigravity (`.agy`)** — Polled on the shared scheduler via `AgentClient.fetchAsync(_:)`.
- **Claude Code (`.claude`)** — Discovery checks installation and account login via `AgentClient.inspectAsync(.claude)`, while quota windows arrive asynchronously through the local status-line FIFO managed by `ClaudeProfile` (`AgentClient.fetch(.claude)` always throws `.unavailable`).

## Discovery & account-switch hygiene (`AgentMonitor`)

`Coordinator.find()` triggers a discovery pass across `Provider.allCases` inside `AgentMonitor.drainIfNeeded(...)` (`App/Monitoring/AgentMonitor.swift`):

1. `AgentClient.executable(_:)` searches user toolchain directories (`~/.local/bin`, `volta`, `bun`, `mise`, `asdf`, `npm-global`, `fnm`, `nvm`) followed by `/opt/homebrew/bin` and `/usr/local/bin` ([`../contracts/agent-cli-protocols.md`](../contracts/agent-cli-protocols.md)), resolving symlinks and accepting only regular, executable files in non-world-writable directories owned by `getuid()` or `root` (`0`).
2. `AgentClient.inspectAsync(_:)` runs the provider's status command and parses `Login` (`.missing`, `.signedOut`, `.authorized`, `.unknown`) plus an in-memory `account: Int?` hash (`AgentParser.identity`). API-key-only sessions classify as `.signedOut` because vendor CLIs do not report subscription quota buckets for raw API keys.
3. `AgentMonitor.applyDiscovery(...)` compares the resolved executable URL and process-local `account` hash against the previous pass. If the binary moved, the user signed out, or the signed-in account changed, cached `ProviderReading` data, active `Job` state, and delivered notifications for that provider are immediately cleared—while preserving the user's menu order and preference toggles in `Preferences`.
4. Newly or still `.authorized` providers (except `.claude`) are enqueued for quota refresh if their `Job` is due.

## Single-flight execution & cancellation (`AgentClient` & `ProcessSlot`)

All CLI subprocesses run through one `AgentClient` instance (`Sources/PulseSources/Agents/Client.swift`) on a `.utility` dispatch queue gated by `ProcessSlot`:

- **One child process at a time** — `AgentMonitor` drains discovery and queued `Provider` fetches sequentially (`draining` task), and `ProcessSlot` enforces `current == nil` under `NSLock` so Mac Pulse never bursts parallel Node/Go/Rust CLI startups.
- **Scoped cancellation (`RequestTicket` & `cancelEpoch`)** — Every `inspectAsync` / `fetchAsync` issues a `RequestTicket(id, epoch, flag)`. Cancelling one Swift `Task` calls `running.stop(ticketID: ticket.id)`, terminating *only* the matching child PID (`SIGTERM`, followed after `50 ms` on a `.utility` queue by `SIGKILL` if still alive) without touching a newer process or blocking `@MainActor`. Global `cancel()` (on system sleep) increments `cancelEpoch`; `shutdown()` (on app quit) permanently disables future launches.
- **Clean EOF teardown** — `ProcessSlot.finish` gives stdin-driven RPC children (`codex app-server`) up to `15 ms` to exit cleanly after pipe `close()` before sending `SIGTERM` / `SIGKILL` and `waitUntilExit()`.

## Multi-group projection (`ProviderReading`)

`AgentParser.quotas` returns `Groups` (`[String: [QuotaWindow]]`), stored in `ProviderReading` (`Sources/PulseCore/Models.swift`):
- Group names sort deterministically with provider defaults hoisted first (`"Gemini Models"` or `"Gemini"` for `.agy`; `"codex"` for `.codex`).
- **Menu bar, widgets, and alerts** read `selectedReading(preferredGroup: prefs.groups[provider])` — one group per provider. Switching `prefs.groups[.agy]` in Settings re-projects cached groups locally without spawning a CLI request.
- **Popover panel** reads `panelReadings(preferredGroup:)`, expanding **all** model groups for Antigravity while keeping a single group for Codex and Claude Code.
- **Staleness, waiting states & Claude cache** — Readings become `.stale` after `2 * policy.quota` for polled providers or `24 h` (`PulseConstants.claudeLifetime`) for Claude Code while non-expired windows remain. If all previously known windows pass their `reset` time (`windows(at: now).isEmpty`), status becomes `.waiting` until the next reading arrives. When Claude's bridge is connected before its first status-line event, `AgentMonitor.visible` emits an explicit `.waiting` placeholder. Live Claude readings persist sanitized windows and `measured` timestamp via `ClaudeCache` (`UserDefaults` key `"claude1"`, zero account data) so relaunches restore active windows immediately, and wipe `"claude1"` on sign-out, missing binary, account switch, disabling tracking, or bridge disconnect.

## Running-agent terminal filter (`Sessions`)

When `prefs.runningOnly` is enabled, `Sessions.active(executables:)` (`Sources/PulseSources/Agents/Sessions.swift`) runs on a detached task:
- Queries `sysctl([CTL_KERN, KERN_PROC, KERN_PROC_UID, uid])` for current-user processes.
- Keeps only foreground terminal processes (`e_tdev != -1 && e_tpgid == e_pgid`) that are **not** children or process-group peers of Mac Pulse (`ppid != getpid() && pgid != getpgrp()`).
- Matches by `p_comm` first, then falls back to `proc_pidpath` against resolved `AgentClient` executables, binary basenames, or versioned parent directories (such as `~/.local/share/claude/versions/<X.Y.Z>`) without reading process `argv` or environment variables.

## Sources

- `App/Monitoring/AgentMonitor.swift`, `App/Coordinator.swift`
- `Sources/PulseSources/Agents/Client.swift`, `Sources/PulseSources/Agents/Agents.swift`
- `Sources/PulseSources/Agents/ClaudeBridge.swift`, `Sources/PulseSources/Agents/Sessions.swift`
- `Sources/PulseCore/Models.swift`
