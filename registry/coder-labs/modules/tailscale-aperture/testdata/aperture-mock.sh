#!/usr/bin/env bash
# Mock of the Aperture CLI v0.1.5 commands the module uses. State lives in
# ~/.mock-aperture. MOCK_APERTURE_LOGIN=1 makes serve print a login link and
# never listen, like a bridge with no key and no saved login. serve does not
# exec, so the process keeps "aperture serve" in its command line.

set -euo pipefail

STATE="$HOME/.mock-aperture"
mkdir -p "$STATE"
touch "$STATE/bridges" "$STATE/endpoints"

fail() {
  echo "aperture: $1" >&2
  exit 1
}

case "$1 ${2:-}" in
  "--version "*)
    echo "v0.1.5 (mock)"
    ;;
  "bridge list")
    echo "NAME   ID             PORT  TAILNET"
    awk '{ print $1 "  bridge-" $1 "  " $2 "  -" }' "$STATE/bridges"
    ;;
  "bridge add")
    name="$3"
    port="$5"
    if awk -v n="$name" '$1 == n { f = 1 } END { exit !f }' "$STATE/bridges"; then
      fail "a bridge called \"$name\" already exists"
    fi
    echo "$name $port" >> "$STATE/bridges"
    echo "add bridge $name" >> "$STATE/calls"
    ;;
  "bridge describe")
    echo "name: $3"
    echo "machine slots on disk: none"
    ;;
  "endpoint list")
    echo "NAME      URL        BRIDGE"
    cat "$STATE/endpoints"
    ;;
  "endpoint add")
    name="$3"
    bridge="$5"
    url="$6"
    if awk -v n="$name" '$1 == n { f = 1 } END { exit !f }' "$STATE/endpoints"; then
      fail "an endpoint called \"$name\" already exists"
    fi
    echo "$name $url $bridge" >> "$STATE/endpoints"
    echo "add endpoint $name $url" >> "$STATE/calls"
    ;;
  "endpoint delete")
    awk -v n="$3" '$1 != n' "$STATE/endpoints" > "$STATE/endpoints.tmp"
    mv "$STATE/endpoints.tmp" "$STATE/endpoints"
    echo "delete endpoint $3" >> "$STATE/calls"
    ;;
  "serve --bridge")
    port=""
    while [ $# -gt 0 ]; do
      if [ "$1" = "--port" ]; then
        port="$2"
      fi
      shift
    done
    if [ -n "${TS_AUTHKEY:-}" ]; then
      echo "serve authkey=set" >> "$STATE/calls"
      printf '%s' "$TS_AUTHKEY" > "$STATE/authkey"
    else
      echo "serve authkey=unset" >> "$STATE/calls"
    fi
    if [ "${MOCK_APERTURE_LOGIN:-}" = "1" ]; then
      echo "log in to continue: https://login.tailscale.com/a/mock123" >&2
      while true; do sleep 1; done
    fi
    echo "serving http://ai through coder on http://127.0.0.1:$port" >&2
    python3 -c '
import http.server, json, sys
body = json.dumps({"object": "list", "data": [
    {"id": "claude-sonnet-5-5", "object": "model", "metadata": {"provider": {"id": "p"}}},
    {"id": "gpt-6-sol", "object": "model", "metadata": {"provider": {"id": "p"}}},
]}).encode()
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        code = 200 if self.path == "/v1/models" else 404
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body if code == 200 else b"{}")
    def log_message(self, *a):
        pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
' "$port"
    ;;
  *)
    fail "mock: unsupported command: $*"
    ;;
esac
