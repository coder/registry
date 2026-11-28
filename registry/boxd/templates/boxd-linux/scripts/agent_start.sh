#!/usr/bin/env bash
# Wakes the machine and (re)starts the Coder agent in it as a systemd service
# that runs as the machine's user, boxd. Runs on every workspace start. If it
# fails after finding the machine, it hibernates the machine again so a failed
# start does not leave it running.
#
# Env: BOXD_API_KEY BOXD_REGION BOXD_CLI WORKSPACE_ID
#      CODER_INIT_SCRIPT_B64 CODER_AGENT_TOKEN
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${WORKSPACE_ID:?}" "${CODER_INIT_SCRIPT_B64:?}" "${CODER_AGENT_TOKEN:?}"
boxd_setup

machine_find "$WORKSPACE_ID"
[ -n "$MACHINE_ID" ] || die "no machine for workspace $WORKSPACE_ID in $BOXD_REGION"

hibernate_on_failure() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    log "hibernating $MACHINE_NAME because the start failed"
    boxd_cli machine hibernate "$MACHINE_ID" --json < /dev/null > /dev/null \
      || log "Warning: could not hibernate $MACHINE_NAME ($MACHINE_ID)"
  fi
}
trap hibernate_on_failure EXIT

boxd_cli machine wake "$MACHINE_ID" --json < /dev/null > /dev/null \
  || log "Warning: could not wake $MACHINE_NAME, the next command wakes it"
wait_for_exec "$MACHINE_ID"

# The agent token travels on stdin, never on a command line. The script runs
# only if it arrives whole: main is called on its last lines, and it prints a
# marker this side checks for.
out=$(
  boxd_cli machine exec "$MACHINE_ID" -- sudo bash -s << REMOTE
set -euo pipefail
main() {
  install -d -m 0755 /opt/coder-agent
  echo '$CODER_INIT_SCRIPT_B64' | base64 -d > /opt/coder-agent/init.sh
  chmod 0755 /opt/coder-agent/init.sh
  umask 077
  printf 'CODER_AGENT_TOKEN=%s\n' '$CODER_AGENT_TOKEN' > /etc/coder-agent.env
  cat > /etc/systemd/system/coder-agent.service << 'UNIT'
[Unit]
Description=Coder agent
After=network-online.target
Wants=network-online.target

[Service]
User=boxd
WorkingDirectory=/home/boxd
Environment=HOME=/home/boxd
EnvironmentFile=/etc/coder-agent.env
ExecStart=/bin/bash /opt/coder-agent/init.sh
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable coder-agent > /dev/null 2>&1
  systemctl restart coder-agent
  echo coder-agent-started
}
main
REMOTE
) || die "could not start the Coder agent in $MACHINE_NAME"
case "$out" in
  *coder-agent-started*) ;;
  *) die "the agent setup in $MACHINE_NAME did not finish" ;;
esac
log "started the Coder agent in $MACHINE_NAME ($MACHINE_ID)"
