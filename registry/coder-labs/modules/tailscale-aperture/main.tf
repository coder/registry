terraform {
  required_version = ">= 1.9"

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

variable "tailscale_auth_key" {
  description = "Tailscale auth key the Aperture bridge uses to join the tailnet. Only needed on the first start: the bridge keeps its node state in ~/.config/aperture/bridges/. Takes precedence over tailscale_external_auth_id. When both are empty, the bridge prints a Tailscale login URL and the start script shows it."
  type        = string
  default     = ""
  sensitive   = true
}

variable "tailscale_external_auth_id" {
  description = "ID of a Coder external auth provider for a Tailscale OAuth app with the auth_keys:create:once scope. On the first start, the bridge joins the tailnet with the one-time key from the workspace owner's Tailscale login in Coder, so the device belongs to the owner instead of the key's creator. The template must declare a coder_external_auth data source with this ID. Ignored when tailscale_auth_key is set."
  type        = string
  default     = ""

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]*$", var.tailscale_external_auth_id))
    error_message = "tailscale_external_auth_id must be an external auth provider ID: letters, digits, '.', '_', and '-'."
  }
}

variable "unlink_after_join" {
  description = "With tailscale_external_auth_id: after the bridge joins, remove the owner's Tailscale link in Coder. Tailscale rejects the one-time key after its first use, but Coder keeps handing it out until it expires (1 hour), so without this a second new workspace in that hour fails to join. With it, that workspace asks the owner to log in with Tailscale again. To call the Coder API, the start script carries the owner's session token; set this to false to leave the token out."
  type        = bool
  default     = true
}

variable "aperture_url" {
  description = "URL of the Aperture gateway on the tailnet, as the bridge reaches it (for example http://ai with MagicDNS)."
  type        = string
  default     = "http://ai"

  validation {
    condition     = can(regex("^https?://[^\\s'\"]+$", var.aperture_url))
    error_message = "aperture_url must be an http:// or https:// URL without spaces or quotes."
  }
}

variable "aperture_version" {
  description = "Aperture CLI release tag to install, for example v0.1.5. The install script verifies the download against the release checksums."
  type        = string
  default     = "v0.1.5"

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.aperture_version))
    error_message = "aperture_version must be a release tag such as v0.1.5."
  }
}

variable "install_aperture" {
  description = "Whether to install the Aperture CLI. Set to false when the image already has it in install_dir or on PATH."
  type        = bool
  default     = true
}

variable "install_dir" {
  description = "Directory the Aperture CLI is installed to, and looked up in. Must be writable by the workspace user; no root is needed for the default."
  type        = string
  default     = "$HOME/.local/bin"

  validation {
    condition     = can(regex("^[^\\s'\"]+$", var.install_dir))
    error_message = "install_dir must not contain spaces or quotes."
  }
}

variable "port" {
  description = "Loopback port the Aperture bridge listens on. Agent CLIs in the workspace use http://127.0.0.1:<port>."
  type        = number
  default     = 8991

  validation {
    condition     = var.port >= 1 && var.port <= 65535 && floor(var.port) == var.port
    error_message = "port must be an integer between 1 and 65535."
  }
}

variable "bridge_name" {
  description = "Name of the Aperture bridge, and of the saved endpoint it serves, in ~/.config/aperture/settings.json."
  type        = string
  default     = "coder"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]*$", var.bridge_name))
    error_message = "bridge_name must be lowercase letters, digits, and hyphens, starting with a letter or digit."
  }
}

variable "ready_timeout" {
  description = "Seconds the start script waits for the bridge to answer /v1/models before it stops waiting. The bridge keeps running either way."
  type        = number
  default     = 60

  validation {
    condition     = var.ready_timeout >= 1 && floor(var.ready_timeout) == var.ready_timeout
    error_message = "ready_timeout must be a positive integer."
  }
}

variable "icon" {
  description = "The icon to use for the module's scripts."
  type        = string
  default     = "/icon/tailscale.svg"
}

data "coder_workspace" "me" {}

data "coder_workspace_owner" "me" {}

locals {
  module_dir_name  = ".coder-modules/coder-labs/tailscale-aperture"
  module_directory = "$HOME/${local.module_dir_name}"
  base_url         = "http://127.0.0.1:${var.port}"

  # Coder context for each AI call. Aperture stores request headers with every capture,
  # so admins see which workspace, owner, and template a call came from.
  coder_headers = {
    "X-Coder-Owner"        = data.coder_workspace_owner.me.name
    "X-Coder-Workspace"    = data.coder_workspace.me.name
    "X-Coder-Workspace-Id" = data.coder_workspace.me.id
    "X-Coder-Template"     = data.coder_workspace.me.template_name
  }

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_APERTURE_VERSION = var.aperture_version
    ARG_INSTALL_APERTURE = tostring(var.install_aperture)
    ARG_INSTALL_DIR      = var.install_dir
    ARG_BRIDGE_NAME      = var.bridge_name
    ARG_PORT             = tostring(var.port)
    ARG_APERTURE_URL     = var.aperture_url
  })

  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_MODULE_DIRECTORY = local.module_directory
    ARG_INSTALL_DIR      = var.install_dir
    ARG_BRIDGE_NAME      = var.bridge_name
    ARG_PORT             = tostring(var.port)
    ARG_READY_TIMEOUT    = tostring(var.ready_timeout)
    ARG_AUTH_KEY         = var.tailscale_auth_key != "" ? base64encode(var.tailscale_auth_key) : ""
    ARG_EXTERNAL_AUTH_ID = var.tailscale_auth_key == "" ? var.tailscale_external_auth_id : ""
    # Only to remove the owner's own Tailscale link after the one-time key is used.
    ARG_UNLINK_TOKEN = var.tailscale_auth_key == "" && var.tailscale_external_auth_id != "" && var.unlink_after_join ? base64encode(data.coder_workspace_owner.me.session_token) : ""
  })
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "Tailscale Aperture"
  icon                = var.icon
  install_script      = local.install_script
  start_script        = local.start_script
}

output "base_url" {
  description = "Local URL of the Aperture bridge."
  value       = local.base_url
}

output "anthropic_base_url" {
  description = "Base URL for Anthropic clients such as Claude Code (ANTHROPIC_BASE_URL)."
  value       = local.base_url
}

output "openai_base_url" {
  description = "Base URL for OpenAI-compatible clients such as Codex."
  value       = "${local.base_url}/v1"
}

output "mcp_url" {
  description = "Aperture MCP endpoint (Streamable HTTP) through the bridge."
  value       = "${local.base_url}/v1/mcp"
}

output "coder_headers" {
  description = "Request headers that tell Aperture which Coder workspace, owner, and template a call came from. Pass them to agent CLIs, for example Codex's provider http_headers."
  value       = local.coder_headers
}

output "anthropic_custom_headers" {
  description = "coder_headers in the format of Claude Code's ANTHROPIC_CUSTOM_HEADERS environment variable (one \"Name: value\" per line)."
  value       = join("\n", [for k, v in local.coder_headers : "${k}: ${v}"])
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the coder_script resources this module creates, in run order (install, start). Other modules can wait on the last one to start after the bridge is up."
  # The start script carries the auth key, so Terraform marks everything
  # derived from it as sensitive. The script names never contain it.
  value = nonsensitive(module.coder_utils.scripts)
}
