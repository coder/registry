# Coder workspaces on boxd machines.
#
# Each workspace is one boxd machine: an Ubuntu 24.04 microVM with its own
# persistent disk. The template has no boxd Terraform provider. It drives the
# boxd CLI from local-exec scripts in ./scripts, one script per lifecycle step:
#
#   workspace create  -> machine_create.sh  (new machine, labelled with the workspace id)
#   workspace start   -> agent_start.sh     (wake the machine, start the Coder agent)
#   workspace stop    -> agent_stop.sh      (stop the agent, hibernate the machine)
#
# A failed start hibernates the machine again, and boxd hibernates a machine
# that sees no network traffic for idle_hibernate_timeout seconds, so a machine
# left running outside a Coder build does not run for ever.
#   workspace delete  -> machine_destroy.sh (delete the machine)
#
# The scripts find a workspace's machine by its coder-workspace-id label, not
# by name. Destroy provisioners can only read `self`, so every value they need
# is kept in the resource's `input`.
#
# Terraform hides all output of a provisioner whose config holds a sensitive
# value, error messages included. The provisioners therefore get the API key
# and the agent token through nonsensitive(). Both only go into the script's
# environment: Terraform does not print environment values, and the scripts
# never print them either.

terraform {
  required_providers {
    coder = {
      source = "coder/coder"
    }
  }
}

variable "boxd_api_key" {
  description = "boxd API key. Create one in the boxd console under API keys. Every key is fenced to one boxd organization, and machines are created there."
  type        = string
  sensitive   = true
}

variable "isolated" {
  description = "Create isolated machines: they join no private network, cannot reach other machines in the organization, and carry no boxd credentials. Keep this on unless workspaces must talk to other boxd machines."
  type        = bool
  default     = true
}

variable "machine_name_prefix" {
  description = "Prefix for machine names. The rest of the name comes from the workspace id."
  type        = string
  default     = "coder-"
  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,29}$", var.machine_name_prefix))
    error_message = "Use 1 to 30 lowercase letters, digits or hyphens, starting with a letter."
  }
}

variable "machine_labels" {
  description = "Extra labels for every machine, on top of the coder-owner, coder-workspace and coder-workspace-id labels the template sets."
  type        = map(string)
  default     = {}
  validation {
    condition = alltrue([
      for k, v in var.machine_labels : can(regex("^[a-z0-9._/-]+$", k)) && !strcontains(v, ",")
    ])
    error_message = "Label keys use lowercase letters, digits, '.', '_', '/' and '-'. Values cannot contain commas."
  }
}

variable "idle_hibernate_timeout" {
  description = "Seconds without network traffic after which boxd hibernates a machine on its own. A running workspace's agent keeps its machine busy, so this only catches machines left running outside a Coder build. 0 turns it off."
  type        = number
  default     = 3600
  validation {
    condition     = var.idle_hibernate_timeout >= 0 && floor(var.idle_hibernate_timeout) == var.idle_hibernate_timeout
    error_message = "Use a whole number of seconds, 0 or more."
  }
}

variable "boxd_cli_path" {
  description = "Path to a boxd CLI on the provisioner. Leave empty to download the latest release, checked against its sha256."
  type        = string
  default     = ""
}

provider "coder" {}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "region" {
  name         = "region"
  display_name = "Region"
  description  = "Where the machine runs. It cannot move later."
  icon         = "/emojis/1f30e.png"
  type         = "string"
  default      = "fra"
  mutable      = false
  option {
    name  = "Frankfurt"
    value = "fra"
    icon  = "/emojis/1f1e9-1f1ea.png"
  }
  option {
    name  = "New York"
    value = "nyc"
    icon  = "/emojis/1f1fa-1f1f8.png"
  }
}

data "coder_parameter" "size" {
  name         = "size"
  display_name = "Size"
  description  = "vCPUs and memory. Sizes above your organization's quota are refused."
  icon         = "/icon/memory.svg"
  type         = "string"
  default      = "2x8"
  mutable      = false
  option {
    name  = "1 vCPU, 4 GiB"
    value = "1x4"
  }
  option {
    name  = "2 vCPU, 8 GiB"
    value = "2x8"
  }
  option {
    name  = "4 vCPU, 16 GiB"
    value = "4x16"
  }
  option {
    name  = "8 vCPU, 32 GiB"
    value = "8x32"
  }
}

