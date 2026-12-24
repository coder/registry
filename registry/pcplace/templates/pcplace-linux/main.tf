# Coder workspaces on PC Place PCs.
#
# Each workspace is one PC: an Ubuntu 24.04 virtual machine with its own disk
# and desktop. The template calls the PC Place API from the bash scripts in
# ./scripts, one per lifecycle step:
#
#   workspace create  -> pc_create.sh    (new PC)
#   workspace start   -> agent_start.sh  (start or resize the PC, start the Coder agent)
#   workspace stop    -> agent_stop.sh   (stop the agent, pause the PC with its memory)
#   workspace delete  -> pc_destroy.sh   (delete the PC)
#
# Destroy provisioners can only read `self`, so every value they need is kept
# in the resource's `input`.
#
# Terraform hides all output of a provisioner whose config holds a sensitive
# value, error messages included. The provisioners therefore get the API token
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

variable "pcplace_token" {
  description = "PC Place API token, starts with pcp_. The PCs are created on, and billed to, its account."
  type        = string
  sensitive   = true
}

variable "pc_image" {
  description = "One of your own PC Place images to create PCs from, by name. Leave empty for the standard Ubuntu 24.04 PC."
  type        = string
  default     = ""
  validation {
    condition     = can(regex("^[A-Za-z0-9._/:-]*$", var.pc_image))
    error_message = "Use the image's name as `GET /v1/images` lists it."
  }
}

provider "coder" {}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "size" {
  name         = "size"
  display_name = "Size"
  description  = "Memory, vCPUs and disk. You can change it later: the PC restarts with its files, and its disk never shrinks."
  icon         = "/icon/memory.svg"
  type         = "string"
  default      = "4gb"
  mutable      = true
  order        = 1
  option {
    name  = "1 GB RAM, 1 vCPU, 10 GB disk"
    value = "1gb"
  }
  option {
    name  = "2 GB RAM, 1 vCPU, 20 GB disk"
    value = "2gb"
  }
  option {
    name  = "4 GB RAM, 2 vCPU, 30 GB disk"
    value = "4gb"
  }
  option {
    name  = "8 GB RAM, 2 vCPU, 50 GB disk"
    value = "8gb"
  }
  option {
    name  = "16 GB RAM, 4 vCPU, 100 GB disk"
    value = "16gb"
  }
}

locals {
  workspace_id = data.coder_workspace.me.id
  pc_name      = "coder-${substr(replace(local.workspace_id, "-", ""), 0, 12)}"
  scripts_dir  = "${path.module}/scripts"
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
    display_name = "Disk"
    key          = "2_disk"
    script       = "coder stat disk --path /"
    interval     = 60
    timeout      = 1
  }
}

# The PC itself. It lives as long as the workspace: stop and start keep it,
# delete removes it.
resource "terraform_data" "pc" {
  input = {
    pc_name       = local.pc_name
    pcplace_token = var.pcplace_token
    scripts_dir   = local.scripts_dir
  }

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = "bash ${local.scripts_dir}/pc_create.sh"
    environment = {
      PCPLACE_TOKEN = nonsensitive(var.pcplace_token)
      PC_NAME       = local.pc_name
      PC_SIZE       = data.coder_parameter.size.value
      PC_IMAGE      = var.pc_image
    }
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    command     = "bash ${self.input.scripts_dir}/pc_destroy.sh"
    environment = {
      PCPLACE_TOKEN = nonsensitive(self.input.pcplace_token)
      PC_NAME       = self.input.pc_name
    }
  }
}

# The running part. It exists only while the workspace is started: creating it
# starts the PC and the agent, destroying it pauses the PC.
resource "terraform_data" "agent" {
  count      = data.coder_workspace.me.start_count
  depends_on = [terraform_data.pc]

  input = {
    pc_name       = local.pc_name
    pcplace_token = var.pcplace_token
    scripts_dir   = local.scripts_dir
  }

  triggers_replace = [coder_agent.main.token, data.coder_parameter.size.value]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = "bash ${local.scripts_dir}/agent_start.sh"
    environment = {
      PCPLACE_TOKEN         = nonsensitive(var.pcplace_token)
      PC_NAME               = local.pc_name
      PC_SIZE               = data.coder_parameter.size.value
      CODER_INIT_SCRIPT_B64 = base64encode(coder_agent.main.init_script)
      CODER_AGENT_TOKEN     = nonsensitive(coder_agent.main.token)
    }
  }

  provisioner "local-exec" {
    when        = destroy
    interpreter = ["bash", "-c"]
    command     = "bash ${self.input.scripts_dir}/agent_stop.sh"
    environment = {
      PCPLACE_TOKEN = nonsensitive(self.input.pcplace_token)
      PC_NAME       = self.input.pc_name
    }
  }
}

resource "coder_metadata" "pc" {
  resource_id = terraform_data.pc.id
  icon        = "/icon/memory.svg"
  item {
    key   = "PC"
    value = local.pc_name
  }
  item {
    key   = "size"
    value = data.coder_parameter.size.value
  }
}

resource "coder_app" "desktop" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  slug         = "desktop"
  display_name = "Desktop"
  icon         = "/icon/desktop.svg"
  url          = "https://${local.pc_name}.on.pc.place"
  external     = true
  order        = 2
}

module "code-server" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "~> 1.0"
  agent_id = coder_agent.main.id
  order    = 1
}
