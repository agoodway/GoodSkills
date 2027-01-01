# Elixir guide for dry-review

## Finding what exists

Look for `lib/**/helpers/`, `*.Helpers.*`, `*.Utils`, and custom guard modules
(`defguard`). Check the standard library before promoting: `String`, `Enum`, `Map`,
`Keyword`, `Integer`, `URI`, `Date`, `DateTime`, `Calendar`. Then `Ecto.Changeset`
validators and functions from dependencies in `mix.exs`.

Sorting, grouping and totals over database rows usually belong in the query, not `Enum`.

ExDNA (`mix ex_dna`) finds duplicated code when the project has it. Credo, the
formatter and Dialyzer are baseline tools; do not repeat what they already say.

## Idioms

Function heads, in order of preference:

1. **Match a struct in the head** when the argument is always that struct:
   `def render(%Context{report: report} = context)` over a first line of
   `report = context.report`.
2. **Several clauses** over a `case` on the first argument when the branches are
   distinct shapes: `{:ok, x}` and `{:error, e}`, `[]` and `[_ | _]`.
3. **Bind values in the head** instead of pulling them out on the first body lines.
4. **Guards that say what is meant.** `is_binary(id)` accepts `""`. When the intent is
   "has a value", use the project's presence guard if it has one. Keep `is_binary`
   where an empty string is valid.

Also flag string-key matching on an untyped map where a struct for that shape exists.

Do not propose a struct match for a function that takes both structs and plain maps, or
a guard that turns a handled `nil` into a `FunctionClauseError`.

## After a fix

`mix format`, `mix compile --warnings-as-errors`, the project's quality task, then the
affected test files. A swapped guard can leave an unused import, and a promoted function
an unused alias.
