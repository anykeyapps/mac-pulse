<p align="center">
  <img src="App/Assets.xcassets/AppIcon.appiconset/icon-128@2x.png" width="96" height="96" alt="Mac Pulse app icon">
</p>

<h1 align="center">Mac Pulse</h1>

<p align="center">
  <strong>System metrics and AI coding agent quotas in your Mac’s menu bar.</strong><br>
  Native monitor for Apple Silicon Macs running macOS 26 or later.
</p>

<p align="center">
  <a href="https://github.com/anykeyapps/mac-pulse/releases">Download DMG</a> ·
  <a href="https://macpulse.anykey.sh">Website</a> ·
  Made by <a href="https://anykey.sh">AnyKey</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/panel-light.png">
    <img alt="Mac Pulse popover panel showing 15-minute system sparklines and remaining quotas for Codex and Antigravity" src="docs/images/panel-light.png" width="384">
  </picture>
</p>

---

**Mac Pulse** keeps your Mac’s vital signs and remaining limits for **Codex**, **Antigravity**, and **Claude Code** one glance away—without cluttering your Dock or draining your battery. System monitoring works right out of the box, even if you don’t use any command-line AI tools.

## Highlights

- **Live system health** — Monitor RAM, memory pressure, swap, CPU load, and CPU temperature with 15-minute sparklines.
- **AI coding quotas in one place** — Track remaining 5-hour and weekly quotas alongside reset times across **Codex**, **Antigravity**, and **Claude Code**.
- **Tailored menu bar** — Reorder metrics, pick compact or wide layouts, display quotas as **Bars**, **Rings**, or **Percentages**, and auto-hide swap until it reaches 500 MiB.
- **Smart alerts & opt-in widgets** — Opt in to low-quota or high-memory notifications (desktop WidgetKit support is included in source for Apple Developer Program App Group builds).
- **Lightweight & battery-aware** — Driven by a single shared scheduler with an automatic **Save battery power** mode on MacBooks.
- **Private by design** — Uses your existing local CLI sessions and status events; never reads chat histories or token files, signs you in, or runs models.
- **Bilingual** — Built-in **English** and **Russian** interfaces (or follow your macOS language).

## Installation

