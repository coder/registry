#!/usr/bin/env bash
# Creates the workspace's boxd machine, or adopts it when a retried build
# finds one with this workspace's label. Runs once per workspace, not on
# every start.
#
# Env: BOXD_API_KEY BOXD_REGION BOXD_CLI NEW_MACHINE_NAME WORKSPACE_ID VCPU MEMORY
#      ISOLATED (true|false) AUTO_HIBERNATE (seconds, 0 = off)
#      LABELS (comma-separated key=value)
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${NEW_MACHINE_NAME:?}" "${WORKSPACE_ID:?}" "${VCPU:?}" "${MEMORY:?}" "${ISOLATED:?}"
: "${AUTO_HIBERNATE:?}"
boxd_setup

machine_find "$WORKSPACE_ID"
if [ -n "$MACHINE_ID" ]; then
  log "machine $MACHINE_NAME ($MACHINE_ID) already exists, using it"
  exit 0
fi

# Standby stays off. Auto-hibernate is a backstop for a machine left running
# outside a Coder build; the running agent's own traffic keeps it awake, and
# outbound traffic must count for that.
args=(machine new "$NEW_MACHINE_NAME" --json
  --vcpu "$VCPU" --memory "$MEMORY"
  --auto-suspend-timeout 0 --auto-hibernate-timeout "$AUTO_HIBERNATE"
  --idle-ignore-outbound=off)
if [ "$ISOLATED" = "true" ]; then
  args+=(--isolated)
fi
IFS=',' read -r -a labels <<< "${LABELS:-}"
for label in "${labels[@]}"; do
  [ -n "$label" ] && args+=(--label "$label")
done

if out=$(boxd_cli "${args[@]}" < /dev/null); then
  log "created machine $NEW_MACHINE_NAME ($(printf '%s\n' "$out" | json_top_field id)) in $BOXD_REGION"
  exit 0
fi

# The create may have gone through even though the call failed or timed
# out. Adopt the machine if it shows up, so a retry never makes a second one.
log "the create call failed, checking whether the machine was made anyway"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  sleep "${BOXD_POLL_INTERVAL:-3}"
  machine_find "$WORKSPACE_ID"
  if [ -n "$MACHINE_ID" ]; then
    log "machine $MACHINE_NAME ($MACHINE_ID) exists, using it"
    exit 0
  fi
done
die "could not create machine $NEW_MACHINE_NAME"
