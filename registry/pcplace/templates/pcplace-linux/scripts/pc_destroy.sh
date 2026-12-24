#!/usr/bin/env bash
# Deletes the workspace's PC when the workspace is deleted.
#
# Env: PCPLACE_TOKEN PC_NAME
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

api_retry DELETE "/v1/pcs/$PC_NAME"
case "$CODE" in
  2*) log "deleted $PC_NAME" ;;
  404) log "there is no PC named $PC_NAME, nothing to delete" ;;
  *) fail "could not delete $PC_NAME" ;;
esac
