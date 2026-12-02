#!/usr/bin/env sh

# vscode_recommendations <file>
#
# Prints the recommended extension IDs from a .vscode/extensions.json or a
# .code-workspace file (JSONC is accepted), one per line. Requires jq.
vscode_recommendations() (
  if [ "$#" -ne 1 ]; then
    log_error "usage: vscode_recommendations <file>"
    return 2
  fi
  if ! command_exists jq; then
    log_error "vscode_recommendations requires jq"
    return 1
  fi
  case "$1" in
    *.code-workspace) query='(.extensions.recommendations // [])[]' ;;
    *) query='(.recommendations // [])[]' ;;
  esac
  strip_jsonc "$1" | jq -r "$query"
)
