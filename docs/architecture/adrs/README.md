# Architecture Decision Records

> **Why Mac Pulse is built the way it is:** self-contained rationales for architectural choices that had real alternatives.
> How mechanisms work lives in [`../`](./../README.md); rules to follow live in [`../../conventions/`](../../conventions/README.md); wire formats live in [`../../contracts/`](../../contracts/README.md).

## When to write an ADR (and discuss first)

An ADR records a choice that had a **credible alternative** a future contributor or agent might reach for again, where the reason cannot be inferred from reading the code alone.

- **Always discuss new ADRs with the project owner before adding them.** Do not invent or commit ADR files unilaterally during unrelated tasks.
- **Living records only:** an ADR's text is always true in the present tense. When a decision evolves, rewrite the ADR; when a new decision replaces an old one, delete the replaced ADR in the same change and never reuse its number. Git history preserves the timeline.

## Index — Core Decisions (Tier 1)

Architectural forks shaping multiple targets or process boundaries. Read before making structural changes in the covered area.

| ID | Title | Status | Date | Sources |
| --- | --- | --- | --- | --- |
| [ADR-0001](./0001-single-process-and-passive-widget-snapshot.md) | Single app process and passive App Group snapshot for WidgetKit | accepted | 2026-12-24 | `App/Coordinator.swift`, `App/WidgetPublisher.swift`, `Shared/Group.swift`, `Widget/PulseWidget.swift` |
| [ADR-0002](./0002-local-cli-and-statusline-bridge-without-credentials.md) | Official local CLIs and opt-in status-line bridge without reading credentials | accepted | 2026-12-24 | `Sources/PulseSources/Agents/`, `ClaudeBridge/`, `App/Monitoring/AgentMonitor.swift` |
| [ADR-0003](./0003-appkit-offscreen-menu-bar-rendering.md) | AppKit `NSStatusItem` and offscreen `MenuDrawing` instead of SwiftUI `MenuBarExtra` | accepted | 2026-12-24 | `App/Launch.swift`, `App/Menu/`, `App/WindowRouter.swift`, `Sources/PulseCore/MenuLayout.swift` |
| [ADR-0004](./0004-closure-based-app-environment.md) | Closure-based `AppEnvironment` for dependency injection | accepted | 2026-12-24 | `App/Environment/AppEnvironment.swift`, `App/Bootstrap/AppBootstrap.swift`, `App/Coordinator.swift` |

## Index — Pattern Notes (Tier 2)

Focused, load-bearing design choices within a single subsystem.

| ID | Title | Status | Date | Sources |
| --- | --- | --- | --- | --- |
| [ADR-0005](./0005-verified-applesmc-cpu-sensor-intersection.md) | Verified AppleSMC CPU sensor intersection across `iSMC` and `Stats` | accepted | 2026-12-24 | `Sources/PulseSources/ThermalSensors.swift`, `Tests/PulseSourcesTests/SystemMetricsTests.swift` |
| [ADR-0006](./0006-ephemeral-github-release-checks-and-manual-dmg.md) | Ephemeral no-redirect GitHub release checks and manual DMG install | accepted | 2026-12-24 | `Sources/PulseCore/UpdatePolicy.swift`, `App/Updates/`, `Tests/PulseCoreTests/UpdatePolicyTests.swift` |

## Status & tier legend

- **Status:** `accepted` (in force in current code) · `proposed` (agreed with owner, implementation in progress; states in present tense what already holds).
- **Tier:** `Core` (cross-target or system-boundary decision) · `Pattern` (subsystem-scoped mechanism choice).

## Template

```markdown
# ADR-NNNN: <short decision title>

- **Status:** proposed | accepted
- **Tier:** Core | Pattern
- **Date:** YYYY-MM-DD

## Context
What problem and constraints force a choice? What credible alternatives exist?

## Decision
What did we choose, stated in the present tense?

## Consequences
What trade-offs, invariants, and maintenance rules follow from this choice?

## References
- **Sources:** `Sources/...`, `App/...`
- **Related ADRs:** [ADR-XXXX](./XXXX-slug.md)
- **Related docs:** `docs/...`
```

## Authoring checklist

1. Confirm the decision with the owner first.
2. Assign the next unused four-digit number (`NNNN-kebab-slug.md`), flat in `docs/architecture/adrs/`.
3. Keep the file `≤ 250` lines, present tense, with folder-level `Sources:` where possible ([`documentation.md`](../../conventions/documentation.md)).
4. Add the ADR to the Tier 1 or Tier 2 table above and link it from the relevant subsystem page and [`AGENTS.md`](../../../AGENTS.md) if cross-cutting.
