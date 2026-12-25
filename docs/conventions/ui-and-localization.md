# UI, formatting, and localization

> **Visual, numeric, accessibility, and bilingual (`en` / `ru`) rules across the menu bar, popover, Settings, and widgets.**
> Rendering pipeline and window routing live in [`../architecture/ui-surfaces-and-routing.md`](../architecture/ui-surfaces-and-routing.md).

## Enforced

- **Menu bar geometry & contrast (`MenuGeometryTests`, `PresentationTests`, `RenderTests`):**
  - Status-bar icons draw at **`65%` alpha** (`0.65`) normally, and **`100%` alpha** (`1.0`) when that group has an active `.warning` / `.critical` alert or when macOS **Increase Contrast** (`accessibilityDisplayShouldIncreaseContrast`) is enabled (`MenuLayout.alpha`). Numbers, units, bars, and rings keep full contrast.
  - Monospaced digit fonts prevent horizontal jitter as readings change (`"00%"` width reserves on CPU and percentage quota labels).
  - Inter-group spacing is `10 pt` (`MenuDrawing.spacing`); icon-to-value gap is `3 pt` for system metrics and `4 pt` for agent providers. Hidden or unauthenticated groups leave zero placeholder gap.
  - Swap enters the menu bar at **`>= 500 MiB`** (`PulseConstants.swapThresholdBytes`) and animates via `SwapAnimation` (`0.22 s`) only when `accessibilityDisplayShouldReduceMotion` is false.
- **Units & missing-value semantics (`ModelTests`, `PresentationTests`):**
  - Storage and rate units are always **lowercase Latin** across all languages: `kb`, `mb`, `gb`, `tb`, and `mb/s` (`Sources/PulseCore/Language.swift`). Never localize unit abbreviations into Cyrillic (`ГБ`, `МБ/с`) or uppercase (`GB`).
  - `0` always means a measured zero (`0%` quota left, `0.0 gb` swap). `—` means missing, unavailable, or stale data (`— °C`, `—%`, `—/24 gb`). Never substitute `0` for an unavailable sensor or missing quota window.
  - Non-zero positive values below display precision render with floor prefixes (`<0.1 gb`, `<0.1 mb/s`, `<1%`) so real activity never looks idle.

## Observed

- **Remaining vs used quotas:**
  - All visual gauges, rings, bars, and percentages in the menu bar, popover, and widgets show **remaining** capacity (`QuotaWindow.remaining`). Only early-warning threshold sliders in **Settings → Notifications** and alert messages express **used** share (default `90%` used = `10%` remaining).
- **Single-window quota display:**
  - When a provider returns only one quota window, omit the second bar/ring/slash, center vertically, and prefix the window period (`5 h`, `7 d`, or custom label) everywhere except Codex's compact menu-bar item (`if p != .codex { value = period(windows, l) }` in `MenuLayout`).
- **Bilingual interface (`Language` & `Shared/Localizable.xcstrings`):**
  - Supported choices are `"system"` (default), `"en"`, and `"ru"`. `"system"` inspects **only the primary preferred macOS language** (`preferred.first`, matching regional variants such as `ru-KZ` → `"ru"` and falling back to `"en"` even if Russian appears second in macOS preferences).
  - User-facing strings pass through `Language` (`c.l("English key")`), backed by `Shared/Localizable.xcstrings`. Every new UI string must include both English (key) and Russian translations in `Localizable.xcstrings`.
  - Numbers, dates, and reset times format with `Language.locale` / `Display` (`grouping(.never)`, `0...1` fraction digits) while keeping product names (`Mac Pulse`, `Codex`, `Antigravity`, `Claude Code`), model group names, and `kb`/`mb`/`gb`/`tb`/`mb/s` invariant.
- **Accessibility & VoiceOver:**
  - Route spoken metric strings through `Display.spoken(_:_:)` so `"—"` and `"— °C"` announce as `"Unknown"` / `"Нет данных"` and unit abbreviations expand (`"gigabytes"`, `"megabytes per second"`, `"degrees Celsius"`).
  - Maintain keyboard reordering (`↑` / `↓` on focused handles) alongside drag-and-drop in **Settings → Menu Bar**.
- **Hardware-adaptive Settings:**
  - On desktop Macs without an internal battery (`!power.builtIn`), hide battery charge rows and the **Save battery power** toggle in **Settings → General**.

## Sources

- `Sources/PulseCore/Language.swift`, `Sources/PulseCore/MenuLayout.swift`, `Sources/PulseCore/Models.swift`
- `Shared/Localizable.xcstrings`, `Shared/WidgetFace.swift`, `Shared/QuotaBar.swift`
- `App/Menu/MenuDrawing.swift`, `App/Panel/Panel.swift`, `App/Settings/`
- `AppTests/MenuGeometryTests.swift`, `AppTests/PresentationTests.swift`, `AppTests/RenderTests.swift`
