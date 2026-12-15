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

variable "t3_version" {
  description = "The T3 Code release to install, for example '0.1.16', or 'latest'. T3 Code changes its CLI between releases, so pin a version you have tested. See https://github.com/pingdotgg/t3code/releases"
  type        = string
  default     = "0.1.16"

  validation {
    condition     = var.t3_version == "latest" || can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$", var.t3_version))
    error_message = "t3_version must be 'latest' or a release version such as '0.1.16'."
  }
}

variable "t3_download_url" {
  description = "The base URL of T3 Code release downloads. The module fetches '<url>/v<version>/t3-<version>-linux-<arch>.tar.gz' and '<url>/v<version>/SHA256SUMS'. Point it at a mirror for restricted networks, with a pinned t3_version."
  type        = string
  default     = "https://github.com/pingdotgg/t3code/releases/download"

  validation {
    condition     = can(regex("^https?://", var.t3_download_url))
    error_message = "t3_download_url must be an http or https URL."
  }
}

variable "install_t3" {
  description = "Whether to download T3 Code. When false, a working `t3` must already be on PATH."
  type        = bool
  default     = true
}

variable "port" {
  description = "The loopback port T3 Code listens on."
  type        = number
  default     = 3773
}

variable "launcher_port" {
  description = "The loopback port of the launcher that signs dashboard users in to T3 Code."
  type        = number
  default     = 3774
}

variable "folder" {
  description = "The directory T3 Code starts in and adds as a project. Defaults to the home directory, which is not added as a project."
  type        = string
  default     = ""
}

variable "data_dir" {
  description = "The T3 Code data directory (T3CODE_HOME), as an absolute path or a path starting with ~/. It holds threads, paired devices, and the T3 Connect sign-in, so keep it on persistent storage. Defaults to ~/.t3."
  type        = string
  default     = ""

  validation {
    condition     = var.data_dir == "" || can(regex("^(/|~/|~$)", var.data_dir))
    error_message = "data_dir must be an absolute path or start with ~/."
  }
}

variable "web_app" {
  description = "Whether to add a dashboard app that opens T3 Code in the browser. Requires a wildcard access URL on the Coder deployment and python3 in the workspace."
  type        = bool
  default     = true
}

variable "slug" {
  description = "The slug of the dashboard app. The module also creates a hidden app named '<slug>-server'."
  type        = string
  default     = "t3-code"

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.slug)) && length(var.slug) <= 25
    error_message = "slug must be lowercase letters, numbers, and single hyphens, at most 25 characters."
  }
}

variable "display_name" {
  description = "The display name of the dashboard app."
  type        = string
  default     = "T3 Code"
}

variable "icon" {
  description = "The icon of the dashboard apps and scripts."
  type        = string
  default     = "https://raw.githubusercontent.com/coder/registry/main/.icons/t3code.png"
}

variable "order" {
  description = "The order of the dashboard app in the workspace's app list."
  type        = number
  default     = null
}

variable "group" {
  description = "The name of a group that the apps belong to."
  type        = string
  default     = null
}

variable "open_in" {
  description = "Where the dashboard app opens. 'tab' opens a new browser tab; 'slim-window' opens a window without browser controls."
  type        = string
  default     = "tab"

  validation {
    condition     = contains(["tab", "slim-window"], var.open_in)
    error_message = "open_in must be 'tab' or 'slim-window'."
  }
}

variable "pair_app" {
  description = "Whether to add a terminal app that pairs the T3 Code desktop or mobile app with this workspace."
  type        = bool
  default     = true
}

variable "connect_app" {
  description = "Whether to add a terminal app that signs this workspace in to T3 Connect."
  type        = bool
  default     = false
}

variable "tailscale_auth_key" {
  description = "A Tailscale auth key. When set, the module runs a rootless Tailscale node and publishes T3 Code to your tailnet with Tailscale Serve. Use a reusable, ephemeral, pre-approved key."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tailscale_hostname" {
  description = "The tailnet hostname of this workspace. Defaults to '<workspace>-<owner>'."
  type        = string
  default     = ""
}

variable "tailscale_version" {
  description = "The Tailscale release to install when tailscale_auth_key is set."
  type        = string
  default     = "1.106.5"
}

variable "tailscale_download_url" {
  description = "The base URL of Tailscale downloads. The module fetches '<url>/tailscale_<version>_<arch>.tgz' and its '.sha256' file. Point it at a mirror for restricted networks."
  type        = string
  default     = "https://pkgs.tailscale.com/stable"

  validation {
    condition     = can(regex("^https?://", var.tailscale_download_url))
    error_message = "tailscale_download_url must be an http or https URL."
  }
}

variable "pre_install_script" {
  description = "A script to run before T3 Code is installed."
  type        = string
  default     = null
}

variable "post_install_script" {
  description = "A script to run after T3 Code is installed and before it starts."
  type        = string
  default     = null
}

data "coder_workspace" "me" {}

data "coder_workspace_owner" "me" {}

