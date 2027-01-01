# DRY Review

Finds duplicated helpers, missed reuse and logic that belongs in a tested module, in
recently written code. Works with any language, with deeper guides for Elixir,
TypeScript/React and Rust.

## Install

Install this skill globally:

```bash
npx skills add agoodway/GoodSkills --skill dry-review -g
```

Install into the current project:

```bash
npx skills add agoodway/GoodSkills --skill dry-review
```

## Usage

```
/dry-review [BASE] [--fix] [focus path...]
```

- `/dry-review` reviews uncommitted work and reports
- `/dry-review main` reviews the whole branch
- `/dry-review --fix src/billing` also applies the safe changes, with tests

## Project conventions

Add a `.dry-review.md` at the repo root to tell reviewers where shared helpers live, which
rules to respect and which checks to run. See `references/project-conventions.md` for a
template. Without one, the skill works from `AGENTS.md`, `CLAUDE.md` and the repo's layout.

## Requirements

Git and Bash. Duplicate detectors such as `cargo-dry4rust`, ExDNA and jscpd are used when
the project already has them.
