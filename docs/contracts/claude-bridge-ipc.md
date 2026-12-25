# Claude status-line bridge IPC

> **Filesystem and FIFO contract connecting Claude Code's `statusLine` hook to Mac Pulse:** `ClaudeProfile` and `ClaudeBridge`.
> How `Coordinator` and `AgentMonitor` consume the event stream lives in [`../architecture/agent-monitoring.md`](../architecture/agent-monitoring.md).

## Filesystem layout & permissions

All bridge state lives under `~/.claude/` (`Sources/PulseSources/Agents/ClaudeBridge.swift`):

| Path | Type & mode | Purpose |
| --- | --- | --- |
| `~/.claude/settings.json` | Regular JSON file (`0600` on write) | Claude Code configuration; rejected (`BridgeError.incompatible`) if it is a symbolic link. |
| `~/.claude/mac-pulse/` | Directory (`0700`, owner `getuid()`) | Private bridge directory; verified for exact owner and `0700` mode before installing. |
| `~/.claude/mac-pulse/bridge` | Regular executable (`0700`) | Copy of `MacPulse.app/Contents/MacOS/ClaudeBridge`. |
| `~/.claude/mac-pulse/original.json` | Regular JSON file (`0600`) | Presence marks `ClaudeProfile.enabled == true`. Stores `before`, `installed`, and `helper` identity. |
| `~/.claude/mac-pulse/events` | POSIX FIFO (`0600`, `S_IFIFO`) | Non-blocking local event pipe between `bridge` writers and Mac Pulse's reader. |

## `settings.json` wrapping & restoration

1. **Enable (`ClaudeProfile.enable(consent:tool:)`)** — Requires `consent == true` (`BridgeError.refused` otherwise). If `settings.json` already defines `statusLine`, it must be a JSON object with `"type": "command"` and a non-empty `"command"` string that does not already contain `"mac-pulse/bridge"`. If absent, the prior command defaults to `"/bin/cat >/dev/null"`.
2. **Non-evaluative `tee` pipeline** — Mac Pulse never executes the user's shell command itself. Instead, it wraps `statusLine.command` so Claude Code's own shell pipes stdin through `/usr/bin/tee`:
   ```sh
   /bin/bash -c '/usr/bin/tee >("$1" >/dev/null 2>&1 || /bin/cat >/dev/null)' pulse '<escaped ~/.claude/mac-pulse/bridge>' | (
   <prior command>
   )
   ```
   If `bridge` fails or Mac Pulse is closed, `|| /bin/cat >/dev/null` drains the tee branch so the user's original status line never breaks or stalls on `SIGPIPE`.
3. **Backup & race check (`original.json`)** — Records:
   ```json
   {
     "before": "<original statusLine object or null>",
     "helper": "<inode>-<size>-<mtime>",
     "installed": { "command": "...", "type": "command" }
   }
   ```
   Re-reads `settings.json` immediately before the atomic overwrite; if an external process mutated `settings.json` mid-setup, installation aborts (`BridgeError.changed`) and rolls back its files.
4. **Helper auto-refresh (`refreshHelperIfNeeded`)** — On app launch, if `bridge` still matches the `inode-size-mtime` recorded in `original.json["helper"]` and its bytes differ from the bundled `ClaudeBridge`, Mac Pulse atomically updates `bridge` (`0700`) and refreshes `original.json["helper"]`. Modified external binaries are never overwritten.
5. **Safe disconnect (`disable()` / `bridge --disconnect`)** — Restores `before` (or deletes `statusLine` when `before` is `null`) and removes `original.json` + `bridge` **only** if `settings.json["statusLine"]` still equals `original.json["installed"]`. Otherwise throws `BridgeError.changed` so third-party edits are preserved.

## Stdin & FIFO wire format

### Input from Claude Code (`stdin` to `ClaudeBridge`)

`AgentParser.quotas(.claude, data)` extracts `rate_limits` from Claude Code's status-line JSON:
- `rate_limits.five_hour`: `used_percentage` (`0...100` → `300 min` window, `remaining = 100 - used`) and optional Unix epoch `resets_at`.
- `rate_limits.seven_day`: `used_percentage` (`0...100` → `10_080 min` window) and optional Unix epoch `resets_at`.

### Output to `~/.claude/mac-pulse/events` (`ClaudeEvent` NDJSON)

`ClaudeProfile.forward(_:)` encodes `ClaudeEvent(date: Date, windows: [QuotaWindow])` using `JSONEncoder` default `Date` encoding (seconds since 2001-01-01 reference date) followed by `\n` (`0x0A`):
- Payload must be **`< 512` bytes**.
- Writer opens the FIFO with `O_WRONLY | O_NONBLOCK | O_NOFOLLOW` and checks `fstat` (`S_IFIFO` and `st_uid == getuid()`). If Mac Pulse is not listening (`ENXIO`), `open` returns `< 0` and `bridge` exits silently in milliseconds.
- Reader (`ClaudeProfile.listen`) creates/opens the FIFO with `O_RDWR | O_NONBLOCK | O_NOFOLLOW`, verifies `S_IFIFO` and `st_uid == getuid()`, splits `8192`-byte chunks on `\n`, rejects events older/newer than **`60 s`** (`abs(event.date.timeIntervalSinceNow) < 60`), and ignores out-of-order timestamps (`event.date <= lastMeasured`).

## Sources

- `ClaudeBridge/main.swift`
- `Sources/PulseSources/Agents/ClaudeBridge.swift`
- `Sources/PulseSources/Agents/Agents.swift`