locals {
  module_directory = "$HOME/.coder-modules/noahjenkins/t3-code"
  server_slug      = "${var.slug}-server"
  # Whether a key is set is not secret, and keeping it sensitive would make
  # every script, and the scripts output, sensitive.
  tailscale = nonsensitive(var.tailscale_auth_key != "")
  tailscale_hostname = (
    var.tailscale_hostname != ""
    ? var.tailscale_hostname
    : lower("${data.coder_workspace.me.name}-${data.coder_workspace_owner.me.name}")
  )
  t3_home_b64 = base64encode(var.data_dir)

  pair_script = templatefile("${path.module}/scripts/pair.sh.tftpl", {
    PORT           = var.port
    TAILSCALE      = tostring(local.tailscale)
    WORKSPACE_NAME = lower(data.coder_workspace.me.name)
    T3_HOME_B64    = local.t3_home_b64
  })
  connect_script = templatefile("${path.module}/scripts/connect.sh.tftpl", {
    T3_HOME_B64 = local.t3_home_b64
  })

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    INSTALL_T3        = tostring(var.install_t3)
    T3_VERSION        = var.t3_version
    WEB_APP           = tostring(var.web_app)
    TAILSCALE         = tostring(local.tailscale)
    TAILSCALE_VERSION = var.tailscale_version
    T3_DOWNLOAD_URL   = trimsuffix(var.t3_download_url, "/")
    TS_DOWNLOAD_URL   = trimsuffix(var.tailscale_download_url, "/")
    T3_HOME_B64       = local.t3_home_b64
    LAUNCHER_B64      = filebase64("${path.module}/scripts/launcher.py")
    PAIR_B64          = base64encode(local.pair_script)
    CONNECT_B64       = base64encode(local.connect_script)
  })
  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    PORT                   = var.port
    LAUNCHER_PORT          = var.launcher_port
    WEB_APP                = tostring(var.web_app)
    TAILSCALE              = tostring(local.tailscale)
    LAUNCHER_SLUG          = var.slug
    SERVER_SLUG            = local.server_slug
    WORKSPACE_NAME         = lower(data.coder_workspace.me.name)
    OWNER_NAME             = lower(data.coder_workspace_owner.me.name)
    FOLDER_B64             = base64encode(var.folder)
    T3_HOME_B64            = local.t3_home_b64
    TAILSCALE_HOSTNAME_B64 = base64encode(local.tailscale_hostname)
  })
}

resource "coder_env" "t3code_home" {
  count    = var.data_dir != "" ? 1 : 0
  agent_id = var.agent_id
  name     = "T3CODE_HOME"
  value    = var.data_dir
}

# Passed through the environment so the key is never rendered into a script.
resource "coder_env" "tailscale_auth_key" {
  count    = local.tailscale ? 1 : 0
  agent_id = var.agent_id
  name     = "CODER_T3_TAILSCALE_AUTH_KEY"
  value    = var.tailscale_auth_key
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "T3 Code"
  icon                = var.icon
  pre_install_script  = var.pre_install_script
  install_script      = local.install_script
  post_install_script = var.post_install_script
  start_script        = local.start_script
}

# The app users open. The launcher signs the browser in to T3 Code with a
# single-use pairing token, then redirects to the T3 Code app below.
#
# Anyone who can open this app gets full control of T3 Code, which runs
# agents and terminals as the workspace user, so it is shared with the
# workspace owner only.
resource "coder_app" "t3_code" {
  count        = var.web_app ? 1 : 0
  agent_id     = var.agent_id
  slug         = var.slug
  display_name = var.display_name
  icon         = var.icon
  url          = "http://localhost:${var.launcher_port}/"
  subdomain    = true
  share        = "owner"
  open_in      = var.open_in
  order        = var.order
  group        = var.group

  healthcheck {
    url       = "http://localhost:${var.launcher_port}/healthz"
    interval  = 5
    threshold = 12
  }
}

# T3 Code itself. It is hidden because opening it directly skips the
# launcher, and T3 Code then asks for a pairing token.
resource "coder_app" "t3_code_server" {
  count     = var.web_app ? 1 : 0
  agent_id  = var.agent_id
  slug      = local.server_slug
  url       = "http://localhost:${var.port}/"
  subdomain = true
  share     = "owner"
  hidden    = true
}

resource "coder_app" "pair" {
  count        = var.pair_app ? 1 : 0
  agent_id     = var.agent_id
  slug         = "${var.slug}-pair"
  display_name = "${var.display_name}: Pair Device"
  icon         = var.icon
  command      = "bash \"$HOME/.coder-modules/noahjenkins/t3-code/scripts/pair.sh\""
  group        = var.group
}

resource "coder_app" "connect" {
  count        = var.connect_app ? 1 : 0
  agent_id     = var.agent_id
  slug         = "${var.slug}-connect"
  display_name = "${var.display_name}: T3 Connect"
  icon         = var.icon
  command      = "bash \"$HOME/.coder-modules/noahjenkins/t3-code/scripts/connect.sh\""
  group        = var.group
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the coder_script resources this module creates, in run order (pre_install, install, post_install, start). Scripts that were not configured are absent from the list."
  value       = module.coder_utils.scripts
}
