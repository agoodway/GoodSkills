# TypeScript, JavaScript and React guide for dry-review

## Finding what exists

Look for `utils/`, `lib/`, `helpers/`, `shared/` and each feature's own `utils/` folder.
Check the platform (`Intl`, `URL`, `structuredClone`, `Object.groupBy`, subject to the
project's target) and libraries in `package.json` before promoting.

jscpd finds copied blocks when the project has it. ESLint, the type checker and the
formatter are baseline tools.

## Placement

- Used by several features: the shared utils folder, in the matching file.
- Used across one feature: that feature's `utils/`.
- Pure logic of one component or hook: a module beside it, named the way the project
  already names them (`<Name>Logic.ts`, `<name>.utils.ts`), with a test beside that.

Watch import direction: shared code must not import from a feature, and a move must not
create an import cycle.

## What to extract from a component

Extract when the code uses no hooks, refs, JSX or event objects and deserves a unit test:

- reducers and state transitions written inline
- values derived from props: sorting, filtering, grouping, totals
- labels, titles and messages with branches
- validation and normalization of form values
- request payload builders and response unpackers
- `useMemo` and `useCallback` bodies longer than a few lines over plain values

Leave JSX composition, handlers that only call setters, effect scheduling and one-line
conditionals. The extracted function takes and returns plain values, and the component
keeps a short call to it. Keep memoization that exists for a stable reference.

## Behavior gaps to check

`null` against `undefined`, `==` against `===`, `||` against `??`, mutation (`sort`,
`reverse`) against copies, locale and time zone in formatting, and generic types that
widen to `any` after a move.

## After a fix

The formatter, ESLint, `tsc --noEmit` and the affected test files.
