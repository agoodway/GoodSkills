#!/usr/bin/env bash
# Usage: helper-inventory.sh WORKSPACE
# For each language in the workspace, writes <language>-inventory.txt: every public
# function in the repo's sources as "declaration  (file:line)", for reviewers to grep.
set -euo pipefail
ws=$(cd "${1:?workspace path required}" && pwd)
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/languages.sh"
cd "$(git rev-parse --show-toplevel)"

for language in $LANGUAGES; do
  [ -s "$ws/$language-files.txt" ] || continue
  pattern=$(public_of "$language")
  if [ -z "$pattern" ]; then
    echo "$language: no inventory, search by hand"
    continue
  fi
  out="$ws/$language-inventory.txt"
  # /dev/null makes grep print the file name even for a single file.
  { git ls-files -co --exclude-standard | grep -E "$(files_of "$language")" || true; } | source_only \
    | while IFS= read -r file; do [ ! -f "$file" ] || printf '%s\0' "$file"; done \
    | { xargs -0 grep -nE "$pattern" /dev/null || true; } \
    | sed -E 's#^([^:]+):([0-9]+):[[:space:]]*(.*)$#\3  (\1:\2)#' > "$out"
  echo "$language: $(wc -l < "$out" | tr -d ' ') public functions"
done
