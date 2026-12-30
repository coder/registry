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

variable "api_key" {
  type        = string
  description = "Automatio API key, exported as AUTOMATIO_API_KEY. Leave empty to have each user run `automatio login` in the workspace."
  default     = ""
  sensitive   = true
}

variable "cli_version" {
  type        = string
  description = "Version of the Automatio CLI to install, without the leading v."
  default     = "1.1.0"

  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.cli_version))
    error_message = "cli_version must look like 1.1.0."
  }
}

variable "install_cli" {
  type        = bool
  description = "Set to false when the image already has the `automatio` command."
  default     = true
}

variable "download_base_url" {
  type        = string
  description = "Where the release archives and checksums.txt are downloaded from. Point it at a mirror in restricted networks."
  default     = "https://github.com/automatio-co/cli/releases/download"

  validation {
    condition     = can(regex("^https?://[^\\s'\"]+$", var.download_base_url))
    error_message = "download_base_url must be an http or https address without spaces or quotes."
  }
}

variable "install_dir" {
  type        = string
  description = "Folder the command is put in. It must be writable by the workspace user."
  default     = "$HOME/.local/bin"

  validation {
    condition     = can(regex("^[A-Za-z0-9_./$-]+$", var.install_dir))
    error_message = "install_dir may hold letters, digits, and _ . / $ - only."
  }
}

resource "coder_env" "api_key" {
  count    = var.api_key == "" ? 0 : 1
  agent_id = var.agent_id
  name     = "AUTOMATIO_API_KEY"
  value    = var.api_key
}

resource "coder_script" "install" {
  count              = var.install_cli ? 1 : 0
  agent_id           = var.agent_id
  display_name       = "Automatio CLI"
  icon               = "/icon/terminal.svg"
  run_on_start       = true
  start_blocks_login = false
  script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    version  = var.cli_version
    base_url = trimsuffix(var.download_base_url, "/")
    dir      = var.install_dir
  })
}