1. Download the latest **`MacPulse.dmg`** from [GitHub Releases](https://github.com/anykeyapps/mac-pulse/releases).
2. Open the disk image and drag **MacPulse.app** into **Applications**.
3. Launch **Mac Pulse** — it appears directly in your menu bar with no Dock icon.

> [!NOTE]
> Initial community builds are signed without Apple Developer Program notarization. If macOS blocks the first launch, allow **Mac Pulse** under **System Settings → Privacy & Security → Open Anyway** (or run `xattr -dr com.apple.quarantine /Applications/MacPulse.app` in Terminal) and open it again.

> [!TIP]
> Left- or right-click the menu bar readings—or press **`⌃⌥P`** (customizable in **Settings → General**)—to open the live panel, then click the gear icon (or press **`⌘,`**) for **Settings**. If your menu bar is crowded and macOS hides the item, **`⌃⌥P`** still opens a floating panel, or you can open **Mac Pulse** again from Finder or Spotlight to bring **Settings** to the front.

**Requirements:** Apple Silicon Mac (`arm64`) running **macOS 26.0 or later**.

## Tour

### Menu bar & live panel

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/menu-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/menu-light.png">
    <img alt="Mac Pulse menu bar quota styles: Bars, Rings, and Percentages" src="docs/images/menu-light.png" width="460">
  </picture>
</p>

By default, the menu bar displays RAM, CPU, and Codex quotas (when available). Swap slides in automatically at **500 MiB** and hides again once usage drops below that threshold (respecting *Reduce Motion*).

Opening the panel shows 15 minutes of in-memory history. Click individual rows to expand deeper diagnostics (`0` is always a measured reading; `—` means a sensor or value is unavailable):

| Metric | What you see |
| --- | --- |
| **Memory** | Used and total RAM, paired with macOS memory pressure to show real system strain. |
| **Swap** | Active swap usage. Click to inspect allocated space, 5-minute change, and swap-out rate (values below display precision appear as `<0.1 gb` or `<0.1 mb/s`). |
| **CPU & temperature** | Busy time across all logical cores (`100%` means every core was busy throughout the interval) and the [highest CPU sensor reading](docs/architecture/system-and-thermal-sampling.md#cpu-temperature) on supported hardware. Click to view the macOS thermal state. |
| **Remaining quotas** | Percentage left for each window (`5h` and `Week`) plus reset times when provided. Failed refreshes keep the last known timestamp and offer quick retry actions. |

In **Settings → Menu Bar**, drag rows by their handle (or focus a handle and press `↑` / `↓`) to reorder items, toggle optional readings like CPU temperature or memory pressure, choose **Bars**, **Rings**, or **Percentages**, and pick which quota windows (`5h`, `Week`) appear per agent.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/preferences-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="docs/images/preferences-light.png">
    <img alt="Settings — Menu Bar customization with live preview, drag-to-reorder metrics, and quota display styles" src="docs/images/preferences-light.png" width="540">
  </picture>
</p>

### Connecting AI coding agents

Sign in to your CLI client in Terminal first, then open **Settings → Agents** and click **Find agents**. Mac Pulse checks `~/.local/bin`, common toolchain managers (`volta`, `bun`, `mise`, `asdf`, `npm-global`, `fnm`, `nvm`), `/opt/homebrew/bin`, and `/usr/local/bin`. Detected clients appear immediately and unlock once signed in, preserving your layout choices across sign-outs.

| Agent | How it connects | Notes |
| --- | --- | --- |
| **Codex** | Short-lived `codex app-server` session | Displays both windows when available, or the single returned window with period details in the tooltip and panel. |
| **Antigravity** | [`agy usage --json`](https://antigravity.google/docs/cli/commands/usage/) | Requires Antigravity **1.5.22+** with Google account sign-in (Gemini API keys do not report quota data; verify with `agy login --status` and `agy usage`). All model groups appear in the panel; choose which group powers the menu bar and widgets under **Model group** (Gemini by default). |
| **Claude Code** | Local `statusLine` bridge | Click **Connect Claude status line…** in **Settings → Agents** and confirm. Wraps `statusLine` in `~/.claude/settings.json` while keeping your original command’s input and output intact. |

You can toggle tracking per agent or enable **Only show quotas for running agents** to filter the menu bar, panel, and widgets down to active terminal sessions (note that clients started through custom wrappers may not be detected).

<details>
<summary><strong>Disconnecting Claude Code</strong></summary>

When connected, Mac Pulse saves your previous status line configuration in `~/.claude/mac-pulse/original.json` and forwards only the two quota windows and event timestamp locally.

To restore your original setting, click **Disconnect status line** in **Settings → Agents**, or run this command in Terminal (works even after removing Mac Pulse):

```sh
~/.claude/mac-pulse/bridge --disconnect
```

If another tool modified `statusLine` after setup, automatic restoration stops so your external edits aren’t overwritten.
</details>

### Widgets & notifications

| Summary widget | Quotas widget |
| :---: | :---: |
| <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/widget-summary-dark.png"><source media="(prefers-color-scheme: light)" srcset="docs/images/widget-summary-light.png"><img alt="Mac Pulse Summary medium widget" src="docs/images/widget-summary-light.png" width="340"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/widget-quotas-dark.png"><source media="(prefers-color-scheme: light)" srcset="docs/images/widget-quotas-light.png"><img alt="Mac Pulse Quotas medium widget" src="docs/images/widget-quotas-light.png" width="340"></picture> |

- **Notifications** — Off by default so Mac Pulse never interrupts you unexpectedly. Enable alerts in **Settings → Notifications** for critical memory pressure or exhausted quotas, with customizable early-warning thresholds (defaulting to **90% used** / **10% remaining**).
- **Widgets** *(requires paid Apple Developer Team App Group build, `PULSE_ENABLE_WIDGETS=YES`; omitted from default v1.0 DMG builds)* — Available in small and medium sizes with independent settings per widget:
  - **Summary** *(default)* combines key system metrics and remaining quotas.
  - **Quotas** shows ring gauges for one agent (small) or two agents (medium).
  - **Memory** highlights RAM occupancy, 5-minute swap change, swap-out rate, CPU, and temperature.
  - Widgets read a lightweight shared snapshot and never launch CLI processes themselves.

### Power, privacy & updates

- **Battery saving** — On Macs with a built-in battery, **Save battery power** automatically lowers background refresh rates while unplugged and restores your normal intervals on power.
- **Local footprint** — Mac Pulse stores only your preferences, active alert state, sanitized last Claude quota windows, update metadata, and a single widget snapshot. CLI tools may contact their own services when queried for usage.
- **Updates** — Checks [GitHub Releases](https://github.com/anykeyapps/mac-pulse/releases) once a day (or manually via the refresh button next to the version in **Settings → General**). When a new version is available, open **What’s new** to read the release notes or download `MacPulse.dmg` to install at your convenience.

---

## Building from source

Build on Apple Silicon with **Xcode 26 or later** and its bundled macOS SDK. The app runs on **macOS 26.0 or later**.

Build the Release app and preview the interactive demo with synthetic data:

```sh
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination 'platform=macOS' \
  -derivedDataPath .build/Xcode -configuration Release build
open .build/Xcode/Build/Products/Release/MacPulse.app --args --demo --panel
```

The demo uses temporary preferences (starting in Russian; switchable to English in **Settings → General**), makes no network requests, and leaves your CLI profiles, notification permissions, and Login Items untouched. Pass `--errors` to preview missing-sensor and failed-agent states. Quit the demo before launching the app normally for live readings.

> [!NOTE]
> Default builds (`PULSE_ENABLE_WIDGETS=NO`) omit `PulseWidget.appex` and App Group entitlements so Personal Team (`Apple Development`) and ad hoc builds run cleanly without restricted entitlements. Pass `PULSE_ENABLE_WIDGETS=YES` when building under an Apple Developer Program team to embed live desktop widgets.

### Verification, packaging & benchmarks

- **Test & verify:** Run `scripts/verify.sh` to build the Swift package, run Swift Testing and XCTest suites, and validate Release binaries, bundle metadata, entitlements, and local signatures across both widget-enabled and default build modes.
- **Build & sign a release DMG:** Install [uv](https://docs.astral.sh/uv/) and run `scripts/release.sh` (or `scripts/dmg.sh` to package an existing `.app` bundle). It renders 1× and 2× Finder backgrounds, packages the app via `uvx` and [dmgbuild](https://pypi.org/project/dmgbuild/), signs and verifies `.build/distribution/MacPulse.dmg`, and prints its SHA-256 checksum.
- **Sampling & benchmarks:** See [Scheduler and lifecycle](docs/architecture/scheduler-and-lifecycle.md), [System and thermal sampling](docs/architecture/system-and-thermal-sampling.md), and [Performance and lightweight footprint](docs/conventions/performance.md) for refresh policies, sensor methodology, and `scripts/measure.sh` resource benchmarks.

### Architecture

| Component | Responsibility |
| --- | --- |
| `App` | Menu bar renderer, `@Observable` domain monitors, injectable runtime environment, shared scheduler, and window router |
| `PulseCore` | Domain measurements, multi-group quota models, history series, policies, preferences, localization, typed routes, and menu layout |
| `PulseSources` | Mach, `sysctl`, IOKit / AppleSMC / power readers, and non-cooperative CLI integrations |
| `Widget` & `Shared` | WidgetKit timelines, configuration intents, shared app-group container, and SwiftUI views |
| `ClaudeBridge` | Short-lived helper that forwards Claude Code status line quota events locally |

Detailed subsystem pages, IPC contracts, and contributor conventions live in [`docs/`](docs/README.md).

## Credits

Made by [AnyKey](https://anykey.sh) · [macpulse.anykey.sh](https://macpulse.anykey.sh) · Released under the [MIT License](LICENSE).

Bundled agent marks: Codex uses the monochrome ChatGPT template icon (`chatgptTemplate` at 1× and 2×) from OpenAI’s macOS app; Antigravity comes from [Google’s press kit](https://antigravity.google/press/); Claude comes from [Simple Icons 16.0.0](https://github.com/simple-icons/simple-icons/blob/16.0.0/icons/claude.svg).
