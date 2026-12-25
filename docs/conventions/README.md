# docs/conventions/

> **What you must do when writing or reviewing code and documentation:** one thin slice per topic.
> Architecture ("how?") lives in [`../architecture/`](../architecture/README.md). ADRs ("why?") live in [`../architecture/adrs/`](../architecture/adrs/README.md). Wire schemas live in [`../contracts/`](../contracts/README.md).

## How to read these pages

- **Enforced** rules are caught automatically by Swift 6.2 strict concurrency, unit tests, `scripts/verify.sh`, or `PULSE_BENCHMARK` assertions.
- **Observed** rules are load-bearing codebase patterns; follow them by default and deviate only with an explicit reason agreed with the owner.
- Every page ends with **Sources** so you can verify each rule directly in code. When a doc and the code disagree, **trust the code** and fix the doc in the same change.

## Index

| Page | When to read |
| --- | --- |
| [`documentation.md`](./documentation.md) | Creating, editing, splitting, or moving a page in `docs/` or an ADR; keeping section boundaries and the `250`-line limit. |
| [`code-and-targets.md`](./code-and-targets.md) | Placing code across `PulseCore`, `PulseSources`, `Shared`, `App`, `Widget`, and `ClaudeBridge`; Swift 6.2 concurrency; `AppEnvironment` DI; `.swift-format`; plists/entitlements. |
| [`performance.md`](./performance.md) | **Changing timers, polling, sensors, rendering, or subprocesses** — lightweight footprint rules and `scripts/measure.sh` benchmarking. |
| [`privacy-and-process-safety.md`](./privacy-and-process-safety.md) | Touching CLI discovery/execution, `ClaudeProfile`, file permissions, network requests, or system services. |
| [`ui-and-localization.md`](./ui-and-localization.md) | Editing menu bar drawing, popover/settings views, widgets, unit formatting (`kb`/`mb`/`gb`/`mb/s`), `0` vs `—`, `en`/`ru` localization, or VoiceOver. |
| [`testing-and-verification.md`](./testing-and-verification.md) | Writing Swift Testing or XCTest suites, synthetic fixtures, isolated `UserDefaults`, `--demo` checks, or running `scripts/verify.sh`. |

## Maintenance

Stale rules mislead agents and reviewers. Whenever a rule, threshold, or script changes, update its convention page in the same change.
