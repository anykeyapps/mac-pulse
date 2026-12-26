# UI surfaces and routing

> **How readings reach the menu bar, popover, Settings/About windows, WidgetKit, notifications, and update banners:** `Launch`, `MenuDrawing`, `WindowRouter`, `WidgetPublisher`, `AlertCoordinator`, and `Updates`.
> Visual formatting, contrast, and localization rules live in [`../conventions/ui-and-localization.md`](../conventions/ui-and-localization.md).

## Menu bar rendering (`Launch`, `MenuLayout`, `MenuDrawing`)

Mac Pulse uses a native AppKit `NSStatusItem` (`variableLength`) rather than SwiftUI's `MenuBarExtra` ([ADR-0003](./adrs/0003-appkit-offscreen-menu-bar-rendering.md)):

1. **Pure projection (`MenuLayout.groups`)** — Converts `SystemSnapshot`, visible `[AgentReading]`, `Preferences`, `RefreshPolicy`, and `accessibilityDisplayShouldIncreaseContrast` into an `[MenuGroup]` array (`Sources/PulseCore/MenuLayout.swift`).
   - System values older than `2 * policy.system` (`2 * policy.sensor` for temperature) render as `—`.
   - Swap auto-hides below `500 MiB` (`PulseConstants.swapThresholdBytes`); on a failed sample it preserves its previous visibility slot while rendering `— gb`.
   - Unavailable or unauthenticated agents occupy zero width.
2. **Change-gated drawing (`Launch.render`)** — Redraws only when `groups != previous || options != previousOptions`, or on screen backing-scale / accessibility contrast notifications. Updates both `button.toolTip` and `button.setAccessibilityLabel` with newline-joined spoken strings.
3. **Offscreen bitmap & per-group tinting (`MenuDrawing`)** — Draws into a `22 pt`-high `NSImage` snapped to the display's `backingScaleFactor` (`App/Menu/MenuDrawing.swift`):
   - When no group has an active `Alert`, `img.isTemplate = true` so macOS handles light/dark menu bar vibrancy natively.
   - When any group has `.warning` or `.critical`, `img.isTemplate = false` (`cacheMode = .never`) and each segment is composited in its own transparency layer (`.sourceIn`) with appearance-aware sRGB amber/red for alerted groups and white/black for normal groups.
   - Exceeding `options.width` (`420 pt` default) drops trailing groups and appends `…` (falling back to a single `waveform.path.ecg` mark at extreme widths).
4. **Swap slide animation (`SwapAnimation`)** — When `.swap` is the sole added or removed group and `accessibilityDisplayShouldReduceMotion` is off, a non-blocking `0.22 s` (`60 fps`, `.easeInOut`) `NSAnimation` interpolates slot widths and clip alpha.

## Windows, popover, shortcuts, and deep-link routing (`WindowRouter`, `GlobalHotkeyCenter` & `AppRoute`)

`Launch` configures `NSStatusBarButton` to toggle the panel on both `.leftMouseUp` and `.rightMouseUp`, installs `NSApp.mainMenu` shortcuts (`⌘,` Settings, `⌘R` Refresh Quotas, `⌘W` Close, `⌘Q` Quit), and registers the global panel shortcut (`⌃⌥P` by default; customizable or clearable in **Settings → General**) via Carbon `RegisterEventHotKey` in `GlobalHotkeyCenter` (`App/Hotkeys/GlobalHotkeyCenter.swift`) with zero TCC permissions or polling timers. Note that macOS `WindowServer` suppresses Carbon `RegisterEventHotKey` for synthetic `CGEventPost` input from non-privileged remote sessions such as macOS Screen Sharing (`ScreensharingAgent`).

`WindowRouter` (`App/WindowRouter.swift`) owns the AppKit surfaces hosting SwiftUI views and attaches a scoped local `.keyDown` monitor only while at least one surface is visible (paused during `HotkeyRecorderRow` capture) to route non-Latin keyboard equivalents (`⌘,`, `⌘R`, `⌘W`, `⌘Q`) and in-app fallback toggling for the configured panel shortcut:
- **`popover` (`NSPopover`, `.transient`) & `floatingPanel` (`NSPanel`)** — Host `Panel` (`App/Panel/Panel.swift`) with `sizingOptions = [.preferredContentSize]`. When `NSStatusItem` is visible, `Panel` anchors to the status bar button; when crowded out by macOS (`!isStatusVisible` or detached `button.window`), `showPanel` presents a transient top-right floating `NSPanel` that dismisses on `Esc`, `⌘W`, or focus loss. Opening calls `Coordinator.panel(true)` (switching sampling to `prefs.opened`); closing clears `contentViewController` and calls `Coordinator.panel(false)`.
- **`settingsWindow` (`NSWindow`, `780 × 670`)** — Hosts `SettingsView` (`General`, `Menu Bar`, `Agents`, `Notifications`). Re-invoking `showSettings(_:focusUpdate:)` updates `@Observable SettingsNavigation` in place without recreating `NSHostingController` or resetting window size.
- **`aboutWindow` (`NSWindow`)** — Hosts `AboutView` (`App/Settings/About.swift`), updating its localized window title on open.

