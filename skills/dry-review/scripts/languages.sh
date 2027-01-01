# Shared by changed-files.sh and helper-inventory.sh. Works with Bash 3.2 (macOS).
LANGUAGES="elixir typescript rust python go swift kotlin java ruby php csharp sql"

# The file name pattern of a language.
files_of() {
  case $1 in
    elixir) echo '\.exs?$' ;;
    typescript) echo '\.[cm]?[jt]sx?$' ;;
    rust) echo '\.rs$' ;;
    python) echo '\.py$' ;;
    go) echo '\.go$' ;;
    swift) echo '\.swift$' ;;
    kotlin) echo '\.kts?$' ;;
    java) echo '\.java$' ;;
    ruby) echo '\.rb$' ;;
    php) echo '\.php$' ;;
    csharp) echo '\.cs$' ;;
    sql) echo '\.sql$' ;;
  esac
}

# Lines that declare something other files can call. SQL has none that grep finds reliably.
public_of() {
  case $1 in
    elixir) echo '^[[:space:]]*(def|defmacro|defguard|defdelegate) ' ;;
    typescript) echo '^export (default )?(async )?(const|let|function|class)[ *]' ;;
    rust) echo '^[[:space:]]*(pub(\([a-z]+\))? (const |async |unsafe )*fn|macro_rules!) ' ;;
    python) echo '^(async )?def [a-zA-Z]' ;;
    go) echo '^func (\([^)]*\) )?[A-Z]' ;;
    swift) echo '^[[:space:]]*((public|open|internal|static|class|final|nonisolated|mutating) )*func ' ;;
    kotlin) echo '^[[:space:]]*((public|internal|inline|suspend|operator|infix|override) )*fun ' ;;
    java) echo '^[[:space:]]*public .*\(' ;;
    ruby) echo '^[[:space:]]*def ' ;;
    php) echo '^[[:space:]]*((public|static|final) )*function [a-zA-Z]' ;;
    csharp) echo '^[[:space:]]*(public|internal) .*\(' ;;
  esac
}

# Drops tests, generated and vendored code, and build output from a list of paths.
source_only() {
  grep -vE '(^|/)(tests?|specs?|__tests__|generated|__generated__|vendor|node_modules|target|dist)/' \
    | grep -vE '(_test|_spec|\.test|\.spec|\.generated|\.pb|\.min|\.d)\.[a-z]+$|(^|[/_])tests?\.[a-z]+$|(^|/)test_[^/]*\.py$|[a-z]Tests?\.(swift|kt|java|cs|php)$' \
    || true
}
