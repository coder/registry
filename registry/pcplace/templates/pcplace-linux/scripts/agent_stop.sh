#!/usr/bin/env bash
# Stops the Coder agent and pauses the PC when the workspace stops. The PC
# keeps its disk and its memory: programs carry on at the next start.
#
# Env: PCPLACE_TOKEN PC_NAME
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

pc_state
case "$STATE" in
  "")
    log "Warning: there is no PC named $PC_NAME, nothing to stop"
    exit 0
    ;;
  paused)
    log "$PC_NAME is paused already"
    exit 0
    ;;
esac

api POST "/v1/pcs/$PC_NAME/exec" '{"command":"sudo systemctl stop coder-agent","timeout":30}'
[ "$CODE" = 200 ] || log "Warning: could not stop the Coder agent on $PC_NAME, pausing anyway"
api_retry POST "/v1/pcs/$PC_NAME/pause"
case "$CODE" in
  2*) log "paused $PC_NAME" ;;
  *) fail "could not pause $PC_NAME" ;;
esac
