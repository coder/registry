#!/usr/bin/env bash
# Stands in for the t3 CLI. Records every call in /tmp/t3-mock-calls and
# serves HTTP on the requested port for `t3 serve`.
set -euo pipefail

printf '%s\n' "$*" >> /tmp/t3-mock-calls

case "$1" in
  --version)
    echo "t3 v0.0.0-mock"
    ;;
  serve)
    port=""
    while [ $# -gt 0 ]; do
      if [ "$1" = "--port" ]; then port="$2"; fi
      shift
    done
    exec python3 -m http.server "$port" --bind 127.0.0.1 --directory /tmp
    ;;
  auth)
    if [ -e /tmp/t3-mock-pairing-fails ]; then
      echo "pairing is broken" >&2
      exit 1
    fi
    echo '{"id":"mock-id","credential":"mock+token/1","label":"Coder dashboard","scopes":[],"expiresAt":"2030-01-01T00:00:00.000Z"}'
    ;;
  project)
    if [ -e /tmp/t3-mock-project ]; then
      echo "ProjectAlreadyExistsError: An active project already exists for '$3'." >&2
      exit 1
    fi
    touch /tmp/t3-mock-project
    echo "Added project mock (project) at $3."
    ;;
  *)
    echo "unexpected t3 call: $*" >&2
    exit 1
    ;;
esac
