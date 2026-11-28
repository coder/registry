#!/usr/bin/env bash
# Creates the workspace's boxd machine, or adopts it when a retried build
# finds one with this workspace's label. Runs once per workspace, not on every start.
#
# Env: BOXD_API_KEY BOXD_REGION BOXD_CLI NEW_MACHINE_NAME WORKSPACE_ID VCPU MEMORY
#      ISOLATED (true|false) LABELS (comma-separated key=value)
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${NEW_MACHINE_NAME:?}" "${WORKSPACE_ID:?}" "${VCPU:?}" "${MEMORY:?}" "${ISOLATED:?}"
boxd_setup

machine_find "$WORKSPACE_ID"
if [ -n "$MACHINE_ID" ]; then
  log "machine $MACHINE_NAME ($MACHINE_ID) already exists, using it"
  exit 0
fi

args=(machine new "$NEW_MACHINE_NAME" --json
  --vcpu "$VCPU" --memory "$MEMORY"
  --auto-suspend-timeout 0 --auto-hibernate-timeout 0)
if [ "$ISOLATED" = "true" ]; then
  args+=(--isolated)
fi
IFS=',' read -r -a labels <<< "${LABELS:-}"
for label in "${labels[@]}"; do
  [ -n "$label" ] && args+=(--label "$label")
done

out=$(boxd_cli "${args[@]}" < /dev/null) || die "could not create machine $NEW_MACHINE_NAME"
MACHINE_ID=$(printf '%s' "$out" | json_field id)
[ -n "$MACHINE_ID" ] || die "no id in the create response for $NEW_MACHINE_NAME"
log "created machine $NEW_MACHINE_NAME ($MACHINE_ID) in $BOXD_REGION"
