#!/usr/bin/env bash
# Helpers shared by the boxd template scripts. Sourced, not executed.
#
# Every script runs on the Coder provisioner (local-exec). It needs bash,
# curl, sed, grep and sha256sum (or shasum), which the official Coder image
# has. The boxd CLI is a static binary: it is downloaded once per provisioner,
# checked against the sha256 in its manifest, and kept in a cache directory.

BOXD_DOWNLOADS="https://boxd.sh/downloads/cli"
BOXD_AUTH_URL="https://app.boxd.sh/api/v1/auth/token"

log() { printf '[boxd] %s\n' "$*" >&2; }
die() {
  log "error: $*"
  exit 1
}

sha256_of() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

# json_field KEY: first "KEY": "value" string in flat JSON on stdin.
json_field() {
  sed -n "s/.*\"$1\" *: *\"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

# json_top_field KEY: "KEY": "value" at the top level of the CLI's
# pretty-printed object (two-space indent), never from a nested object.
json_top_field() {
  sed -n "s/^  \"$1\": *\"\\([^\"]*\\)\".*/\\1/p" | head -n 1
}

# Puts an executable boxd CLI in BOXD_BIN. Uses BOXD_CLI when it is set.
boxd_install_cli() {
  if [ -n "${BOXD_CLI:-}" ]; then
    [ -x "$BOXD_CLI" ] || die "boxd_cli_path '$BOXD_CLI' is not an executable file"
    BOXD_BIN="$BOXD_CLI"
    return
  fi

  local platform manifest url sha tmp
  case "$(uname -s)-$(uname -m)" in
    Linux-x86_64) platform="linux-amd64" ;;
    Linux-aarch64 | Linux-arm64) platform="linux-arm64" ;;
    Darwin-arm64) platform="darwin-arm64" ;;
    *) die "no boxd CLI build for $(uname -s) $(uname -m); install it and set boxd_cli_path" ;;
  esac

  manifest=$(curl -fsSL --retry 3 --connect-timeout 10 --max-time 60 \
    "$BOXD_DOWNLOADS/latest-$platform.json") \
    || die "could not fetch $BOXD_DOWNLOADS/latest-$platform.json"
  url=$(printf '%s' "$manifest" | json_field url)
  sha=$(printf '%s' "$manifest" | json_field sha256)
  if [ -z "$url" ] || [ -z "$sha" ]; then
    die "the boxd CLI manifest has no url or sha256"
  fi

  BOXD_BIN="$BOXD_STATE_DIR/boxd"
  if [ -x "$BOXD_BIN" ] && [ "$(sha256_of "$BOXD_BIN")" = "$sha" ]; then
    return
  fi

  log "downloading the boxd CLI ($platform)"
  tmp=$(mktemp "$BOXD_STATE_DIR/boxd.XXXXXX")
  if ! curl -fsSL --retry 3 --connect-timeout 10 --max-time 600 "$url" -o "$tmp"; then
    rm -f "$tmp"
    die "could not download $url"
  fi
  if [ "$(sha256_of "$tmp")" != "$sha" ]; then
    rm -f "$tmp"
    die "the boxd CLI download does not match its sha256"
  fi
  chmod 755 "$tmp"
  mv -f "$tmp" "$BOXD_BIN"
}

# Exchanges BOXD_API_KEY for a short-lived token in BOXD_TOKEN. The key goes
# to curl on stdin, so it never shows up in a process list.
boxd_login() {
  [ -n "${BOXD_API_KEY:-}" ] || die "boxd_api_key is empty"
  local resp code body
  resp=$(printf '{"api_key":"%s"}' "$BOXD_API_KEY" \
    | curl -sS --retry 3 --connect-timeout 10 --max-time 60 -X POST "$BOXD_AUTH_URL" \
      -H 'Content-Type: application/json' --data-binary @- -w '\n%{http_code}') \
    || die "could not reach $BOXD_AUTH_URL"
  code=$(printf '%s' "$resp" | tail -n 1)
  body=$(printf '%s' "$resp" | sed '$d')
  [ "$code" = "200" ] || die "the boxd API key was refused (HTTP $code): $body"
  BOXD_TOKEN=$(printf '%s' "$body" | json_field token)
  [ -n "$BOXD_TOKEN" ] || die "no token in the boxd auth response"
  export BOXD_TOKEN
  unset BOXD_API_KEY
}

