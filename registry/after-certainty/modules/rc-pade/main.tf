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
  description = "The ID of the Coder agent for the workspace that will install rc-pade."
  type        = string
}

variable "rc_pade_version" {
  description = "rc-pade release version to install."
  type        = string
  default     = "v0.1.0"

  validation {
    condition     = can(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+$", var.rc_pade_version))
    error_message = "rc_pade_version must be a semantic version such as v0.1.0 or 0.1.0."
  }
}

variable "rc_pade_archive_sha256" {
  description = "Optional independently trusted SHA-256 digest of the release archive for the workspace architecture. Empty uses the publisher's release checksum."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = var.rc_pade_archive_sha256 == "" || can(regex("^[a-fA-F0-9]{64}$", var.rc_pade_archive_sha256))
    error_message = "rc_pade_archive_sha256 must be empty or a 64-character hexadecimal SHA-256 digest."
  }
}

locals {
  rc_pade_version = startswith(var.rc_pade_version, "v") ? var.rc_pade_version : "v${var.rc_pade_version}"
  sync_name       = "after-certainty-rc-pade-install"
  module_dir      = "$HOME/.coder-modules/after-certainty/rc-pade"

  # Direct coder_script (not coder-utils) so sync completes only after a
  # successful checksum-verified install. Bindings dependents wait on scripts.
  install_body = templatefile("${path.module}/scripts/install.sh.tftpl", {
    RC_PADE_VERSION        = local.rc_pade_version
    RC_PADE_ARCHIVE_SHA256 = lower(var.rc_pade_archive_sha256)
  })

  install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail

    MODULE_DIR="${local.module_dir}"
    SYNC_NAME="${local.sync_name}"

    for command in coder mkdir base64 chmod tee; do
      if ! command -v "$command" > /dev/null 2>&1; then
        printf 'rc-pade-coder: required command not found: %s\n' "$command" >&2
        exit 1
      fi
    done

    mkdir -p "$MODULE_DIR/scripts" "$MODULE_DIR/logs"

    cleanup() {
      local status=$?
      if (( status != 0 )); then
        printf 'rc-pade-coder: sync_complete_skipped_after_failure\n'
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
  display_name       = "rc-pade Install"
  icon               = "/icon/rc-pade.svg"
  script             = local.install_script
  run_on_start       = true
  start_blocks_login = false
}

output "rc_pade_version" {
  description = "rc-pade version installed by the module."
  value       = local.rc_pade_version
}

output "executable_path" {
  description = "Home-relative path to the installed workspace executable. Expand ~/ to the workspace user's home before passing the path to an exec API."
  value       = "~/.local/bin/rc-pade"
}

output "rc_pade_command" {
  description = "Home-relative command path for rc-pade-bindings, which expands ~/ in the workspace."
  value       = "~/.local/bin/rc-pade"
}

output "scripts" {
  description = "Coder synchronization names that complete only after checksum-verified rc-pade installation succeeds. Pass these to bindings prerequisite_scripts."
  value       = [local.sync_name]
}
