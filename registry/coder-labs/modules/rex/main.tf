terraform {
  required_version = ">= 1.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.5"
    }
  }
}

variable "agent_id" {
  type        = string
  description = "The ID of a Coder agent."
}

variable "rex_version" {
  type        = string
  description = "The Rex version to install. Use a version pinned by this module, or \"latest\" for the newest release on var.channel. Any other version needs download_url."
  default     = "1.0.1"
}

variable "channel" {
  type        = string
  description = "The Rex release channel to use when rex_version is \"latest\"."
  default     = "stable"
  validation {
    condition     = contains(["stable", "preview", "snapshot"], var.channel)
    error_message = "channel must be one of: stable, preview, snapshot."
  }
}

variable "download_url" {
  type        = string
  description = "A URL to a rex-linux-<arch>.tar.gz archive, for example from an internal mirror. Overrides rex_version and channel."
  default     = ""
}

variable "download_sha256" {
  type        = string
  description = "The SHA-256 of the archive at download_url. When empty, the archive is not verified."
  default     = ""
}

variable "skill_agents" {
  type        = list(string)
  description = "The agents to set up with `rex skill setup` (claude, codex, opencode, pi). When empty, Rex sets up the agents it finds in the workspace."
  default     = []
  validation {
    condition     = alltrue([for a in var.skill_agents : contains(["claude", "codex", "opencode", "pi"], a)])
    error_message = "skill_agents can only contain: claude, codex, opencode, pi."
  }
}

variable "setup_skill" {
  type        = bool
  description = "Run `rex skill setup`, so agent CLIs can use Rex and Claude Code resumes after a restart."
  default     = true
}

variable "restore" {
  type        = bool
  description = "Restore the saved sessions when the Rex server starts."
  default     = true
}

data "coder_workspace" "me" {}

locals {
  # Release commits and archive checksums from https://blob.superlogical.com/api/releases/rex/stable.
  pinned = {
    "1.0.1" = {
      commit = "fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0"
      sha256 = {
        "amd64"      = "5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac"
        "arm64"      = "8668f9a895c444e18c6df83094e290cdb920c5ae7cbc92eb4d3e12fc10d05cea"
        "amd64-musl" = "44ea2a029634a49a3142dea7227083b9f811277df3987a1a367d9e1a85d84fb7"
        "arm64-musl" = "771ed5ca4d622cea9b92ad0d7e68a16f56248ad558dc9ec18f15a560b9537d49"
      }
    }
  }
  pinned_release = lookup(local.pinned, var.rex_version, null)
}

resource "coder_script" "rex" {
  agent_id     = var.agent_id
  display_name = "Rex"
  icon         = "https://raw.githubusercontent.com/coder/registry/main/.icons/rex.svg"
  script = templatefile("${path.module}/run.sh", {
    VERSION         = var.rex_version,
    CHANNEL         = var.channel,
    PINNED_COMMIT   = local.pinned_release == null ? "" : local.pinned_release.commit,
    PINNED_SHA256   = local.pinned_release == null ? "" : join(" ", [for k, v in local.pinned_release.sha256 : "${k}=${v}"]),
    DOWNLOAD_URL    = var.download_url,
    DOWNLOAD_SHA256 = var.download_sha256,
    SETUP_SKILL     = var.setup_skill,
    SKILL_AGENTS    = join(" ", var.skill_agents),
    RESTORE         = var.restore,
    WORKSPACE_HOST  = "${data.coder_workspace.me.name}.coder",
  })
  run_on_start = true

  lifecycle {
    precondition {
      condition     = var.download_url != "" || var.rex_version == "latest" || local.pinned_release != null
      error_message = "rex_version \"${var.rex_version}\" is not pinned by this module. Use \"latest\", a pinned version (${join(", ", keys(local.pinned))}), or set download_url."
    }
  }
}
