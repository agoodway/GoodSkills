# Other languages guide for dry-review

The lanes work the same in every language. Before dispatching, settle four things:

1. **Where shared code lives.** Look for folders named `util`, `utils`, `helpers`,
   `common`, `shared`, `core`, `internal`, `lib` or `Extensions`, and read one or two
   files to learn the naming.
2. **What the platform offers.** Check the standard library and direct dependencies
   before promoting anything.
3. **Which tools are set up.** Look in the task runner, CI and the package manifest.
   Duplicate detectors: PMD CPD and jscpd cover many languages, Pylint has
   `duplicate-code`, golangci-lint has `dupl`, and Ruby has `flay`.
4. **What the boundary costs.** Moving code across a package, target or module changes
   visibility and dependencies. Prefer the closest shared place.

| Language     | Shared code is often in                  | Check before promoting                 |
|--------------|------------------------------------------|----------------------------------------|
| Python       | `utils/`, `common/`, `<pkg>/helpers.py`  | `itertools`, `functools`, `pathlib`    |
| Go           | `internal/`, `pkg/`                      | `slices`, `maps`, `strings`, `cmp`     |
| Swift        | `Extensions/`, `Shared/`, local packages | `Foundation` format styles, `Sequence` |
| Kotlin, Java | `util/`, `common/`, extension files      | Kotlin stdlib, `java.util`, `java.time` |
| Ruby         | `app/helpers/`, `lib/`, concerns         | `Enumerable`, ActiveSupport            |
| PHP          | `app/Support/`, `src/Util/`              | array functions, framework helpers     |
| C#           | `Extensions/`, `Common/`                 | LINQ, `System.Text`                    |
| SQL          | functions, views, migrations             | existing functions and views           |

Follow local custom over this table. Go in particular accepts a little copying over a new
dependency, so promote there only when the copies must change together.

Changes to SQL functions or views go in a new migration. Never edit one that has run.
