# Mac Pulse

Made by [AnyKey](https://macpulse.anykey.sh)

Mac Pulse is a native menu bar monitor for Apple silicon Macs running macOS 27 or later. It shows memory use, swap, CPU activity and remaining quotas for Codex, Antigravity and Claude Code. System monitoring works without any of the command-line clients.

## Getting started

If you have a disk image, open `MacPulse.dmg`, drag **MacPulse.app** to **Applications** and launch it. Mac Pulse appears in the menu bar and has no Dock icon.

Click the menu bar readings to open the panel. Click a metric for details, the gear for settings or the power button to quit. If the menu bar item is hidden, open Mac Pulse again in Finder to bring up settings.

In **Settings → General**, choose English, Russian or the system language, enable **Open at login** and adjust refresh intervals. On Macs with a built-in battery, **Save battery power** reduces sampling frequency while unplugged.

Choose **About Mac Pulse** at the bottom of the settings sidebar to see the installed version, visit [AnyKey](https://anykey.sh) or read the release notes.

## Reading the panel

The panel keeps 15 minutes of history in memory. A dash means a reading is unavailable. Zero is a measured value.

| Metric | What it shows |
| --- | --- |
| Memory | Used and total RAM. Memory pressure shows how much strain the system is under. |
| Swap | Used swap, including zero. Expand the row for allocated space, the change over five minutes and the swap-out rate. Values below the display precision appear as `<0.1 gb` or `<0.1 mb/s`. |
| CPU | The share of time all logical cores spent working between samples. A reading of 100% means all cores were busy throughout the interval. |
| CPU temperature | The [highest available CPU sensor reading](docs/performance.md#cpu-temperature) on supported hardware. Expand CPU to see the system thermal state. An unavailable sensor shows `— °C`. |
| Remaining quotas | How much of each quota is left, with reset times when the client supplies them. Expand a failed reading to see the last successful refresh and available actions. |

The default menu bar shows RAM, CPU and Codex quotas when available. Swap appears at 500 MiB (524,288,000 bytes) and disappears below that threshold. The transition respects Reduce Motion.

In **Settings → Menu Bar**, drag a row by its handle or focus the handle and press ↑ or ↓. Choose a width, enable additional metrics such as memory pressure, and display quotas as bars, rings or percentages. Expand an agent to select **5h** and **Week**. The shorter window appears above the weekly one. If Codex returns only one window, its period is available in the tooltip and panel.

## Connecting agents

Sign in with the client, then click **Find agents** in **Settings → Agents**. Mac Pulse looks for executables in `~/.local/bin`, `/opt/homebrew/bin` and `/usr/local/bin`. Detected clients appear in settings with their controls disabled until sign-in. Mac Pulse remembers your display choices across sign-outs.

- **Codex** uses a short-lived `codex app-server` session to read rate limits.
- **Antigravity** uses `agy usage --json`. The [usage command](https://antigravity.google/docs/cli/commands/usage/) requires version 1.5.22 or later and Google account sign-in. Gemini API keys do not provide this data. To check the figures in Terminal, run `agy login --status` and `agy usage`.
- **Claude Code** sends quota updates through an optional local status line integration. To enable it, choose **Connect Claude status line…** in **Agents** and confirm the change.

The panel shows every Antigravity model group returned by the client. The menu bar and widgets use the group selected under **Agents → Model group**, with Gemini as the default when available. Switching groups reuses the latest response. Enable Antigravity under **Menu Bar** to show it alongside Codex.

You can turn off tracking for individual agents. **Only show quotas for running agents** filters the menu bar, panel and widgets. It is off by default. Session detection relies on terminal processes and may miss clients launched through wrappers.

### Disconnecting Claude Code

With your permission, Mac Pulse wraps the `statusLine` command in `~/.claude/settings.json` and saves the previous handler in `~/.claude/mac-pulse/original.json`. The existing command keeps its input and output. The bridge forwards only the two quota windows and the event time to Mac Pulse.

Choose **Disconnect status line** in **Agents** or run the following command, even after removing the app.

```sh
~/.claude/mac-pulse/bridge --disconnect
```

If another tool has changed the handler, automatic restoration stops to protect those edits.

## Notifications and widgets

Memory and quota notifications are off by default. Both warning thresholds start at 90% used, which leaves 10% remaining for a quota. In **Settings → Notifications**, request permission or choose **Open System Settings** to change a previous denial. The app checks permission again when you return.

Small and medium widgets each have their own mode, metrics and agents. **Summary** is the default. **Quotas** fits one agent in a small widget and two in a medium widget. **Memory** focuses on system readings. Widgets read a shared snapshot and never launch clients. Live widget data requires the app and extension to be signed for the same App Group. Local builds without a development team leave the shared container disabled.

## Data and updates

Mac Pulse saves preferences, active alert state, update metadata and one shared widget snapshot. It uses the clients' sign-in and quota commands without reading chat histories or token files, signing you in or running a model. The clients may contact their own services.

Mac Pulse checks [GitHub Releases](https://github.com/anykeyapps/mac-pulse/releases) at startup when due and daily after a successful check. Click the refresh button next to the version in **General** to check manually. **What’s new** opens the release notes. The download button opens the matching `MacPulse.dmg` in your browser. Install updates manually.

If GitHub returns 404 and there is no newer cached release, the app shows **Up to date**. The tooltip explains that GitHub found no public release. The last successful check time stays unchanged. Network errors appear separately.

## Building from source

Use Xcode with the macOS 27 SDK. From the repository root, build the app and open a demo with sample data.

```sh
xcodebuild -project MacPulse.xcodeproj -scheme MacPulse -destination 'platform=macOS' \
  -derivedDataPath .build/Xcode -configuration Release build
open .build/Xcode/Build/Products/Release/MacPulse.app --args --demo --panel
```

The demo starts in Russian and uses temporary preferences. You can switch to English in **General**. It leaves CLI profiles, notification permissions and login items untouched and makes no network requests. Add `--errors` to simulate a missing sensor and a failed agent request. Quit the demo before opening the app without arguments for live readings.

Run `scripts/verify.sh` to build the Swift package, run Swift Testing and XCTest, and check the Release binaries, bundle metadata and local signatures. The default build uses ad hoc signing for local use.

To package the Release build, install [uv](https://docs.astral.sh/uv/) and run `scripts/dmg.sh`. The script renders the Finder background at 1× and 2× and uses `uvx` to run [dmgbuild](https://pypi.org/project/dmgbuild/). The first run downloads the packaging tools. It verifies the image and the app inside it before saving `.build/distribution/MacPulse.dmg`. It refuses to overwrite an existing image and does not notarize or publish it.

See [Performance and sampling](docs/performance.md) for measurement methods and benchmark commands.

| Component | Responsibility |
| --- | --- |
| `App` | One menu bar item, a shared scheduler, a serial request queue and on-demand panel and settings views |
| `PulseCore` | Measurements, quota windows, history, alerts, update policy and widget snapshot format |
| `PulseSources` | Mach, sysctl, IOKit and background CLI communication |
| `Widget` and `Shared` | Widget configuration, snapshot display, localization and shared views |
| `ClaudeBridge` | Short-lived helper for Claude Code status line events |

## Icon credits

The app and widget bundle the agent icons. Codex uses the monochrome ChatGPT mark from OpenAI's macOS app (`chatgptTemplate` at 1× and 2×). The Antigravity mark comes from [Google's press kit](https://antigravity.google/press/) and the Claude mark from [Simple Icons 16.0.0](https://github.com/simple-icons/simple-icons/blob/16.0.0/icons/claude.svg).
