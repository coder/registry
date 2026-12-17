terraform {
  required_version = ">= 1.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.13"
    }
  }
}

variable "agent_id" {
  description = "The ID of the Coder agent for the workspace that will install the Runtime Conditions CLI."
  type        = string
}

variable "rc_version" {
  description = "rc-cli release version to install."
  type        = string
  default     = "v0.6.3"

  validation {
    condition     = can(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+$", var.rc_version))
    error_message = "rc_version must be a semantic version such as v0.6.3 or 0.6.3."
  }
}

locals {
  rc_version     = startswith(var.rc_version, "v") ? var.rc_version : "v${var.rc_version}"
  rc_version_raw = trimprefix(local.rc_version, "v")
  sync_name      = "after-certainty-rc-cli-install"
  module_dir     = "$HOME/.coder-modules/after-certainty/rc-cli"

  # Direct coder_script (not coder-utils) so sync completes only after a
  # successful checksum-verified install. Dependents waiting on scripts stay
  # fail-closed when download/checksum/version validation fails.
  install_body = templatefile("${path.module}/scripts/install.sh.tftpl", {
    RC_VERSION     = local.rc_version
    RC_VERSION_RAW = local.rc_version_raw
  })

  install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail

    MODULE_DIR="${local.module_dir}"
    SYNC_NAME="${local.sync_name}"
    mkdir -p "$MODULE_DIR/scripts" "$MODULE_DIR/logs"

    cleanup() {
      local status=$?
      if (( status != 0 )); then
        printf 'rc-cli-coder: sync_complete_skipped_after_failure\n'
      fi
    }
    trap cleanup EXIT

    coder exp sync start "$SYNC_NAME"
    echo -n '${base64encode(local.install_body)}' | base64 -d > "$MODULE_DIR/scripts/install.sh"
    chmod +x "$MODULE_DIR/scripts/install.sh"
    "$MODULE_DIR/scripts/install.sh" 2>&1 | tee "$MODULE_DIR/logs/install.log"
    coder exp sync complete "$SYNC_NAME"
  EOT
}

resource "coder_script" "install" {
  agent_id           = var.agent_id
  display_name       = "RC CLI Install"
  icon               = "/icon/rc-cli.svg"
  script             = local.install_script
  run_on_start       = true
  start_blocks_login = false
}

output "rc_version" {
  description = "rc-cli version installed by the module."
  value       = local.rc_version
}

output "executable_path" {
  description = "Workspace-local path to the installed rc executable."
  value       = "~/.local/bin/rc"
}

output "scripts" {
  description = "Coder synchronization names that complete only after checksum-verified rc-cli installation succeeds."
  value       = [local.sync_name]
}