locals {
  workspace_id = data.coder_workspace.me.id
  machine_name = "${var.machine_name_prefix}${substr(replace(local.workspace_id, "-", ""), 0, 12)}"
  vcpu         = split("x", data.coder_parameter.size.value)[0]
  memory       = "${split("x", data.coder_parameter.size.value)[1]}G"
  scripts_dir  = "${path.module}/scripts"
  labels = merge(var.machine_labels, {
    "coder-owner"        = lower(data.coder_workspace_owner.me.name)
    "coder-workspace"    = lower(data.coder_workspace.me.name)
    "coder-workspace-id" = local.workspace_id
  })
}

resource "coder_agent" "main" {
  arch = "amd64"
  os   = "linux"

  metadata {
    display_name = "CPU Usage"
    key          = "0_cpu_usage"
    script       = "coder stat cpu"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "RAM Usage"
    key          = "1_ram_usage"
    script       = "coder stat mem"
    interval     = 10
    timeout      = 1
  }
  metadata {
    display_name = "Home Disk"
    key          = "2_home_disk"
    script       = "coder stat disk --path $${HOME}"
    interval     = 60
    timeout      = 1
  }
}

# The machine itself. It lives as long as the workspace: stop and start
# keep it, delete removes it.
resource "terraform_data" "machine" {
  input = {
    workspace_id = local.workspace_id
    region       = data.coder_parameter.region.value
    api_key      = var.boxd_api_key
    cli_path     = var.boxd_cli_path
    scripts_dir  = local.scripts_dir
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = "bash ${local.scripts_dir}/machine_create.sh"
    environment = {
      BOXD_API_KEY     = nonsensitive(var.boxd_api_key)
      BOXD_REGION      = data.coder_parameter.region.value
      BOXD_CLI         = var.boxd_cli_path
      NEW_MACHINE_NAME = local.machine_name
      WORKSPACE_ID     = local.workspace_id
      VCPU             = local.vcpu
      MEMORY           = local.memory
      ISOLATED         = tostring(var.isolated)
      AUTO_HIBERNATE   = tostring(var.idle_hibernate_timeout)
      LABELS           = join(",", [for k, v in local.labels : "${k}=${v}"])
    }
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    command     = "bash ${self.input.scripts_dir}/machine_destroy.sh"
    environment = {
      BOXD_API_KEY = nonsensitive(self.input.api_key)
      BOXD_REGION  = self.input.region
      BOXD_CLI     = self.input.cli_path
      WORKSPACE_ID = self.input.workspace_id
    }
  }
}

# The running part. It exists only while the workspace is started: creating
# it wakes the machine and starts the agent, destroying it hibernates the
# machine.
resource "terraform_data" "agent" {
  count      = data.coder_workspace.me.start_count
  depends_on = [terraform_data.machine]

  input = {
    workspace_id = local.workspace_id
    region       = data.coder_parameter.region.value
    api_key      = var.boxd_api_key
    cli_path     = var.boxd_cli_path
    scripts_dir  = local.scripts_dir
  }

  triggers_replace = [coder_agent.main.token]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = "bash ${local.scripts_dir}/agent_start.sh"
    environment = {
      BOXD_API_KEY          = nonsensitive(var.boxd_api_key)
      BOXD_REGION           = data.coder_parameter.region.value
      BOXD_CLI              = var.boxd_cli_path
      WORKSPACE_ID          = local.workspace_id
      CODER_INIT_SCRIPT_B64 = base64encode(coder_agent.main.init_script)
      CODER_AGENT_TOKEN     = nonsensitive(coder_agent.main.token)
    }
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    command     = "bash ${self.input.scripts_dir}/agent_stop.sh"
    environment = {
      BOXD_API_KEY = nonsensitive(self.input.api_key)
      BOXD_REGION  = self.input.region
      BOXD_CLI     = self.input.cli_path
      WORKSPACE_ID = self.input.workspace_id
    }
  }
}

resource "coder_metadata" "machine" {
  resource_id = terraform_data.machine.id
  icon        = "/icon/memory.svg"
  item {
    key   = "machine label"
    value = "coder-workspace-id=${local.workspace_id}"
  }
  item {
    key   = "region"
    value = data.coder_parameter.region.value
  }
  item {
    key   = "size"
    value = "${local.vcpu} vCPU, ${local.memory}iB"
  }
}

module "code-server" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "~> 1.0"
  agent_id = coder_agent.main.id
  order    = 1
}
