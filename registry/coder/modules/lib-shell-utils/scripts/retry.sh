#!/usr/bin/env sh

# retry_with_backoff [-n attempts] [-d delay] [-m max_delay] [-r pattern] [--] command [args...]
#
# Runs command, retrying with exponential backoff while it exits non-zero.
#   -n  maximum number of attempts (default 3)
#   -d  seconds to wait before the first retry, doubled after each retry (default 1)
#   -m  upper bound for the wait between retries in seconds (default 60)
#   -r  only retry when the combined stdout/stderr of the failed attempt matches
#       this case-insensitive extended regular expression (grep -Ei)
#
# Without -r, the command's output streams through unchanged. With -r, the output
# of each attempt is captured (stderr merged into stdout) and printed once the
# attempt finishes. Retry notices go to stderr. Returns the exit status of the
# last attempt, or 2 on invalid usage. The function body runs in a subshell, so
# the command cannot change the caller's working directory or variables.
retry_with_backoff() (
  attempts=3
  delay=1
  max_delay=60
  pattern=""

  while [ "$#" -gt 0 ]; do
    case "$1" in
      -n | -d | -m | -r)
        if [ "$#" -lt 2 ]; then
          echo "retry_with_backoff: option $1 requires a value" >&2
          return 2
        fi
        case "$1" in
          -n) attempts="$2" ;;
          -d) delay="$2" ;;
          -m) max_delay="$2" ;;
          -r) pattern="$2" ;;
        esac
        shift 2
        ;;
      --)
        shift
        break
        ;;
      *) break ;;
    esac
  done

  for value in "$attempts" "$delay" "$max_delay"; do
    case "$value" in
      "" | *[!0-9]*)
        echo "retry_with_backoff: expected a non-negative integer, got '$value'" >&2
        return 2
        ;;
    esac
  done
  if [ "$attempts" -lt 1 ]; then
    echo "retry_with_backoff: -n must be at least 1" >&2
    return 2
  fi
  if [ "$#" -eq 0 ]; then
    echo "retry_with_backoff: missing command" >&2
    return 2
  fi

  attempt=1
  while :; do
    if [ -n "$pattern" ]; then
      if output=$("$@" 2>&1); then
        status=0
      else
        status=$?
      fi
      if [ -n "$output" ]; then
        printf '%s\n' "$output"
      fi
    else
      if "$@"; then
        status=0
      else
        status=$?
      fi
    fi

    if [ "$status" -eq 0 ]; then
      return 0
    fi
    if [ "$attempt" -ge "$attempts" ]; then
      return "$status"
    fi
    if [ -n "$pattern" ] && ! grep -Eiq -- "$pattern" << EOF; then
$output
EOF
      return "$status"
    fi

    if [ "$delay" -gt "$max_delay" ]; then
      delay="$max_delay"
    fi
    echo "Attempt $attempt/$attempts of '$1' failed with exit code $status, retrying in ${delay}s..." >&2
    sleep "$delay"
    attempt=$((attempt + 1))
    delay=$((delay * 2))
  done
)
