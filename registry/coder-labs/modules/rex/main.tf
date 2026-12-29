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

variable "pairing" {
  description = "How Rex on a phone or another machine reaches the workspace, besides Coder SSH: \"relay\" (`rex pair`, through Rex's relays) and \"tailscale\" (an embedded Tailscale node on your tailnet). Each one adds an app to pair a device. Empty for Coder SSH only. Relay pairing needs Rex 1.0.2-preview.3 or later."
  type        = list(string)
  default     = ["relay"]
  validation {
    condition     = alltrue([for m in var.pairing : contains(["relay", "tailscale"], m)]) && length(distinct(var.pairing)) == length(var.pairing)
    error_message = "pairing can only contain \"relay\" and \"tailscale\", each once."
  }
}

variable "tailscale_hostname" {
  description = "The tailnet device name of the workspace's Rex node, with \"tailscale\" in pairing. Defaults to <owner>-<workspace>."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^[a-z0-9-]*$", var.tailscale_hostname)) && length(var.tailscale_hostname) <= 63
    error_message = "tailscale_hostname can only contain lowercase letters, digits, and dashes, up to 63 characters."
  }
}

variable "tailscale_auth_key" {
  description = "A one-time Tailscale auth key, so the Rex node joins your tailnet without a browser sign-in. Only the first start needs it: Rex keeps the node's identity in its state. Without it, the Pair over Tailscale app shows a sign-in link."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tailscale_control_url" {
  description = "A Tailscale control server for the Rex node, such as Headscale. Empty for Tailscale's own."
  type        = string
  default     = ""
}

variable "tailscale_tags" {
  description = "ACL tags (tag:name) the Rex node advertises when it joins the tailnet."
  type        = list(string)
  default     = []
  validation {
    condition     = alltrue([for t in var.tailscale_tags : can(regex("^tag:[A-Za-z0-9-]+$", t))])
    error_message = "Each tailscale_tags entry must look like tag:name."
  }
}

variable "tailscale_allow_tailnet_members" {
  description = "Let any tailnet member that your ACLs allow reach Rex, not only the node's owner. Gives them a shell as the workspace user."
  type        = bool
  default     = false
}

variable "server_env" {
  description = "Environment variables the start script passes to the Rex server with `--env`, so Rex sessions get them as `coder ssh` sessions do. Each entry is a name, or a prefix that ends in `*`. Rex passes only the names, so values stay out of the process list."
  type        = list(string)
  default     = ["PATH", "CODER_*", "GIT_*"]
  validation {
    condition     = alltrue([for e in var.server_env : can(regex("^[A-Za-z_][A-Za-z0-9_]*\\*?$", e))])
    error_message = "Each server_env entry must be a variable name, or a name prefix that ends in *, such as GIT_*."
  }
}

variable "start_command_prefix" {
  description = "A command and its arguments to run `rex server start` under, such as `systemd-run --user --scope ... --`. The server and its sessions then run there instead of in the Coder agent's process tree. Empty to run `rex server start` directly."
  type        = list(string)
  default     = []
}

variable "order" {
  description = "The order of the pairing apps in the workspace UI."
  type        = number
  default     = null
}

variable "group" {
  description = "The group of the pairing apps in the workspace UI."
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

data "coder_workspace_owner" "me" {}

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
    ARG_PAIR_RELAY     = tostring(contains(var.pairing, "relay"))
    ARG_TAILSCALE      = tostring(contains(var.pairing, "tailscale"))
    ARG_TS_HOSTNAME    = local.tailscale_hostname
    ARG_TS_CONTROL_URL = base64encode(var.tailscale_control_url)
    ARG_TS_TAGS        = join(" ", var.tailscale_tags)
    ARG_TS_ALLOW_ALL   = tostring(var.tailscale_allow_tailnet_members)
    ARG_SERVER_ENV     = join(" ", var.server_env)
    ARG_START_PREFIX   = join(" ", [for a in var.start_command_prefix : base64encode(a)])
    ARG_MODULE_DIR     = local.module_dir
  })
  tailscale_hostname = var.tailscale_hostname != "" ? var.tailscale_hostname : trimsuffix(substr(lower(replace("${data.coder_workspace_owner.me.name}-${data.coder_workspace.me.name}", "/[^a-zA-Z0-9-]/", "-")), 0, 63), "-")
  tailscale_pair     = templatefile("${path.module}/scripts/tailscale-pair.sh.tftpl", {})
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

# Read by the start script, so the key is not in the script text.
resource "coder_env" "tailscale_auth_key" {
  count    = contains(var.pairing, "tailscale") && var.tailscale_auth_key != "" ? 1 : 0
  agent_id = var.agent_id
  name     = "REX_TAILSCALE_AUTH_KEY"
  value    = var.tailscale_auth_key
}

resource "coder_app" "pair_phone" {
  count        = contains(var.pairing, "relay") ? 1 : 0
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
      error_message = "This Rex build cannot pair through Rex's relays. Use rex_version \"1.0.2-preview.3\" or later (or channel \"preview\" with \"latest\"), or take \"relay\" out of pairing."
    }
  }
}

resource "coder_app" "pair_tailscale" {
  count        = contains(var.pairing, "tailscale") ? 1 : 0
  agent_id     = var.agent_id
  slug         = "rex-tailscale"
  display_name = "Pair over Tailscale"
  icon         = "/icon/tailscale.svg"
  order        = var.order
  group        = var.group
  command      = "bash -c \"$(echo ${base64encode(local.tailscale_pair)} | base64 -d)\""
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the coder_script resources this module creates, in run order (pre_install, install, post_install, start). Scripts that were not configured are absent from the list."
  value       = module.coder_utils.scripts
}
