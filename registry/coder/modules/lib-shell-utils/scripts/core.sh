#!/usr/bin/env sh

# command_exists <command>
#
# Returns 0 when command is available on PATH (or is a builtin/function) and 1
# otherwise. dash's `command -v` returns 127 for a missing command, so the
# status is normalized.
command_exists() {
  command -v "$1" > /dev/null 2>&1 || return 1
}

# log_info <message...>   prints to stdout
# log_warn <message...>   prints "WARNING: ..." to stderr
# log_error <message...>  prints "ERROR: ..." to stderr
log_info() {
  printf '%s\n' "$*"
}

log_warn() {
  printf 'WARNING: %s\n' "$*" >&2
}

log_error() {
  printf 'ERROR: %s\n' "$*" >&2
}

# die <message...>
#
# Prints an error to stderr and exits the calling script with status 1. Do not
# call it inside $(...); it only exits that subshell.
die() {
  log_error "$*"
  exit 1
}

# has_root_access
#
# Returns 0 when running as root or when passwordless sudo is available.
has_root_access() {
  [ "$(id -u)" = "0" ] || { command_exists sudo && sudo -n true > /dev/null 2>&1; }
}

# as_root <command> [args...]
#
# Runs command directly when already root, otherwise through passwordless
# sudo. Returns 1 without running anything when neither is possible.
as_root() {
  if [ "$(id -u)" = "0" ]; then
    "$@"
  elif command_exists sudo && sudo -n true > /dev/null 2>&1; then
    sudo -n "$@"
  else
    log_error "root or passwordless sudo is required to run: $*"
    return 1
  fi
}
