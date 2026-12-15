#!/usr/bin/env bash
# Deletes the workspace's boxd machine when the workspace is deleted.
#
# Env: BOXD_API_KEY BOXD_REGION BOXD_CLI WORKSPACE_ID
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${WORKSPACE_ID:?}"
boxd_setup

machine_find "$WORKSPACE_ID"
if [ -z "$MACHINE_ID" ]; then
  log "no machine for workspace $WORKSPACE_ID, nothing to delete"
  exit 0
fi

boxd_cli machine remove "$MACHINE_ID" --confirm --json < /dev/null > /dev/null \
  || die "could not delete machine $MACHINE_NAME ($MACHINE_ID)"
log "deleted machine $MACHINE_NAME ($MACHINE_ID)"
