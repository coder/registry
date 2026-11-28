#!/usr/bin/env bash
# Wakes the machine and (re)starts the Coder agent in it as a systemd service
# that runs as the machine's user, boxd. Runs on every workspace start.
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

boxd_cli machine wake "$MACHINE_ID" --json < /dev/null > /dev/null \
  || die "could not wake machine $MACHINE_NAME ($MACHINE_ID)"
wait_for_exec "$MACHINE_ID"

# The agent token travels on stdin, never on a command line.
boxd_cli machine exec "$MACHINE_ID" -- sudo bash -s << REMOTE || die "could not start the Coder agent in $MACHINE_NAME"
set -euo pipefail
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
REMOTE
log "started the Coder agent in $MACHINE_NAME ($MACHINE_ID)"
