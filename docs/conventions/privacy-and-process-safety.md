# Privacy, subprocess, and filesystem safety

> **Hard boundaries protecting user credentials, terminal sessions, filesystem state, and live host services.**
> Wire schemas and file permissions live in [`../contracts/`](../contracts/README.md).

## Enforced

- **Executable & directory ownership/mode gate (`AgentClient.executable`)** — Only regular executable files inside non-world-writable candidate directories (`~/.local/bin`, user toolchain directories, `/opt/homebrew/bin`, `/usr/local/bin`) owned by `getuid()` or `root` (`0`) without world-write permission (`mode & 0o002 == 0`) are executed or included in subprocess `PATH` (`Sources/PulseSources/Agents/Client.swift`).
- **Symlink, FIFO, and permission guards (`ClaudeProfile`)** — Rejects symlinked `~/.claude/settings.json`; requires `~/.claude/mac-pulse` to be a real directory owned by `getuid()` with mode `0700`; writes `settings.json` and `original.json` atomically with mode `0600`; installs `bridge` with `0700`; opens the `events` FIFO with `O_NOFOLLOW | O_NONBLOCK` and verifies `S_IFIFO` + `st_uid == getuid()` via `fstat` (`Sources/PulseSources/Agents/ClaudeBridge.swift`).
- **Scoped subprocess termination (`ProcessSlot` & `Sessions`)** — `ProcessSlot` signals only the exact child PID it spawned (`RequestTicket` match). `Sessions.active` excludes `ppid == getpid()` and `pgid == getpgrp()` and inspects only `kinfo_proc` + `proc_pidpath` (never reading another process's `argv` or environment).
- **Credential-free, no-redirect HTTP (`Updates`)** — GitHub release checks use `URLSessionConfiguration.ephemeral` with nil cookie, credential, and URL caches, `NoRedirect` (`willPerformHTTPRedirection` passes `nil`), strict URL/SemVer matching in `Release.parse`, and zero outbound telemetry (`App/Updates/Updates.swift`, `Sources/PulseCore/UpdatePolicy.swift`).

## Observed — non-negotiable rules

- **Never read chat histories, prompt transcripts, API keys, or auth token files.** Mac Pulse obtains usage exclusively through official CLI status commands (`codex`, `agy`, `claude`) and the opt-in `ClaudeBridge` `statusLine` tap. Never initiate model inference or sign the user in/out.
- **Never persist account identifiers or raw CLI output.** `AgentParser.identity` keeps only an in-memory `Int` `hashValue` for detecting live account switches during a session. Do not write emails, usernames, CLI stdout, or process lists to `UserDefaults`, `pulse-v1.json`, logs, or benchmark outputs (`scripts/measure.c` logs only `rusage_info_v4` counters).
- **Sanitize subprocess environments.** Spawn external CLIs with `cwd = "/"` and an explicit minimal environment (`HOME`, standard system `PATH`, `LANG`, `USER`). Never evaluate user shell strings inside Mac Pulse (`ClaudeProfile` leaves user `statusLine` evaluation inside Claude Code's own shell and refuses automatic overwrite if `settings.json` diverged from `installed`).
- **Preserve host services and developer state.** Tests, `--demo`, and `scripts/measure.sh` must never touch `UserDefaults.standard`, `~/.claude/`, Login Items (`SMAppService`), `UNUserNotificationCenter`, or running live collectors, VPN/SSH tunnels, or screen-sharing sessions.
- **Keep local artifacts out of Git.** Never commit real system/widget snapshots, local settings dumps, `.build/` artifacts, `.dmg` images, or `.log` files (`.gitignore`).

## Sources

- `AGENTS.md`, `.gitignore`
- `Sources/PulseSources/Agents/Client.swift`, `Sources/PulseSources/Agents/Agents.swift`
- `Sources/PulseSources/Agents/ClaudeBridge.swift`, `Sources/PulseSources/Agents/Sessions.swift`
- `App/Updates/Updates.swift`, `Sources/PulseCore/UpdatePolicy.swift`, `scripts/measure.c`
