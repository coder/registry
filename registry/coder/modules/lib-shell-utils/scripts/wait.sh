#!/usr/bin/env sh

# wait_for <timeout_seconds> <interval_seconds> [--] <command> [args...]
#
# Runs command every interval seconds until it succeeds or timeout seconds
# have passed. Returns 0 on success and 1 on timeout. The interval may be
# fractional where sleep supports it (GNU, BusyBox, macOS).
wait_for() (
  if [ "$#" -lt 3 ]; then
    log_error "usage: wait_for <timeout_seconds> <interval_seconds> [--] <command> [args...]"
    return 2
  fi
  timeout="$1"
  interval="$2"
  shift 2
  if [ "$1" = "--" ]; then
    shift
  fi
  case "$timeout" in
    "" | *[!0-9]*)
      log_error "wait_for: timeout must be a non-negative integer, got '$timeout'"
      return 2
      ;;
  esac
  case "$interval" in
    "" | *[!0-9.]*)
      log_error "wait_for: interval must be a non-negative number, got '$interval'"
      return 2
      ;;
  esac
  if [ "$#" -eq 0 ]; then
    log_error "wait_for: missing command"
    return 2
  fi

  start=$(date +%s)
  while :; do
    if "$@"; then
      return 0
    fi
    if [ $(($(date +%s) - start)) -ge "$timeout" ]; then
      return 1
    fi
    sleep "$interval"
  done
)

# wait_for_file <path> <timeout_seconds>
#
# Waits until path exists. Returns 1 on timeout.
wait_for_file() {
  if [ "$#" -ne 2 ]; then
    log_error "usage: wait_for_file <path> <timeout_seconds>"
    return 2
  fi
  wait_for "$2" 1 -- test -e "$1"
}

# wait_for_http <url> <timeout_seconds> [pid]
#
# Waits until url returns a successful HTTP response. When pid is given, stops
# early with status 2 if that process exits, which avoids waiting out the full
# timeout for a server that crashed on startup. Returns 1 on timeout.
wait_for_http() (
  if [ "$#" -lt 2 ]; then
    log_error "usage: wait_for_http <url> <timeout_seconds> [pid]"
    return 2
  fi
  url="$1"
  timeout="$2"
  pid="${3:-}"
  case "$timeout" in
    "" | *[!0-9]*)
      log_error "wait_for_http: timeout must be a non-negative integer, got '$timeout'"
      return 2
      ;;
  esac

  start=$(date +%s)
  while :; do
    if [ -n "$pid" ] && ! kill -0 "$pid" 2> /dev/null; then
      log_error "process $pid exited before $url became ready"
      return 2
    fi
    if command_exists curl; then
      curl --fail --silent --output /dev/null --max-time 2 "$url" && return 0
    elif command_exists wget; then
      wget -q -T 2 -O /dev/null "$url" && return 0
    elif command_exists busybox; then
      busybox wget -q -T 2 -O /dev/null "$url" && return 0
    else
      log_error "wait_for_http requires curl, wget or busybox"
      return 1
    fi
    if [ $(($(date +%s) - start)) -ge "$timeout" ]; then
      return 1
    fi
    sleep 1
  done
)
