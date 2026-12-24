#!/usr/bin/env bash
# Helpers shared by the PC Place template scripts. Sourced, not executed.
#
# Every script runs on the Coder provisioner (local-exec) and needs only bash,
# curl, grep, sed and base64, which the official Coder image has.
#
# Env for all of them: PCPLACE_TOKEN PC_NAME

API="${PCPLACE_API_URL:-https://api.pc.place}"
POLL="${PCPLACE_POLL_INTERVAL:-2}"

log() { printf '[pcplace] %s\n' "$*" >&2; }
die() {
  log "error: $*"
  exit 1
}

# api METHOD PATH [BODY] [IDEMPOTENCY_KEY]: sets CODE (000 when there was no
# answer) and BODY. The token and the body go to curl through file
# descriptors, so neither shows up in a process list.
api() {
  local out
  local args=(-sS --connect-timeout 10 --max-time 330 -X "$1" -w '\n%{http_code}')
  if [ -n "${3:-}" ]; then
    args+=(-H 'Content-Type: application/json' --data-binary @-)
  fi
  if [ -n "${4:-}" ]; then
    args+=(-H "Idempotency-Key: $4")
  fi
  if out=$(printf '%s' "${3:-}" \
    | curl "${args[@]}" -K <(printf 'header = "Authorization: Bearer %s"\n' "$PCPLACE_TOKEN") "$API$2"); then
    CODE="${out##*$'\n'}"
    BODY="${out%$'\n'*}"
  else
    CODE="000"
    BODY="no answer from $API"
  fi
}

# api_retry: api, asked again up to 4 more times when there was no answer or
# the server was briefly unable to give one. Only for calls that can be repeated.
api_retry() {
  local try
  for try in 1 2 3 4 5; do
    api "$@"
    case "$CODE" in
      000 | 429 | 502 | 503 | 504) [ "$try" = 5 ] || sleep "$POLL" ;;
      *) return ;;
    esac
  done
}

# json_field KEY: the first "KEY": "value" in BODY, or nothing.
json_field() {
  printf '%s' "$BODY" | { grep -o "\"$1\" *: *\"[^\"]*\"" || true; } | sed -n '1s/.*: *"\(.*\)"$/\1/p'
}

# fail WHAT: stops with the API's own message.
fail() {
  local message
  message=$(json_field error)
  case "$CODE" in
    401) die "$1: PC Place refused the API token (pcplace_token)" ;;
    402) die "$1: payment needed: ${message:-$BODY}" ;;
    *) die "$1 (HTTP $CODE): ${message:-$BODY}" ;;
  esac
}

# pc_state: sets STATE and SIZE from the API. STATE is empty when there is no
# such PC. Any answer it cannot read stops the script instead of reading as
# "no PC".
pc_state() {
  api_retry GET "/v1/pcs/$PC_NAME"
  case "$CODE" in
    200)
      STATE=$(json_field state)
      SIZE=$(json_field size)
      [ -n "$STATE" ] || die "could not read the state of $PC_NAME"
      ;;
    404) STATE="" SIZE="" ;;
    *) fail "could not look up $PC_NAME" ;;
  esac
}

# settle: waits up to 5 minutes until the PC runs or is paused.
settle() {
  local deadline=$((SECONDS + 300))
  while [ "$SECONDS" -lt "$deadline" ]; do
    pc_state
    case "$STATE" in
      running | paused) return ;;
      failed) die "PC Place could not make $PC_NAME" ;;
      "") die "$PC_NAME is gone" ;;
    esac
    sleep "$POLL"
  done
  die "$PC_NAME is still $STATE after 5 minutes"
}

: "${PCPLACE_TOKEN:?pcplace_token is empty}" "${PC_NAME:?}"
