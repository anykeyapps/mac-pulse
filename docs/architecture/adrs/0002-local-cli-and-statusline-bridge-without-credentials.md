# ADR-0002: Official local CLIs and opt-in status-line bridge without reading credentials

- **Status:** accepted
- **Tier:** Core
- **Date:** 2026-12-24

## Context

Mac Pulse displays remaining 5-hour and weekly quotas for **Codex**, **Antigravity**, and **Claude Code**. Each tool authenticates differently and stores local session state, OAuth tokens, or chat transcripts under the user's home directory or macOS Keychain.

Two integration strategies exist:
1. **Direct credential extraction & private HTTP calls** — read OAuth tokens, cookies, or session files from `~/.codex`, `~/.claude`, or Keychain (or scrape local chat JSONL logs) and call vendor backend endpoints directly from Swift.
2. **Official CLI surfaces & opt-in status-line forwarding** — invoke user-installed CLI binaries (`codex login status` / `codex app-server`, `agy login --status` / `agy usage --json`, `claude auth status --json`) inside a sanitized single-flight `ProcessSlot`, and receive Claude Code quota windows via an explicit user-approved `statusLine` `/usr/bin/tee` wrapper (`ClaudeBridge`) writing NDJSON into a `0600` local FIFO.

Direct token reading violates user privacy expectations, triggers Keychain prompts, couples Mac Pulse to undocumented vendor HTTP endpoints, and risks token leakage or account flags. Conversely, spawning external CLIs carelessly can cause process storms, inherit sensitive shell variables, or clobber user configurations.

## Decision

Acquire agent auth status and quota readings **exclusively through official local CLI commands and the opt-in `ClaudeBridge` status-line tap**, never reading token files, Keychain items, or chat histories, and never calling vendor usage APIs over HTTP directly.

- Run CLI binaries sequentially (`ProcessSlot` + `RequestTicket`) with a minimal environment (`HOME`, system `PATH`, `LANG`, `USER`), `cwd = "/"`, `10 s` timeout, and `512 KiB` output ceiling, accepting only non-world-writable executables owned by `getuid()` or `root`.
- Treat API-key-only logins as `.signedOut` for quota tracking rather than probing model endpoints or running inference.
- Compare signed-in accounts using only a process-local `Int` `hashValue` in memory (`AgentParser.identity`) to clear stale readings on account switch without persisting emails or usernames.
- Wrap `~/.claude/settings.json` `statusLine` only after explicit user consent, teeing stdin to `~/.claude/mac-pulse/bridge` while leaving user shell command evaluation untouched inside Claude Code and aborting automatic restore if external edits changed `settings.json`.

## Consequences

- **Strong privacy boundary:** Mac Pulse never handles bearer tokens, cookies, prompts, or chat logs, and never triggers model billing.
- **Resilience to auth internals:** token refresh, SSO, and credential storage remain owned by each vendor's CLI.
- **Controlled overhead:** subprocess startup cost is bounded by single-flight queueing, `5 min` / `15 min` / `30 min` intervals, and `Job` failure/rate-limit backoff; Claude Code pushes updates at zero polling cost via FIFO.
- **Constraint:** Claude Code quotas update when Claude Code emits a status line event rather than on an arbitrary background timer (handled explicitly via `.waiting`, window `reset` expiry with a `24 h` staleness cap, and sanitized `ClaudeCache` persistence across restarts).

## References

- **Sources:** `Sources/PulseSources/Agents/`, `ClaudeBridge/`, `App/Monitoring/AgentMonitor.swift`
- **Related ADRs:** [ADR-0001](./0001-single-process-and-passive-widget-snapshot.md)
- **Related docs:** [`../agent-monitoring.md`](../agent-monitoring.md), [`../../contracts/agent-cli-protocols.md`](../../contracts/agent-cli-protocols.md), [`../../contracts/claude-bridge-ipc.md`](../../contracts/claude-bridge-ipc.md), [`../../conventions/privacy-and-process-safety.md`](../../conventions/privacy-and-process-safety.md)
