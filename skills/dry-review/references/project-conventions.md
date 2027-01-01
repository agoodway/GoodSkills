# Project conventions file

`.dry-review.md` at the repo root holds what only this project can know. Keep it short:
facts a reviewer needs and cannot read off the code. Write it only when the user agrees.

```markdown
# DRY review conventions

## Where shared code lives

| Path             | Holds                               |
|------------------|-------------------------------------|
| `lib/helpers/`   | strings, parsing, dates             |
| `web/src/utils/` | formatting, comparison, type guards |

## Placement rules

- Used by one feature: that feature's `utils/` folder.
- Used by several: `web/src/utils/`, with a test beside it.

## Rules a swap must respect

- Ids come first in argument lists.

## Checks

- Format and lint: `just check`
- Duplicates: `cargo dry4rust check` in `services/core`
- Tests for one file: `pnpm vitest run <file>`

## Known and accepted

- `legacy/` is being replaced; do not report it.
```

Every section is optional. Point at existing docs instead of copying them, and remove
entries that no longer match the repo.
