#!/usr/bin/env bash
# Creates the workspace's PC, or uses it when a retried build finds one with
# this workspace's name. Runs once per workspace, not on every start.
#
# Env: PCPLACE_TOKEN PC_NAME PC_SIZE PC_IMAGE (may be empty)
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${PC_SIZE:?}"

# Terraform runs no destroy script for a resource whose creation failed, so a
# PC made here must not outlive a failure.
made=""
delete_on_failure() {
  local rc=$?
  if [ "$rc" -ne 0 ] && [ -n "$made" ]; then
    log "deleting $PC_NAME because creating the workspace failed"
    api_retry DELETE "/v1/pcs/$PC_NAME"
    case "$CODE" in
      2* | 404) ;;
      *) log "Warning: could not delete $PC_NAME (HTTP $CODE), delete it at https://pc.place" ;;
    esac
  fi
}

pc_state
if [ -n "$STATE" ]; then
  log "$PC_NAME already exists, using it"
  exit 0
fi

trap delete_on_failure EXIT
body="{\"name\":\"$PC_NAME\",\"size\":\"$PC_SIZE\"${PC_IMAGE:+,\"image\":\"$PC_IMAGE\"}}"
# With the same key a repeated request gets the same PC, never a second one.
api_retry POST /v1/pcs "$body" "$PC_NAME-$$-$RANDOM$RANDOM"
case "$CODE" in
  2*) made=1 ;;
  000 | 5*)
    made=1
    fail "could not create $PC_NAME"
    ;;
  *) fail "could not create $PC_NAME" ;;
esac
settle
log "created $PC_NAME ($PC_SIZE)"
