terraform {
  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.13"
    }
  }
}

variable "agent_id" {
  type        = string
  description = "ID of the workspace agent that will run AgentRinse."
}

variable "agentrinse_version" {
  type        = string
  description = "Exact stable npm release to install or reuse."
  default     = "1.4.0"

  validation {
    condition     = can(regex("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", var.agentrinse_version))
    error_message = "agentrinse_version must be a release number such as 1.4.0."
  }
}

locals {
  module_directory = "$HOME/.coder-modules/vincentkoc/agentrinse"
  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    module_directory = local.module_directory
    version          = var.agentrinse_version
  })
}

module "coder_utils" {
  source              = "registry.coder.com/coder/coder-utils/coder"
  version             = "0.0.3"
  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "AgentRinse"
  install_script      = local.install_script
}

output "scripts" {
  description = "Ordered Coder sync script names for downstream startup dependencies."
  value       = module.coder_utils.scripts
}
