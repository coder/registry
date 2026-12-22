terraform {
  required_version = ">= 1.3"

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

variable "install" {
  description = "Download and install the worker. Set to false when the image already provides linear-local-coding-worker."
  type        = bool
  default     = true
}

variable "channel" {
  description = "Linear release channel to install the worker from."
  type        = string
  default     = "prod"

  validation {
    condition     = contains(["alpha", "beta", "prod"], var.channel)
    error_message = "channel must be one of alpha, beta, or prod."
  }
}

variable "folders" {
  description = "Folders that Linear coding sessions may read and change. Entries must be absolute paths or start with \"~/\"."
  type        = list(string)
  default     = ["~/"]

  validation {
    condition     = alltrue([for f in var.folders : startswith(f, "/") || startswith(f, "~/")])
    error_message = "folders entries must be absolute paths or start with \"~/\"."
  }
}

variable "releases_url" {
  description = "Base URL of the Linear local coding worker releases. Point it at a mirror of releases.linear.app/local-coding-worker if workspaces cannot reach Linear directly; the manifest signature is still verified."
  type        = string
  default     = "https://releases.linear.app/local-coding-worker"
}

variable "icon" {
  description = "Icon shown for the module's scripts in the Coder UI."
  type        = string
  default     = "/icon/linear.svg"
}

variable "order" {
  description = "Position of the Linear app among the workspace's apps."
  type        = number
  default     = null
}

variable "group" {
  description = "Name of the app group the Linear app belongs to."
  type        = string
  default     = null
}

variable "pre_install_script" {
  description = "Custom script to run before installing the Linear coding worker."
  type        = string
  default     = null
}

variable "post_install_script" {
  description = "Custom script to run after installing the Linear coding worker."
  type        = string
  default     = null
}

locals {
  module_directory = "$HOME/.coder-modules/coder-labs/linear-coding-worker"

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_CHANNEL      = var.channel
    ARG_INSTALL      = tostring(var.install)
    ARG_DOWNLOAD_DIR = "${local.module_directory}/downloads"
    ARG_FOLDERS      = base64encode(jsonencode(var.folders))
    ARG_RELEASES_URL = trimsuffix(var.releases_url, "/")
  })
  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_LOG_FILE = "${local.module_directory}/logs/worker.log"
    ARG_PID_FILE = "${local.module_directory}/worker.pid"
  })
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "Linear"
  icon                = var.icon
  pre_install_script  = var.pre_install_script
  install_script      = local.install_script
  post_install_script = var.post_install_script
  start_script        = local.start_script
}

resource "coder_app" "login" {
  agent_id     = var.agent_id
  slug         = "linear"
  display_name = "Linear"
  icon         = var.icon
  order        = var.order
  group        = var.group
  command      = "bash -c \"$(echo ${base64encode(templatefile("${path.module}/scripts/login.sh.tftpl", {}))} | base64 -d)\""
}

output "scripts" {
  description = "Ordered list of coder exp sync names produced by this module, in run order."
  value       = module.coder_utils.scripts
}
