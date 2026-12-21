#!/usr/bin/env bash
set -uo pipefail

# shellcheck source=/dev/null
. "$HOME/.coder-modules/noahjenkins/t3-code/env.sh"

echo "Sign this workspace in to T3 Connect so the T3 Code apps can reach it from anywhere."
echo
t3 connect --headless
echo
read -r -p "Press Enter to close." _