# Install the CLI and log in. Call this first in every script.
boxd_setup() {
  : "${BOXD_REGION:?BOXD_REGION is not set}"
  BOXD_STATE_DIR="${XDG_CACHE_HOME:-${HOME:-/tmp}/.cache}/coder-boxd"
  mkdir -p "$BOXD_STATE_DIR"
  # macOS has no timeout(1); coreutils installs it as gtimeout.
  BOXD_TIMEOUT_BIN=""
  if command -v timeout > /dev/null 2>&1; then
    BOXD_TIMEOUT_BIN="timeout"
  elif command -v gtimeout > /dev/null 2>&1; then
    BOXD_TIMEOUT_BIN="gtimeout"
  fi
  boxd_install_cli
  boxd_login
}

# boxd_cli ARGS...: runs the CLI with the token, the region and a time limit
# (BOXD_TIMEOUT seconds, default 300). HOME points at the cache dir so a boxd
# login elsewhere on this host is never used. Callers close stdin.
boxd_cli() {
  if [ -n "$BOXD_TIMEOUT_BIN" ]; then
    HOME="$BOXD_STATE_DIR" "$BOXD_TIMEOUT_BIN" "${BOXD_TIMEOUT:-300}" \
      "$BOXD_BIN" --region "$BOXD_REGION" "$@"
  else
    HOME="$BOXD_STATE_DIR" "$BOXD_BIN" --region "$BOXD_REGION" "$@"
  fi
}

# machine_find WORKSPACE_ID: finds the machine labelled with this workspace id
# and sets MACHINE_ID and MACHINE_NAME. Both stay empty when there is none.
# The label, not the name, is the handle: a script never touches a machine
# another workspace created, and changing the name prefix later changes
# nothing. Output it cannot read stops the script instead of reading as
# "no machine".
machine_find() {
  local list names count json
  MACHINE_ID=""
  MACHINE_NAME=""
  list=$(boxd_cli machine list --label "coder-workspace-id=$1" --json < /dev/null) \
    || die "could not list machines in $BOXD_REGION"
  # Top-level "name" keys of the pretty-printed array (labels are nested deeper).
  names=$(printf '%s\n' "$list" | sed -n 's/^    "name": *"\([^"]*\)".*/\1/p')
  count=$(printf '%s' "$names" | grep -c . || true)
  if [ "$count" -eq 0 ]; then
    if [ "$(printf '%s' "$list" | tr -d ' \t\r\n')" != "[]" ]; then
      die "could not read the machine list from the boxd CLI"
    fi
    return
  fi
  if [ "$count" -ne 1 ]; then
    die "$count machines carry coder-workspace-id=$1: $(printf '%s' "$names" | tr '\n' ' ')"
  fi

  json=$(boxd_cli machine get "$names" --json < /dev/null) \
    || die "could not read machine $names"
  if ! printf '%s\n' "$json" | grep -q "^    \"coder-workspace-id\": *\"$1\""; then
    die "machine $names does not carry coder-workspace-id=$1, not touching it"
  fi
  MACHINE_ID=$(printf '%s\n' "$json" | json_top_field id)
  [ -n "$MACHINE_ID" ] || die "no id in the details of machine $names"
  MACHINE_NAME="$names"
}

# wait_for_exec ID: waits up to 120 seconds until the machine runs commands.
wait_for_exec() {
  local deadline=$((SECONDS + 120))
  while [ "$SECONDS" -lt "$deadline" ]; do
    if BOXD_TIMEOUT=20 boxd_cli machine exec "$1" --timeout 10 -- true \
      < /dev/null > /dev/null 2>&1; then
      return 0
    fi
    sleep 2
  done
  die "machine $1 did not accept commands within 120 seconds"
}
