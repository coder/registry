terraform {
  required_version = ">= 1.9"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.13"
    }
  }
}

data "coder_workspace" "me" {}

variable "agent_id" {
  description = "The ID of a Coder agent."
  type        = string
}

variable "accept_agreement" {
  description = "Set to true to confirm acceptance of the Grip EULA (https://gripui.com/eula). Nothing is downloaded until true."
  type        = bool
  default     = false
}

variable "license_key" {
  description = "Grip license key, separate from the BrowserBox license. Injected with coder_env as GRIP_LICENSE_KEY, so it is stored in Terraform state and every workspace process can read it. Mutually exclusive with license_key_file."
  type        = string
  default     = ""
  sensitive   = true

  validation {
    condition     = var.license_key == "" || can(regex("^[A-Za-z0-9_-]+$", var.license_key))
    error_message = "license_key must contain only letters, digits, hyphens and underscores."
  }
}

variable "license_key_file" {
  description = "Absolute workspace path to a file containing the Grip license key. Mutually exclusive with license_key."
  type        = string
  default     = ""

  validation {
    condition     = var.license_key_file == "" || can(regex("^/[^\\s'\"]+$", var.license_key_file))
    error_message = "license_key_file must be empty or an absolute path without whitespace or quotes."
  }

  validation {
    condition     = !(nonsensitive(var.license_key != "") && var.license_key_file != "")
    error_message = "license_key and license_key_file are mutually exclusive; provide only one."
  }
}

variable "container_name" {
  description = "Name of the BrowserBox container. Must match container_name of the browserbox module."
  type        = string
  default     = "browserbox"

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_.-]*$", var.container_name))
    error_message = "container_name must start with an alphanumeric character and contain only alphanumeric, underscore, dot, or hyphen characters."
  }
}

variable "port" {
  description = "Main port of BrowserBox. Must match port of the browserbox module. Grip attaches to the engine port, port + 1, on the container's own address."
  type        = number
  default     = 8080

  validation {
    condition     = var.port >= 1 && var.port < 65535 && floor(var.port) == var.port
    error_message = "port must be an integer between 1 and 65534 (Grip uses port + 1)."
  }
}

variable "docker_host" {
  description = "Optional DOCKER_HOST. Must match docker_host of the browserbox module. The container's address has to be reachable from the workspace, which is not the case with rootless Docker."
  type        = string
  default     = ""

  validation {
    condition     = var.docker_host == "" || can(regex("^[^\\s'\"]+$", var.docker_host))
    error_message = "docker_host must be empty or a URI without whitespace or quotes."
  }
}

variable "connect_timeout" {
  description = "Seconds to wait at workspace start for BrowserBox to come up and accept Grip. The first start includes the BrowserBox image pull."
  type        = number
  default     = 600

  validation {
    condition     = var.connect_timeout >= 1 && floor(var.connect_timeout) == var.connect_timeout
    error_message = "connect_timeout must be a whole number of seconds, at least 1."
  }
}

variable "per_workspace_machine_id" {
  description = "Give each workspace its own /etc/machine-id, derived from the Coder workspace id and the same on every start, so that each workspace is its own Grip activation. Replaces an id that came with the image; needs root or passwordless sudo. Set to false to keep an existing id."
  type        = bool
  default     = true
}

variable "download_url" {
  description = "URL of the gripui Linux x86_64 release archive. Override together with download_sha256 to use a mirror or another version."
  type        = string
  default     = "https://github.com/DO-SAY-GO/gripui/releases/download/v6.5.3/gripui-linux-x64.tar.gz"

  validation {
    condition     = can(regex("^https?://[^\\s'\"]+$", var.download_url))
    error_message = "download_url must be an http(s) URL without whitespace or quotes."
  }
}

variable "download_sha256" {
  description = "SHA-256 of the archive at download_url. The install fails if it does not match."
  type        = string
  default     = "5cdd46a33970474b535ab6f281f91b9f026d9846b6921482c3852960ac62aa89"

  validation {
    condition     = can(regex("^[0-9a-f]{64}$", var.download_sha256))
    error_message = "download_sha256 must be 64 lowercase hexadecimal characters."
  }
}

variable "icon" {
  description = "The icon for the module's scripts in the Coder dashboard."
  type        = string
  default     = "/icon/browserbox.svg"
}

locals {
  module_directory = "$HOME/.coder-modules/dosaygo/browserbox-grip"
  has_license_key  = nonsensitive(var.license_key != "") || var.license_key_file != ""

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_ACCEPT_AGREEMENT = tostring(var.accept_agreement)
    ARG_URL              = var.download_url
    ARG_SHA256           = var.download_sha256
  })

  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_CONTAINER_NAME           = var.container_name
    ARG_PORT                     = tostring(var.port)
    ARG_DOCKER_HOST              = var.docker_host
    ARG_LICENSE_KEY_FILE         = var.license_key_file
    ARG_CONNECT_TIMEOUT          = tostring(var.connect_timeout)
    ARG_WORKSPACE_ID             = data.coder_workspace.me.id
    ARG_PER_WORKSPACE_MACHINE_ID = tostring(var.per_workspace_machine_id)
  })

  stop_script = templatefile("${path.module}/scripts/stop.sh.tftpl", {
    ARG_DEACTIVATE = tostring(local.has_license_key)
  })
}

resource "coder_env" "license_key" {
  count    = nonsensitive(var.license_key != "") ? 1 : 0
  agent_id = var.agent_id
  name     = "GRIP_LICENSE_KEY"
  value    = var.license_key
}

resource "coder_script" "stop" {
  agent_id     = var.agent_id
  display_name = "Grip: stop"
  icon         = var.icon
  run_on_stop  = true
  timeout      = 60
  script       = local.stop_script
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "Grip"
  icon                = var.icon
  install_script      = local.install_script
  start_script        = local.start_script
}

output "mcp" {
  description = "MCP server configuration for Grip as JSON, in the format the mcp input of the coder/claude-code module takes."
  value = jsonencode({
    mcpServers = {
      gripui = {
        command = "gripui"
        args    = ["mcp"]
      }
    }
  })
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the Grip install and start scripts."
  value       = module.coder_utils.scripts
}
