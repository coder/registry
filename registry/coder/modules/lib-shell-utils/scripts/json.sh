#!/usr/bin/env sh

# strip_jsonc <file>
#
# Prints file with JSONC features (block comments, line comments and trailing
# commas) removed so that jq can parse VS Code files such as settings.json,
# .vscode/extensions.json and .code-workspace. Portable across GNU, BSD and
# BusyBox sed.
#
# Three passes, because each concern needs a different scope and order:
#   1. Block comments  - slurps the whole file so /* ... */ can span lines.
#      Runs first so a URL such as /* see https://example */ is removed as a
#      unit and its // is never seen by the line-comment pass.
#   2. Line comments   - per line, so // ... stops at end of line without the
#      non-portable [^\n] class (BSD sed reads \n inside a bracket as a literal
#      backslash and n). A // preceded by ':' is preserved so URLs in string
#      values survive.
#   3. Trailing commas - slurps the whole file so a comma and its closing
#      bracket may sit on different lines.
strip_jsonc() {
  sed -E ':a
$!{
N
ba
}
s#/[*]([^*]|[*]+[^*/])*[*]+/##g' "$1" \
    | sed -E 's#^[[:space:]]*//.*##; s#([^:])//.*#\1#' \
    | sed -E ':a
$!{
N
ba
}
s/,[^]}"]*([]}])/\1/g'
}

# json_merge_file <file> <json>
#
# Deep-merges the JSON object json into file, with keys from json winning.
# Creates file (and its directory) when it does not exist. Uses jq, falling
# back to python3. Returns 1 and leaves file unchanged when neither tool is
# available or either document is not valid JSON.
json_merge_file() (
  if [ "$#" -ne 2 ]; then
    log_error "usage: json_merge_file <file> <json>"
    return 2
  fi
  file="$1"
  json="$2"
  if [ ! -f "$file" ]; then
    mkdir -p "$(dirname "$file")"
    printf '%s\n' "$json" > "$file"
    return 0
  fi

  merged=$(mktemp) || return 1
  incoming=$(mktemp) || return 1
  trap 'rm -f "$merged" "$incoming"' EXIT
  printf '%s\n' "$json" > "$incoming"

  if command_exists jq && jq -s '.[0] * .[1]' "$file" "$incoming" > "$merged" 2> /dev/null; then
    mv -f "$merged" "$file"
    return 0
  fi
  if command_exists python3 && python3 -c '
import json, sys

def merge(base, override):
    for key, value in override.items():
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            merge(base[key], value)
        else:
            base[key] = value
    return base

with open(sys.argv[1]) as base, open(sys.argv[2]) as override:
    print(json.dumps(merge(json.load(base), json.load(override)), indent=2))
' "$file" "$incoming" > "$merged" 2> /dev/null; then
    mv -f "$merged" "$file"
    return 0
  fi
  log_error "could not merge JSON into $file (jq or python3 is required and both documents must be valid JSON objects)"
  return 1
)
