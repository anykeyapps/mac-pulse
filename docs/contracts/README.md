# External and IPC contracts

> **What crosses process, filesystem, App Group, URL, and network boundaries:** exact schemas, byte/time limits, and validation guards.
> How the app orchestrates these boundaries internally lives in [`../architecture/`](../architecture/README.md); security and privacy rules live in [`../conventions/privacy-and-process-safety.md`](../conventions/privacy-and-process-safety.md).

## Boundary map

Mac Pulse has no custom backend server. Every external interaction crosses one of five strictly validated local or read-only HTTP boundaries:

| Boundary | Transport | Max size / timeout | Page |
| --- | --- | --- | --- |
| **AI coding CLIs** (`codex`, `agy`, `claude`) | Short-lived child `Process` stdio / JSON-RPC | `512 KiB` stdout · `10 s` timeout | [`agent-cli-protocols.md`](./agent-cli-protocols.md) |
| **Claude status-line bridge** | `settings.json` `tee` wrapper → `ClaudeBridge` → POSIX FIFO | `< 512 B` NDJSON line · `60 s` freshness | [`claude-bridge-ipc.md`](./claude-bridge-ipc.md) |
| **Widget snapshot & App Group** | Atomic JSON file `pulse-v1.json` + shared `UserDefaults` | `256 KiB` file cap · schema `1` | [`storage-widget-and-releases.md`](./storage-widget-and-releases.md#widget-snapshot-pulse-v1json--app-group) |
| **Deep-link routes** | `macpulse://` URL scheme & `UNNotification` `userInfo` | Fixed host whitelist | [`storage-widget-and-releases.md`](./storage-widget-and-releases.md#url-scheme--notification-routes) |
| **Preferences & GitHub Releases** | App `UserDefaults` + ephemeral `GET /releases/latest` | No redirects · `10 s` timeout · `ETag` | [`storage-widget-and-releases.md`](./storage-widget-and-releases.md#app-userdefaults--github-releases-api) |

## Cross-boundary invariants

- **Validate untrusted payloads before constructing domain models.** `QuotaWindow` rejects NaN/infinite values, negative numbers, percentages `> 100`, non-positive durations without labels, and group names `> 64` characters or containing newlines.
- **Fail closed without wiping prior valid readings.** Malformed output, timeouts, or HTTP failures transition `Observed.state` while retaining the last verified `value` and `measured` timestamp.
- **Check file identity before reading or writing.** Cross-process files verify symlink absence / `O_NOFOLLOW`, regular-file or `S_IFIFO` mode, and `getuid()` ownership.

## Sources

- `Sources/PulseCore/Models.swift`, `Sources/PulseCore/WidgetSnapshot.swift`, `Sources/PulseCore/UpdatePolicy.swift`
- `Sources/PulseSources/Agents/`, `ClaudeBridge/main.swift`, `Shared/Group.swift`, `App/Updates/Updates.swift`
