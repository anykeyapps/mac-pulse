# docs/

Granular by design — fetch only the page that answers your current question, not the whole tree.

| Path | Question it answers |
| --- | --- |
| [`architecture/`](./architecture/README.md) | **How is it built?** — target graph, runtime flows, and one page per mechanism: scheduler, sensors, agent monitoring, UI surfaces. |
| [`architecture/adrs/`](./architecture/adrs/README.md) | **Why is it that way?** — living Architecture Decision Records for choices with real alternatives. |
| [`contracts/`](./contracts/README.md) | **What crosses boundaries?** — CLI wire formats, Claude status-line FIFO IPC, widget snapshot schema, URL routes, `UserDefaults`, GitHub API. |
| [`conventions/`](./conventions/README.md) | **What must I do?** — operational rules (`Enforced` / `Observed`) for targets, performance, privacy, UI/i18n, testing, and docs. |
| [`commands.md`](./commands.md) | **Which command do I run?** — builds, launch flags, tests, verification gate, resource benchmarks, DMG packaging. |
| [`glossary.md`](./glossary.md) | **What does this term mean?** — non-obvious domain concepts and codebase symbols. |

Conventions answer *what to do*, ADRs answer *why*, architecture pages answer *how*, and contracts answer *the wire*. Rules for every page (`≤ 250` lines, one fact in one home, present tense): [`conventions/documentation.md`](./conventions/documentation.md). If a doc and the code disagree, **trust the code** and fix the doc in the same change.

## Assets and untracked areas

- **`docs/images/`** holds light and dark product screenshots embedded by [`../README.md`](../README.md).
- **`.agents/`** (and `.claude/`, `.codex/`) holds local agent skills and working task notes; it is excluded via `.gitignore`.
- **Bugs, feature requests, and deferred technical debt** live in **GitHub Issues**, not in `docs/`.

The canonical bootstrap for coding agents is [`../AGENTS.md`](../AGENTS.md).
