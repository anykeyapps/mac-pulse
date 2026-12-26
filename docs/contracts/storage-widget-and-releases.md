# Storage, widget snapshot, URL routes, and GitHub Releases

> **Schemas and contracts for `pulse-v1.json`, App Group entitlements, `macpulse://` deep links, `UserDefaults`, and GitHub release checks.**
> How `WidgetPublisher`, `WindowRouter`, and `Updates` drive these contracts lives in [`../architecture/ui-surfaces-and-routing.md`](../architecture/ui-surfaces-and-routing.md).

## Widget snapshot (`pulse-v1.json`) & App Group

`SharedGroup` (`Shared/Group.swift`) resolves the shared container only when **both** `PulseTeam` (`$(PULSE_ACTIVE_TEAM)`) and `PulseGroup` (`$(PULSE_ACTIVE_GROUP)`) are non-empty in `Info.plist` (`Config/App.plist`, `Config/Widget.plist`) and match the signed `com.apple.security.application-groups` entitlement (`com.anykey.MacPulse.shared` or `<TeamID>.com.anykey.MacPulse.shared`):

- **Default builds (`PULSE_ENABLE_WIDGETS=NO`):** `MacPulse.app` omits `PulseWidget.appex`, `com.apple.security.application-groups`, and `embedded.provisionprofile` (`PulseTeam` and `PulseGroup` expand to `""`; `PulseWidget` compiles against `Config/WidgetSandbox.entitlements`), allowing Personal Team (`Apple Development`) and ad-hoc builds to run across Macs without restricted entitlements while `SharedGroup.url` and `SharedGroup.defaults` return `nil`.
- **Widget-enabled builds (`PULSE_ENABLE_WIDGETS=YES`):** Embeds `PulseWidget.appex` and signs both bundles with `Config/App.entitlements` and `Config/Widget.entitlements` (`<TeamID>.com.anykey.MacPulse.shared` when `DEVELOPMENT_TEAM` is set, or `com.anykey.MacPulse.shared` in ad-hoc verification builds). When `PulseWidget` renders a gallery preview without a live container file (`placeholder` or `context.isPreview`), it falls back to `WidgetSnapshot.preview(at:)`.

When active, `WidgetPublisher` atomically writes `<Container>/pulse-v1.json` (`WidgetSnapshot`, `Sources/PulseCore/WidgetSnapshot.swift`) and mirrors the language code to `SharedGroup.defaults` key `"language"`.

### `WidgetSnapshot` validation (`WidgetSnapshot.load`)

- **Size & version:** File size must be **`<= 262_144` bytes (`256 KiB`)** (`SnapshotError.invalid` on overflow). Header `schema` must equal **`1`** (any other version throws `SnapshotError.upgrade`, prompting `"Update Mac Pulse"` in the widget).
- **Structural checks:** `interval > 0`; `agents.count <= Provider.allCases.count` with unique provider IDs; every `group.count <= 64`; non-nil `data.value` requires a non-nil `data.measured`; every `QuotaWindow` is re-validated through `QuotaWindow.init`.
- **Timeline expiry schedule (`dates(after:)`):** Computes future WidgetKit refresh points from `mac` readings (`measured + 30 min`), Claude readings (`measured + 24 h`), polled agent readings (`measured + 2 * interval`), and all quota `reset` timestamps.

## URL scheme & notification routes

`Config/App.plist` registers the `macpulse` URL scheme, parsed by `AppRoute` (`Sources/PulseCore/AppRoute.swift`):

| Route case | External URL (`widgetURL`) | Notification `userInfo["route"]` | Destination |
| --- | --- | --- | --- |
| `.summary` | `macpulse://summary` | `"summary"` | Opens popover summary (or **Settings → General** if status item is hidden). |
| `.memory` | `macpulse://memory` | `"memory"` | Opens popover with RAM / pressure diagnostics expanded. |
| `.limits` | `macpulse://limits` | `"limits"` | Opens popover (or **Settings → Agents** if no agents are visible). |
| `.agent(Provider)` | *(maps `.url` to `macpulse://summary`)* | `"Codex"`, `"Antigravity"`, `"Claude Code"` | Opens popover with that provider expanded (or **Settings → Agents** if hidden). |

Unknown schemes or hosts are ignored (`AppRoute(url:) == nil`). In `PULSE_BENCHMARK` builds, `application(_:open:)` ignores incoming URLs.

## App `UserDefaults` & GitHub Releases API

### `UserDefaults` keys

| Suite | Key | Payload |
| --- | --- | --- |
| `UserDefaults.standard` (live) | `"prefs1"` | JSON-encoded `Preferences` (`Sources/PulseCore/Preferences.swift`; missing `"hotkey"` in older payloads migrates to `⌃⌥P`, while explicit `null` keeps the shortcut cleared). |
| `UserDefaults.standard` (live) | `"claude1"` | JSON-encoded `ClaudeCache` (`measured` + validated `[QuotaWindow]`, valid up to `24 h` while windows remain un-expired; cleared on sign-out or disconnect). |
| `UserDefaults.standard` (live) | `"active"` | JSON-encoded `AlertPolicy` (`Sources/PulseCore/AlertPolicy.swift`). |
| `UserDefaults.standard` (live) | `"release.https://api.github.com/repos/anykeyapps/mac-pulse/releases/latest"` | JSON-encoded `UpdatePolicy` (`release`, timestamps, `etag`). |
| Shared App Group suite | `"language"` | String (`"system"`, `"en"`, `"ru"`). |
| `MacPulse.demo.<UUID>` / `MacPulse.measure.<UUID>` | Ephemeral suites | Isolate `--demo`, `PULSE_BENCHMARK`, and `AppTests` from user settings. |

### GitHub Releases HTTP contract (`Updates` & `UpdatePolicy`)

- **Endpoint:** `GET https://api.github.com/repos/anykeyapps/mac-pulse/releases/latest`
- **Transport:** `URLSessionConfiguration.ephemeral` with `httpCookieStorage = nil`, `urlCredentialStorage = nil`, `urlCache = nil`, `10 s` timeout, and `NoRedirect` delegate (cancels all `3xx` redirects).
- **Request headers:** `Accept: application/vnd.github+json`, `User-Agent: MacPulse`, `If-None-Match: <etag>` (when cached). Zero telemetry, device info, or user preferences are sent.
- **Payload verification (`Release.parse`):** Rejects `draft` or `prerelease` entries; requires strict 3-part non-negative SemVer (`X.Y.Z` or `vX.Y.Z`); requires `html_url` to match `https://github.com/anykeyapps/mac-pulse/releases/tag/<tag>` exactly; marks DMG `available = true` only when an `"uploaded"` asset named `"MacPulse.dmg"` (`size > 0`) matches the canonical GitHub release download URL.
- **Status handling (`UpdatePolicy.apply`):** `200` valid → caches `release` + `etag`, next check `+24 h`; `304` with cached release → next check `+24 h` (`304` without cached release clears `etag` and retries once); `403`/`429` → respects `Retry-After` / `X-RateLimit-Reset` (fallback `+1 h`); `404` → `.unavailable` (`+1 h`); network/other errors → `.error` (`+1 h`).

## Sources

- `Shared/Group.swift`, `Config/App.plist`, `Config/Widget.plist`, `Config/App.entitlements`, `Config/Widget.entitlements`, `Config/WidgetSandbox.entitlements`
- `Sources/PulseCore/WidgetSnapshot.swift`, `Sources/PulseCore/AppRoute.swift`, `Sources/PulseCore/Preferences.swift`
- `Sources/PulseCore/UpdatePolicy.swift`, `App/Updates/Updates.swift`
