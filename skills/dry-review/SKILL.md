---
name: dry-review
description: Duplicate code and missed-reuse review for any language, with deeper guides for Elixir, TypeScript/React and Rust. Runs parallel reviewers that (1) find new helper-style functions and check them against the helpers the repo already has, so duplicates get swapped for the existing one or promoted to a shared module, (2) find pure logic buried in UI components or handlers that belongs in a tested module, (3) check language idioms such as Elixir function heads and guards, and (4) triage duplicate detectors such as cargo-dry4rust. Use this whenever the user asks for a DRY pass, dedup review, "do we already have a helper for this", helper or util consolidation, moving logic out of components, or a code improvement review after a chunk of feature work lands. Also use it before committing a large branch, or for "clean this up".
---

# DRY Review

A parallel review runner that hunts for duplicated helpers and missed idioms in
recently written code, then either reports or applies the swaps. Feature work
reliably grows local helpers that already exist elsewhere in the repo, and a
reviewer reading a diff for correctness rarely stops to ask "do we already have
this?".

## Arguments

```text
/dry-review [BASE] [--fix] [focus path...]
```

- `BASE`: git ref to diff against. Default: `HEAD` (all uncommitted work). Pass
  `main` or a SHA to review a whole branch.
- `--fix`: apply the accepted changes after the report, with tests. Without it the
  skill only reports. The user usually wants the report first and says "apply"
  afterwards, so stay report-only unless the request says fix.
- focus paths: restrict to those files or folders.

## Sources of truth

Read these before dispatching reviewers, and give reviewers the same paths:

1. **Project conventions**: `.dry-review.md` at the repo root, if it exists. It says
   where shared helpers live, which rules a swap must respect and which checks to
   run. It wins over the guides below. Without it, take the same facts from
   `AGENTS.md`, `CLAUDE.md`, `CONTRIBUTING.md` and the repo's layout, and offer to
   write one at the end (see `references/project-conventions.md`).
2. **Language guide** for each language in the diff: `references/elixir.md`,
   `references/typescript.md`, `references/rust.md`, or `references/other-languages.md`
   for everything else.

## Phase 1: Scope the diff

`<skill>` is the folder that holds this file. From anywhere in the repo:

```bash
<skill>/scripts/changed-files.sh [BASE] [focus...]
<skill>/scripts/helper-inventory.sh <workspace>
```

The first prints a workspace, `<repo-root>/.superpowers/dry-review/<date>-<base>/`, and
writes one list per language (`elixir-files.txt`, `typescript-files.txt`,
`rust-files.txt`, ...) of source files added or modified, staged or not. Tests,
generated code, vendored code and build output are left out. If the repo does not
ignore `.superpowers/`, tell the user; do not edit `.gitignore` unasked.

The second writes `<language>-inventory.txt` for the languages in the diff: every
public function in the repo with its `file:line`. Reviewers grep it instead of
guessing what exists. Run it every time, because documents drift and the inventory
does not. For a language it does not know, it says so; build the list with grep.

Pass file paths between agents, not pasted text, so the controller's context stays small.

## Phase 2: Tool baseline

Run what the project already has, before the reviewers start, and save the output to
the workspace as `<tool>-before.txt`:

- the formatter in check mode and the linter
- a duplicate detector if one is set up: cargo-dry4rust, ExDNA, jscpd, PMD CPD

Use the commands from the project conventions, the task runner or CI. Copy findings in
changed files to `<workspace>/known-findings.md` so reviewers do not repeat them. Do
not install a tool, or add a config or baseline, as part of a review. If nothing is
set up, say so in one line.

## Phase 3: Parallel lanes

Dispatch every applicable lane in one message so they run at the same time; where the
runtime has no subagents, work through them in order. One reviewer per lane and
language. Use a strong model for large or subtle diffs and a mid-size one for a list
under ten files. If the user's instructions name models, follow those.

Every lane gets the workspace path, its file list, the inventory, the language guide,
the project conventions, `known-findings.md` and a report path
`<workspace>/<language>-<lane>-report.md`. It returns only "written, N findings" and
any blocker. Lanes never edit code.

Findings use this shape:

