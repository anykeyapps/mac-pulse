# Documentation rules

> **How `docs/` and `AGENTS.md` are structured and maintained:** which page answers which question, and the invariants every page keeps.
> Read this page before adding, editing, splitting, or moving any markdown file in `docs/` or an ADR.

## Which page answers which question

Place every fact by the question it answers. One page answers one kind of question:

| The reader asks | Where the text belongs | Changes when |
| --- | --- | --- |
| Why is it this way and not another? May I change it? | An ADR in [`../architecture/adrs/`](../architecture/adrs/README.md) *(discuss with owner first)* | The architectural decision changes |
| How is it built? Where does a mechanism live? Which values? | A page in [`../architecture/`](../architecture/README.md) | The implementation changes |
| What crosses process, file, App Group, URL, or HTTP boundaries? | A page in [`../contracts/`](../contracts/README.md) | A wire format, schema, or security cap changes |
| What must I do when writing code, tests, UI, or docs? | A page in [`./`](./README.md) (`docs/conventions/`) | A rule, script gate, or codebase convention changes |
| Which command or flag do I run? | [`../commands.md`](../commands.md) | A script, target, or CLI argument changes |
| What does an unfamiliar project term or symbol mean? | [`../glossary.md`](../glossary.md) | A project-specific concept or type is added/renamed |

### What does NOT belong in `docs/`

- **Bugs, known defects, deferred technical debt, and feature ideas** → open or update a **GitHub Issue** (never store tech-debt logs inside `docs/`).
- **How the code arrived at its current shape** → `git log`.
- **Per-task scratchpads, brainstorms, and review logs** → `.agents/tasks/` (gitignored).

## Page rules

- **All committed documentation is in English.** Keep `AGENTS.md`, `README.md`, and every page under `docs/` in clear, concise English.
- **One fact, one home.** Search before writing: `git grep -n "<symbol or phrase>" -- docs AGENTS.md`. If another page already states the fact, link to it instead of repeating it. Duplicated facts drift out of sync.
- **250 lines maximum** per file (`wc -l <file> <= 250`), ADRs and index pages included. Target `70–170` lines for atomic context loading. Split an overgrown page by sub-question rather than exempting it.
- **Open with a 2–3 line scope blockquote** stating what the page answers and linking to neighboring pages so an agent or human can confirm relevance immediately.
- **Present tense only.** Describe the system as it works today. Avoid "formerly", "used to", "since v1.x", task IDs, PR numbers, or historical dates in body text.
- **Every page is reachable.** Register new pages with a `When` trigger in [`AGENTS.md`](../../AGENTS.md) or in the index `README.md` of their folder (for example, [`../architecture/adrs/README.md`](../architecture/adrs/README.md) for individual ADRs).
- **Real paths and `Sources:`.** Every backticked repo path must exist. Prefer folder paths (`App/Monitoring/`) when citing an area so single-file renames do not break docs, and list concrete `Sources:` at the bottom of each page.
- **The code wins.** Update affected docs in the same change as code edits.

## Living ADRs

- **Discuss before creating.** Propose candidate ADRs to the owner first; never silently invent ADRs.
- **Always current.** Rewrite an ADR in place when its decision evolves (no "Amended on …" sections). If a new decision replaces an old one, delete the replaced ADR in the same change and never reuse its four-digit number.
- Template and index: [`../architecture/adrs/README.md`](../architecture/adrs/README.md).

## Moving, splitting, or deleting a page

1. Search the **entire** repository for inbound references (`git grep -n "<filename>"` — check `AGENTS.md`, `README.md`, `docs/`, `Sources/`, `App/`, `scripts/`, and `.agents/skills/`).
2. Update every link and `#anchor` in the same change.
3. Update the router rows in `AGENTS.md` and the section `README.md`.

## Checklist before finishing a doc change

- [ ] `wc -l` is `250` or less on every touched markdown file in `docs/` and `AGENTS.md`.
- [ ] Every relative markdown link and backticked path resolves on disk.
- [ ] No table or rule is duplicated across two pages.
- [ ] Every page has a trigger row in `AGENTS.md` or in its folder's `README.md` index.
- [ ] Text uses present tense in English with no changelog residue.

## Sources

- `AGENTS.md`, `docs/README.md`, `docs/architecture/adrs/README.md`
- `.agents/skills/docs-writing/SKILL.md`
