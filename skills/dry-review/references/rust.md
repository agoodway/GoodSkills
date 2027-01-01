# Rust guide for dry-review

## Finding what exists

`rust-inventory.txt` lists every `pub` function and macro. Check `std` and the crates in
`Cargo.toml` before promoting. Pick the narrowest home that every caller can already
depend on: the same module, then the same crate, then a shared crate. A shared crate must
not depend on a product crate, and one small function does not justify a crate. Binaries
in `src/bin` can use the package's library; they do not need their own copies.

## Running dry4rust

[`cargo dry4rust`](https://crates.io/crates/cargo-dry4rust) parses each function, method
and closure, erases names and literal values, and groups the ones with the same shape
("exact") or nearly so ("near"). It reads sources only, so it takes seconds.

- A folder with a `dry4rust.toml` is set up. Run `cargo dry4rust check` from that folder,
  not from a crate inside it, or the config is not read.
- Exit 0 is a pass, 1 means duplicates over the limits, 2 means it could not run, for
  example because a baseline is missing. Never read 2 as a pass.
- Groups in the baseline are hidden from `check` and `report`. The baseline file lists
  them by function name; include the ones that touch changed files.
- Without a config, a read-only look with less noise than the defaults:
  `cargo dry4rust --path <crate> --exclude-tests --exclude /tests/ --exclude /target/ --min-nodes 30 --min-lines 5 report`
- `--sub-function` adds branches, match arms and loop bodies. Use it on one crate at a time.
- `--format json` gives one JSON document for scripts.

It does not see the same steps inside two longer functions, parallel `match` tables that
could be one, or macro bodies. Read for those by hand.

## Setting it up (only when asked)

- One `dry4rust.toml` above a family of crates covers them in one run and finds copies
  between crates.
- Excludes match substrings of the path: `target` also drops a `targets/` folder, and the
  check still passes. Write `/target/`, and compare "code units analyzed" with and
  without the excludes.
- Record what is already there with `cargo dry4rust --path . baseline`. Without
  `--path .`, closure names carry absolute paths.
- Plant a copy in a scratch checkout and confirm that `check` exits 1.
- Pin the tool's version in CI so that it and the baseline stay in step.

## Reading a group

Worth merging:

- the same helper in two files or crates
- functions that differ only in a constant, a type or one call: one function with a
  parameter, or a generic
- parsers and tables that should change together

Usually leave alone:

- `as_str`, `name` and `reason` matches over different enums
- short trait impls and forwarding methods
- rules that look alike but change for different reasons
- guards before a write, lock and transaction handling, `cfg` variants and stubs
- small copies in separate workspaces, where sharing would add a dependency

Compare error handling, drop order, buffer sizes and integer conversions before calling
two functions equal.

## After a fix

`cargo fmt --check`, then `cargo clippy --all-targets` and `cargo test` for the crates
touched, and the same for other targets or features when the code sits behind `cfg`.
Re-record the baseline only after removing duplicates, and confirm in the diff that it
lost entries and gained none. For repetition that should stay, use
`cargo dry4rust ignore <fingerprint> --reason "..."`.
