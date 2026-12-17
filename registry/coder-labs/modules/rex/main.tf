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
  description = "The ID of a Coder agent."
  type        = string
}

variable "rex_version" {
  description = "The Rex version to install. Use a version pinned by this module, or \"latest\" for the newest release on var.channel. Any other version needs download_url."
  type        = string
  default     = "1.0.2-preview.3"
  validation {
    condition     = can(regex("^[0-9A-Za-z.+-]+$", var.rex_version))
    error_message = "rex_version can only contain letters, digits, dots, plus signs, and dashes."
  }
}

variable "channel" {
  description = "The Rex release channel to use when rex_version is \"latest\"."
  type        = string
  default     = "stable"
  validation {
    condition     = contains(["stable", "preview", "snapshot"], var.channel)
    error_message = "channel must be one of: stable, preview, snapshot."
  }
}

variable "install_rex" {
  description = "Download and install Rex. Set to false when the image already has `rex` on the PATH; the module then uses that one."
  type        = bool
  default     = true
}

variable "download_url" {
  description = "A URL to a rex-linux-<arch>.tar.gz archive, for example from an internal mirror. Overrides rex_version and channel."
  type        = string
  default     = ""
}

variable "download_sha256" {
  description = "The SHA-256 of the archive at download_url. When empty, the archive is not verified."
  type        = string
  default     = ""
}

variable "skill_agents" {
  description = "The agents to set up with `rex skill setup` (claude, codex, opencode, pi). When empty, Rex sets up the agents it finds in the workspace."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for a in var.skill_agents : contains(["claude", "codex", "opencode", "pi"], a)])
    error_message = "skill_agents can only contain: claude, codex, opencode, pi."
  }
}

variable "setup_skill" {
  description = "Run `rex skill setup`, so agent CLIs can use Rex and Claude Code resumes after a restart."
  type        = bool
  default     = true
}

variable "restore" {
  description = "Restore the saved sessions when the Rex server starts."
  type        = bool
  default     = true
}

variable "pair_phone" {
  description = "Add a Pair phone app that runs `rex pair` in the web terminal, so Rex for iPhone and iPad can pair with the workspace through Rex's relays. Needs a Rex build with pairing (1.0.2-preview.3 or later)."
  type        = bool
  default     = true
}

variable "order" {
  description = "The order of the Pair phone app in the workspace UI."
  type        = number
  default     = null
}

variable "group" {
  description = "The group of the Pair phone app in the workspace UI."
  type        = string
  default     = null
}

variable "pre_install_script" {
  description = "A script to run before Rex is installed."
  type        = string
  default     = null
}

variable "post_install_script" {
  description = "A script to run after Rex is installed, before the Rex server starts."
  type        = string
  default     = null
}

data "coder_workspace" "me" {
  lifecycle {
    precondition {
      condition     = !var.install_rex || var.download_url != "" || var.rex_version == "latest" || contains(keys(local.pinned), var.rex_version)
      error_message = "rex_version \"${var.rex_version}\" is not pinned by this module. Use \"latest\", a pinned version (${join(", ", keys(local.pinned))}), or set download_url."
    }
  }
}

locals {
  icon       = "/icon/rex.svg"
  module_dir = "$HOME/.coder-modules/coder-labs/rex"
  # Release commits and archive checksums from https://blob.superlogical.com/api/releases/rex/<channel>.
  pinned = {
    "1.0.2-preview.3" = {
      channel = "preview"
      pairing = true
      commit  = "b74a3a36ea94fa14b30a6891bec2f6f7016a647d"
      sha256 = {
        "amd64"      = "b60c93aea4073f28208ea5fedc09d151e5b949c677b26930eb3b20ce37af6dd9"
        "arm64"      = "0342446fd7defbb69950a6ce10360642bae632931e67a04378e0ae598cfd54c9"
        "amd64-musl" = "faa034077ad72d73d657dcc863237a9b11bdb5a3ae035aeaafbc2a9a817fe0b4"
        "arm64-musl" = "1c075ccb320c7fc9d12141b2bf11e539d044301a6989535ddc00bafc6f4c6c41"
      }
    }
    "1.0.1" = {
      channel = "stable"
      pairing = false
      commit  = "fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0"
      sha256 = {
        "amd64"      = "5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac"
        "arm64"      = "8668f9a895c444e18c6df83094e290cdb920c5ae7cbc92eb4d3e12fc10d05cea"
        "amd64-musl" = "44ea2a029634a49a3142dea7227083b9f811277df3987a1a367d9e1a85d84fb7"
        "arm64-musl" = "771ed5ca4d622cea9b92ad0d7e68a16f56248ad558dc9ec18f15a560b9537d49"
      }
    }
  }
  pinned_release = lookup(local.pinned, var.rex_version, null)
  # With a mirror or the image's own rex the build is unknown, so let it pair. The stable channel has no release with
  # pairing yet (1.0.1); change this when Superlogical ships 1.0.2 as stable.
  can_pair = (
    !var.install_rex || var.download_url != "" ? true :
    local.pinned_release != null ? local.pinned_release.pairing :
    var.channel != "stable"
  )

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_VERSION         = var.rex_version
    ARG_CHANNEL         = var.channel
    ARG_PINNED_CHANNEL  = local.pinned_release == null ? "" : local.pinned_release.channel
    ARG_PINNED_COMMIT   = local.pinned_release == null ? "" : local.pinned_release.commit
    ARG_PINNED_SHA256   = local.pinned_release == null ? "" : join(" ", [for k, v in local.pinned_release.sha256 : "${k}=${v}"])
    ARG_DOWNLOAD_URL    = base64encode(var.download_url)
    ARG_DOWNLOAD_SHA256 = base64encode(var.download_sha256)
    ARG_INSTALL_REX     = tostring(var.install_rex)
  })
  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_SETUP_SKILL    = tostring(var.setup_skill)
    ARG_SKILL_AGENTS   = join(" ", var.skill_agents)
    ARG_RESTORE        = tostring(var.restore)
    ARG_WORKSPACE_HOST = "${data.coder_workspace.me.name}.coder"
    ARG_PAIR_PHONE     = tostring(var.pair_phone)
  })
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_dir
  display_name_prefix = "Rex"
  icon                = local.icon
  pre_install_script  = var.pre_install_script
  install_script      = local.install_script
  post_install_script = var.post_install_script
  start_script        = local.start_script
}

resource "coder_app" "pair_phone" {
  count        = var.pair_phone ? 1 : 0
  agent_id     = var.agent_id
  slug         = "rex-pair"
  display_name = "Pair phone"
  icon         = local.icon
  order        = var.order
  group        = var.group
  # The pairing link works until this command exits, so closing the terminal closes it.
  command = "\"$HOME/.local/bin/rex\" pair --name ${data.coder_workspace.me.name}"

  lifecycle {
    precondition {
      condition     = local.can_pair
      error_message = "This Rex build cannot pair a phone. Use rex_version \"1.0.2-preview.3\" or later (or channel \"preview\" with \"latest\"), or set pair_phone = false."
    }
  }
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the coder_script resources this module creates, in run order (pre_install, install, post_install, start). Scripts that were not configured are absent from the list."
  value       = module.coder_utils.scripts
}
