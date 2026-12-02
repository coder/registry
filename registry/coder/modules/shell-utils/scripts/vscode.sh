#!/usr/bin/env sh

# install_vscode_extensions [-d extensions_dir] <cli> <extension...>
#
# Installs each extension with a VS Code-compatible CLI (code-server,
# code-server-compatible VS Code Web, code, ...), passing --force so an
# existing version is replaced. Installs that are rate limited by the
# extension gallery (HTTP 429) are retried with exponential backoff. Empty
# extension IDs are skipped. Keeps going after a failure and returns 1 if any
# extension failed to install.
install_vscode_extensions() (
  extensions_dir=""
  if [ "${1:-}" = "-d" ]; then
    if [ "$#" -lt 2 ]; then
      log_error "install_vscode_extensions: -d requires a directory"
      return 2
    fi
    extensions_dir="$2"
    shift 2
  fi
  if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    log_error "usage: install_vscode_extensions [-d extensions_dir] <cli> <extension...>"
    return 2
  fi
  cli="$1"
  shift

  status=0
  pattern='\b429\b|too many requests|rate.?limit'
  for extension in "$@"; do
    if [ -z "$extension" ]; then
      continue
    fi
    log_info "Installing extension $extension..."
    if [ -n "$extensions_dir" ]; then
      retry_with_backoff -n 5 -d 5 -r "$pattern" -- \
        "$cli" "--extensions-dir=$extensions_dir" --force --install-extension "$extension"
    else
      retry_with_backoff -n 5 -d 5 -r "$pattern" -- \
        "$cli" --force --install-extension "$extension"
    fi || {
      log_error "failed to install extension $extension"
      status=1
    }
  done
  return "$status"
)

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