`AppRoute` (`Sources/PulseCore/AppRoute.swift`) unifies widget taps (`macpulse://summary|memory|limits`) and notification clicks (`userInfo["route"]`, including per-provider `.agent(Provider)`):
- If `.agent(provider)` targets a hidden/missing provider or `.limits` fires with no visible agents, `WindowRouter` opens **Settings → Agents**.
- Reopening the app from Finder or Spotlight (`applicationShouldHandleReopen`) opens **Settings → General**.
- Otherwise `PanelNavigation` expands the requested diagnostic section (`.ram` details or the specific `Provider` row) inside the popover or floating panel.

## Reordering menu bar metrics

In **Settings → Menu Bar**, `MenuSettings` uses `reorderable()` and `reorderContainer` when built with the macOS 27 or later SDK and running on macOS 27 or later. `MacPulse.xcodeproj` defines `MACOS26_SDK` for `macosx26*` SDKs so the compiler omits the macOS 27 declarations before the runtime availability check.

Builds with the macOS 26 SDK use local drag and drop on every supported Mac. Builds with the macOS 27 SDK use the same path on macOS 26. A line marks active insertion points that change the order, including above or below an expanded agent row, while hovering over the row's current slot or cancelling leaves the order unchanged.

Both paths, the arrow keys, and VoiceOver actions use `MenuOptions.move`. It reorders visible rows while preserving the positions of uninstalled agents. Signed-out agents appear in Settings but cannot be dragged.

## Widget publication & timelines (`WidgetPublisher` & `PulseWidget`)

- `WidgetPublisher` (`App/WidgetPublisher.swift`) serializes `WidgetSnapshot` atomically to `SharedGroup.url` (`pulse-v1.json`) on a `.utility` queue and syncs `prefs.language` into `SharedGroup.defaults`.
- Live publications coalesce `WidgetCenter.shared.reloadTimelines(ofKind: "MacPulse")` behind a `1 s` debounce task; app termination (`stopped: true`) writes synchronously and reloads immediately.
- `PulseWidget` (`Widget/PulseWidget.swift`) reads `pulse-v1.json` passively ([ADR-0001](./adrs/0001-single-process-and-passive-widget-snapshot.md)), builds timeline entries at `snapshot.dates(after:)` (staleness transitions and quota `reset` timestamps) with `.after(now + 30 min)` policy, and renders `WidgetFace` (`Shared/WidgetFace.swift`) in `Summary`, `Quotas` (`limits`), or `Memory` mode for `.systemSmall` and `.systemMedium`.

## Alerts & release checks (`AlertCoordinator` & `Updates`)

- **Alerts** — `AlertCoordinator` (`App/Monitoring/AlertCoordinator.swift`) persists deduplication state (`AlertPolicy`) under `UserDefaults` key `"active"` so warnings and critical alerts fire once per episode (and reset automatically when a quota window's `reset` timestamp rolls over). Notifications are off by default; permission is requested only when the user enables an alert toggle.
- **Updates** — `Updates` (`App/Updates/Updates.swift`) drives `UpdatePolicy` against GitHub's latest release endpoint on a 24-hour cadence (or manual button click in **Settings → General**), surfacing a bottom banner in `Panel` that deep-links to `UpdateBanner` in **Settings → General** without auto-downloading or auto-installing binaries ([ADR-0006](./adrs/0006-ephemeral-github-release-checks-and-manual-dmg.md)).

## Sources

- `App/Launch.swift`, `App/WindowRouter.swift`, `App/Hotkeys/GlobalHotkeyCenter.swift`, `App/WidgetPublisher.swift`, `App/Notifications.swift`
- `App/Menu/`, `App/Panel/`, `App/Settings/`, `App/Updates/`, `App/Monitoring/AlertCoordinator.swift`
- `Shared/WidgetFace.swift`, `Widget/PulseWidget.swift`
- `Sources/PulseCore/MenuLayout.swift`, `Sources/PulseCore/Preferences.swift`, `Sources/PulseCore/AppRoute.swift`, `Sources/PulseCore/AlertPolicy.swift`
