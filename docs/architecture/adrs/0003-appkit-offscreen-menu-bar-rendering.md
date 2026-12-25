# ADR-0003: AppKit `NSStatusItem` and offscreen `MenuDrawing` instead of SwiftUI `MenuBarExtra`

- **Status:** accepted
- **Tier:** Core
- **Date:** 2026-12-24

## Context

The menu bar reading is Mac Pulse's primary always-visible surface: it combines multiple system metrics and two-row or inline quota gauges (`Bars`, `Rings`, `Percentages`) with fixed digit reserves, `65%` normal / `100%` alert icon contrast, selective warning/critical color tinting on individual groups while keeping sibling groups monochrome, truncation under a width cap, and a smooth slide-in/out transition when swap crosses `500 MiB`.

SwiftUI's `MenuBarExtra` offers a declarative label API, but in practice imposes severe limitations for dense status items:
- A status item exposes a single `isTemplate` mode on its image; `MenuBarExtra` label views frequently rasterize unpredictably across light/dark wallpapers, vibrancy transitions, and mixed template + colored subviews.
- Variable-width text updates without exact pixel-snapped reserves cause neighboring macOS menu bar icons to jitter horizontally every `2–5 s`.
- Animating width changes (swap appearing/disappearing) or detecting whether macOS hid the status item behind the notch / crowded menu bar (`statusItem.isVisible` and `button.window != nil`) requires direct AppKit `NSStatusItem` and `NSPopover` control.

## Decision

Manage the status bar item directly in AppKit (`NSStatusBar.system.statusItem(withLength: variableLength)` in `Launch` + `WindowRouter` `NSPopover`) and render its contents offscreen into a `22 pt`-high `NSImage` via `MenuLayout` and `MenuDrawing`.

- Keep layout logic pure and testable in `PulseCore` (`MenuLayout.groups(...)` → `[MenuGroup]`, including VoiceOver `speech` and `0.65` / `1.0` icon alpha).
- Skip bitmap regeneration in `Launch.render()` whenever `groups == previous && options == previousOptions`.
- Use `isTemplate = true` when no group has an active alert so macOS renders native menu bar vibrancy; switch to `isTemplate = false` (`cacheMode = .never`) only during active alerts and tint each group's mask in its own Core Graphics transparency layer (`.sourceIn`) for the active light/dark appearance.
- Reserve `"00%"` label widths with monospaced digits, snap coordinates to `backingScaleFactor`, truncate cleanly to `…` at `MenuOptions.width`, and drive `500 MiB` swap entry/exit through non-blocking `SwapAnimation` (respecting `accessibilityDisplayShouldReduceMotion`).

## Consequences

- **Zero jitter and crisp Retina alignment:** metric updates never shift neighboring menu bar icons, and pixel geometry is verified deterministically in `MenuGeometryTests` and `RenderTests` without needing a live GUI session.
- **Reliable fallback when crowded out:** checking `item.button?.window != nil && item.isVisible` lets `WindowRouter` present a top-right floating `NSPanel` for hotkeys and deep links (while app reopen opens **Settings → General**) instead of anchoring a popover to a detached button.
- **Trade-off:** menu bar layout changes are written with `MenuDrawing.Part` Core Graphics primitives rather than SwiftUI modifiers, while `Panel`, `SettingsView`, `AboutView`, and `WidgetFace` remain standard SwiftUI.

## References

- **Sources:** `App/Launch.swift`, `App/Menu/`, `App/WindowRouter.swift`, `Sources/PulseCore/MenuLayout.swift`, `AppTests/MenuGeometryTests.swift`, `AppTests/RenderTests.swift`
- **Related ADRs:** [ADR-0001](./0001-single-process-and-passive-widget-snapshot.md)
- **Related docs:** [`../ui-surfaces-and-routing.md`](../ui-surfaces-and-routing.md), [`../../conventions/ui-and-localization.md`](../../conventions/ui-and-localization.md), [`../../conventions/performance.md`](../../conventions/performance.md)
