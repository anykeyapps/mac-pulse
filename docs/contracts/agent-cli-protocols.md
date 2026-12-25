# Agent CLI protocols

> **Wire contract between `AgentClient` / `AgentParser` and external CLI binaries (`codex`, `agy`, `claude`).**
> Internal queueing and `RequestTicket` cancellation live in [`../architecture/agent-monitoring.md`](../architecture/agent-monitoring.md).

## Executable resolution & subprocess sandbox

`AgentClient` (`Sources/PulseSources/Agents/Client.swift`) searches candidate directories in order:
1. `~/.local/bin`, `~/.volta/bin`, `~/.bun/bin`, `~/.local/share/mise/shims`, `~/.asdf/shims`, `~/.npm-global/bin`
2. `fnm` default aliases and versioned `installation/bin` directories (`~/.local/share/fnm` and `~/Library/Application Support/fnm`, newest first)
3. `nvm` (`~/.nvm/current/bin` and `~/.nvm/versions/node/*/bin`, hoisting `~/.nvm/alias/default` ahead of remaining versions sorted newest first)
4. `/opt/homebrew/bin` and `/usr/local/bin`

Symlinks are resolved (`resolvingSymlinksInPath()`). Both the candidate directory and the resolved binary are accepted only if owned by `getuid()` or `root` (`0`) and not world-writable (`mode & 0o002 == 0`), with the binary being a regular executable file.

Every child `Process` runs with:
- `currentDirectoryURL = "/"`
- Minimal environment: `HOME`, `PATH` (deduplicated from the resolved executable's directory, verified non-world-writable candidate directories, and `/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin` so `#!/usr/bin/env node` resolves toolchain runtimes), `LANG="en_US.UTF-8"`, `USER` (user shell variables and API keys from interactive dotfiles are never inherited).
- `10 s` wall-clock timeout (`ProcessInfo.processInfo.systemUptime`), `50 ms` `poll()` loop, and a hard **`524_288` byte (`512 KiB`)** output cap (`AgentFailure.malformed` on overflow).

## Login & account inspection (`inspect`)

| Provider | Binary & arguments | `stderr` | `.authorized` condition | In-memory identity (`Int?`) |
| --- | --- | --- | --- | --- |
| **Codex** | `codex login status` | Merged into `stdout` | Exit `0`, no negative phrase (`not logged in`, `not signed in`, `logged out`, `not authenticated`), and at least one positive phrase (`logged in`, `signed in`, `authenticated as`) on a line not mentioning `api key`. | `hashValue` of the first whitespace-delimited token after `logged in as `, `signed in as `, or `authenticated as `. |
| **Antigravity** | `agy login --status` | Merged into `stdout` | Same line rules as Codex (`api key`-only output resolves to `.signedOut`). | Same prefix extraction as Codex. |
| **Claude Code** | `claude auth status --json` | `/dev/null` | Exit `0`, JSON `loggedIn === true` (strict `CFBoolean` type check), and `authMethod` does not contain `"api"` (case-insensitive). | `hashValue` of non-empty JSON string `email`. |

Account hashes are process-local (`Int.hashValue` is randomly seeded per launch) and are never persisted.

## Quota requests (`fetch`)

### Codex — `codex app-server` (JSON-RPC over stdio)

`AgentClient` keeps `stdin` open (`F_SETNOSIGPIPE`) and runs a two-step newline-delimited JSON-RPC exchange:

1. **Client → Server (`id: 1`):**
   ```json
   {"method":"initialize","id":1,"params":{"clientInfo":{"name":"mac_pulse","title":"Mac Pulse","version":"1.0.0"}}}
   ```
2. **Server → Client:** line with `"id": 1` and non-null `"result"`. Client then sends:
   ```json
   {"method":"initialized","params":{}}
   {"method":"account/rateLimits/read","id":2,"params":{}}
   ```
3. **Server → Client (`id: 2`):** `"result"` object containing `rateLimitsByLimitId` (`{ "<group>": <bucket> }`) or single `rateLimits` (`limitId ?? "codex"`). Each bucket inspects `"primary"` and `"secondary"`:
   - `usedPercent` (`0...100` number, converted to `remaining = 100 - usedPercent`)
   - `windowDurationMins` (exact positive integer minutes → `seconds = minutes * 60`)
   - `resetsAt` (optional Unix timestamp in `0...253_402_300_799`)

If any JSON-RPC response contains `"error"`, `AgentClient` checks for rate-limit delay fields and otherwise throws `AgentFailure.offline`.

### Antigravity — `agy usage --json`

`stdin` is closed immediately; `stderr` is discarded. `AgentParser.quotas(.agy, data)` reads `command.data.groups` (or top-level `groups`), where each element has:
- `name`: string (`1...64` chars, no newlines; `"Gemini Models"` / `"Gemini"` sorts first).
- `buckets`: array of objects with:
  - `window`: `"5h"` (`18_000 s`), `"weekly"` (`604_800 s`), or an arbitrary string truncated to `24` chars as `QuotaWindow.label`.
  - `remaining_fraction` (`0.0...1.0` → `remaining = fraction * 100`, `unit = "%"`) **or** `remaining_count` (`>= 0`, `unit = "count"`).
  - `reset_time`: optional ISO-8601 timestamp string.

### Rate-limit error envelope (`retryDelay`)

On non-zero exit or JSON-RPC error, `AgentParser.retryDelay` inspects top-level JSON or nested `data` for positive finite `retryAfterSeconds` or `retry_after`, throwing `AgentFailure.limited(seconds)` so `Job` enforces `restrictedUntil`.

## Sources

- `Sources/PulseSources/Agents/Client.swift`
- `Sources/PulseSources/Agents/Agents.swift`
- `Tests/Fixtures/Agents/codex`, `Tests/Fixtures/Agents/agy`