````markdown
### <short title>
- Where: `path/to/file:123`
- Category: duplicate | promote | extract | idiom | intentional
- Existing: `module.function` with its path (or "none, propose new home: <module>")
- Confidence: high | medium | low
- Behavior risk: none | <one line on what could differ>
- Suggested change:
  ```
  <before>
  ```
  ```
  <after>
  ```
````

Confidence and risk matter because a swap that looks identical can differ on null
handling, unicode, rounding, error type or return shape. Only `high` confidence with
risk `none` is applied under `--fix`; the rest stay recommendations.

### Lane A: Helper dedup (every language)

1. Read every changed file in full, not just the hunks; the duplicate is usually in
   the part the diff did not touch. List each new or changed helper-shaped function:
   it formats, parses, validates, normalizes, coerces, compares, groups, builds ids,
   walks collections or does date math. Ignore domain orchestration.
2. For each, grep the inventory by intent, not only by name, and read the candidates.
   Check the standard library and the project's existing dependencies too.
3. A match exists: `duplicate`. Show the swap and state any behavior gap.
4. No match, but the function is generic or two features need it: `promote`. Name the
   narrowest home that every caller can already depend on, and show the call sites.
5. Flag two changed files that do the same thing as each other; a branch can duplicate
   itself.
6. Triage each duplicate detector group that touches a changed file. Same shape is a
   lead, not a verdict: `duplicate`, `promote`, or `intentional` with the reason.
7. Truly caller-specific code gets no finding. Silence is the right output for good code.

### Lane B: Pure logic extraction (UI and handler code)

For components, views, controllers, handlers and command entry points. Find logic that
does not need the framework: state transitions, derived values, sort and filter
pipelines, label composition, validation, payload building.

- Category `extract`. Propose the module, following the project's naming, and show the
  function signature and the call site afterwards.
- Name the test file and two or three cases that become cheap to test.
- Leave markup, event wiring and effect plumbing in place. The point is testability,
  not ceremony: a three-line conditional stays put.

### Lane C: Idioms (languages whose guide has an "Idioms" section)

Check each changed file against that section, category `idiom`. Never propose a stricter
form that fails on input the current code handles; report that as behavior risk.

## Phase 4: Synthesize

Read every report. Merge findings that hit the same function, open the cited code for
anything you will recommend strongly, drop what is below medium confidence unless the
user asked for everything, and group by file. Write `<workspace>/summary.md` and print:

```text
=== DRY REVIEW: <base>..working tree ===
Files: <N per language> | Lanes: <those that ran>

DUPLICATES (swap for an existing helper)
- path:line  local_fn -> shared.module.fn   [high, no risk]

PROMOTE (shared by nature, move to a shared module)
- path:line  fn -> proposed.module   [medium]

EXTRACT (pure logic into a tested module)
- path:line  <what> -> <module> + <test file>

IDIOMS
- path:line  <before> -> <after>   [high, no risk]

KEPT ON PURPOSE
- path:line  <reason>

Counts: N duplicates, N promotes, N extracts, N idioms
```

Say in one line when a lane found nothing, and name any lane or tool that did not run.

## Phase 5: Fix (only with `--fix` or when the user says apply)

1. Duplicates and idioms rated high with no risk.
2. Promotes: move the definition, document it the way its neighbors are, update every
   call site, delete the copies.
3. Extracts: write the test first, then move the logic.

After each language's batch run the narrowest checks that cover it: formatter, linter,
type check or compile, the affected tests. Rerun the Phase 2 tools into
`<tool>-after.txt` and compare, since a swap can leave an unused import behind. Code
behind a platform or feature flag is not checked by a default build; build that variant
or say that it was not checked. Report passes and failures plainly.

## Rules

- No new helper is proposed without grepping the inventory first.
- Every finding has `file:line`, a before and after, and a behavior-risk line.
- Similar code that changes for different reasons is not duplication. Repeated safety
  checks, locking and transaction handling stay unless the merged version is plainly
  equivalent on every path.
- Never re-record a duplicate baseline, or add an ignore entry, just to pass a check.
- Report-only by default. Never commit, stage or stash; leave the work in the tree.
- Skip style issues that belong to other reviews unless a swap caused them.
