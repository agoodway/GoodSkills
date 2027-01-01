#!/usr/bin/env bash
# Usage: changed-files.sh [BASE] [focus path...]
# Lists source files changed against BASE (staged, unstaged, untracked) per language,
# in a dated dry-review workspace. Prints the workspace path and the counts.
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
. "$here/languages.sh"
# Focus paths are relative to the caller's folder; the lists are relative to the root.
prefix=$(git rev-parse --show-prefix)
cd "$(git rev-parse --show-toplevel)"
base=${1:-HEAD}
[ $# -eq 0 ] || shift
git rev-parse --verify --quiet "$base^{commit}" > /dev/null || { echo "unknown git ref: $base" >&2; exit 2; }
focus=()
for path in "$@"; do focus+=("$prefix$path"); done
[ ${#focus[@]} -gt 0 ] || focus=(.)

ws="$PWD/.superpowers/dry-review/$(date +%Y-%m-%d)-$(echo "$base" | tr -c 'A-Za-z0-9._\n' '_')"
mkdir -p "$ws"
{
  git diff --name-only --diff-filter=AMR "$base" -- "${focus[@]}"
  git diff --name-only --diff-filter=AMR --cached "$base" -- "${focus[@]}"
  git ls-files --others --exclude-standard -- "${focus[@]}"
} | sort -u | { grep -v '^\.superpowers/' || true; } > "$ws/all-files.txt"

echo "workspace: $ws"
for language in $LANGUAGES; do
  list="$ws/$language-files.txt"
  { grep -E "$(files_of "$language")" "$ws/all-files.txt" || true; } | source_only > "$list"
  [ ! -s "$list" ] || echo "$language: $(wc -l < "$list" | tr -d ' ')"
done
echo "all changed files: $(wc -l < "$ws/all-files.txt" | tr -d ' ')"
git check-ignore -q "$ws" || echo "note: .superpowers/ is not ignored by git"
