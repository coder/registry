#!/usr/bin/env bash
# Stops the Coder agent and hibernates the machine when the workspace stops.
# Disk and memory are kept; the next start wakes it.
#
# Env: BOXD_API_KEY BOXD_REGION BOXD_CLI WORKSPACE_ID
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${WORKSPACE_ID:?}"
boxd_setup

machine_find "$WORKSPACE_ID"
if [ -z "$MACHINE_ID" ]; then
  log "Warning: no machine for workspace $WORKSPACE_ID, nothing to stop"
  exit 0
fi

boxd_cli machine exec "$MACHINE_ID" -- sudo systemctl stop coder-agent < /dev/null \
  || log "Warning: could not stop the Coder agent in $MACHINE_NAME, hibernating anyway"
boxd_cli machine hibernate "$MACHINE_ID" --json < /dev/null > /dev/null \
  || die "could not hibernate machine $MACHINE_NAME ($MACHINE_ID)"
log "hibernated machine $MACHINE_NAME ($MACHINE_ID)"
