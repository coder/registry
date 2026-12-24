#!/usr/bin/env bash
# Starts the PC, gives it the chosen size, and (re)starts the Coder agent on
# it as a systemd service that runs as the PC's user, pc. Runs on every
# workspace start. If it fails it pauses the PC again, so a failed start does
# not leave it running.
#
# Env: PCPLACE_TOKEN PC_NAME PC_SIZE CODER_INIT_SCRIPT_B64 CODER_AGENT_TOKEN
set -euo pipefail
# shellcheck source=lib.sh
. "$(dirname "$0")/lib.sh"

: "${PC_SIZE:?}" "${CODER_INIT_SCRIPT_B64:?}" "${CODER_AGENT_TOKEN:?}"

pc_state
[ -n "$STATE" ] || die "there is no PC named $PC_NAME: delete this workspace and create a new one"

pause_on_failure() {
  local rc=$?
  if [ "$rc" -ne 0 ]; then
    log "pausing $PC_NAME because the start failed"
    api_retry POST "/v1/pcs/$PC_NAME/pause"
    [ "$CODE" = 200 ] || log "Warning: could not pause $PC_NAME (HTTP $CODE)"
  fi
}
trap pause_on_failure EXIT

if [ "$SIZE" != "$PC_SIZE" ]; then
  log "changing $PC_NAME from $SIZE to $PC_SIZE"
  api POST "/v1/pcs/$PC_NAME/resize" "{\"size\":\"$PC_SIZE\"}" "$PC_NAME-$$-$RANDOM$RANDOM"
  case "$CODE" in
    2*) ;;
    *) fail "could not change the size of $PC_NAME" ;;
  esac
fi

settle
if [ "$STATE" = paused ]; then
  api_retry POST "/v1/pcs/$PC_NAME/start"
  case "$CODE" in
    2*) ;;
    *) fail "could not start $PC_NAME" ;;
  esac
  settle
fi

# KillMode=process: a stop ends the agent only. What it started (a dev server,
# tmux) stays in the PC's memory while it is paused, and carries on after.
remote=$(
  cat << REMOTE
set -euo pipefail
install -d -m 0755 /opt/coder-agent
echo '$CODER_INIT_SCRIPT_B64' | base64 -d > /opt/coder-agent/init.sh
chmod 0755 /opt/coder-agent/init.sh
umask 077
printf 'CODER_AGENT_TOKEN=%s\n' '$CODER_AGENT_TOKEN' > /etc/coder-agent.env
umask 022
cat > /etc/systemd/system/coder-agent.service << 'UNIT'
[Unit]
Description=Coder agent
After=network-online.target
Wants=network-online.target

[Service]
User=pc
WorkingDirectory=/home/pc
Environment=HOME=/home/pc DISPLAY=:1
EnvironmentFile=/etc/coder-agent.env
ExecStart=/bin/bash /opt/coder-agent/init.sh
KillMode=process
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable coder-agent > /dev/null 2>&1
systemctl restart coder-agent
echo coder-agent-started
REMOTE
)

# The script holds the agent token, so it travels as the command's input and
# not on a command line. Base64 needs no escaping in JSON.
stdin=$(printf '%s' "$remote" | base64 | tr -d '\n')
api_retry POST "/v1/pcs/$PC_NAME/exec" \
  "{\"command\":\"base64 -d | sudo bash\",\"timeout\":60,\"stdin\":\"$stdin\"}" "$PC_NAME-$$-$RANDOM$RANDOM"
[ "$CODE" = 200 ] || fail "could not run commands on $PC_NAME"
case "$BODY" in
  *coder-agent-started*) ;;
  *) die "could not start the Coder agent on $PC_NAME: $(json_field stderr)" ;;
esac
log "started the Coder agent on $PC_NAME ($PC_SIZE)"
