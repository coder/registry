terraform {
  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.0"
    }
    runcrate = {
      source  = "runcrateai/runcrate"
      version = "~> 0.1"
    }
  }
}

variable "runcrate_api_key" {
  description = "Runcrate API key (rc_live_...). Falls back to RUNCRATE_API_KEY on the provisioner."
  type        = string
  default     = ""
  sensitive   = true
}

provider "runcrate" {
  api_key = var.runcrate_api_key != "" ? var.runcrate_api_key : null
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "gpu_type" {
  name         = "gpu_type"
  display_name = "GPU type"
  description  = "Runcrate GPU model to provision."
  type         = "string"
  default      = "RTXPro6000"
  mutable      = false
  order        = 1

  option {
    name  = "NVIDIA RTX A4000 (16 GB)"
    value = "A4000"
  }
  option {
    name  = "NVIDIA RTX 5090 (32 GB)"
    value = "RTX5090"
  }
  option {
    name  = "NVIDIA RTX A6000 (48 GB)"
    value = "A6000"
  }
  option {
    name  = "NVIDIA L40S (48 GB)"
    value = "L40S"
  }
  option {
    name  = "NVIDIA RTX PRO 6000 (96 GB)"
    value = "RTXPro6000"
  }
  option {
    name  = "NVIDIA A100 80GB"
    value = "A100_80G"
  }
  option {
    name  = "NVIDIA H100 (80 GB)"
    value = "H100"
  }
  option {
    name  = "NVIDIA H200 NVL (141 GB)"
    value = "H200_nvl"
  }
  option {
    name  = "AMD MI300X (192 GB)"
    value = "MI300X"
  }
  option {
    name  = "NVIDIA B200 (180 GB)"
    value = "B200"
  }
  option {
    name  = "NVIDIA B300 (288 GB)"
    value = "B300"
  }
}

data "coder_parameter" "gpu_count" {
  name         = "gpu_count"
  display_name = "GPU count"
  description  = "Number of GPUs per workspace node."
  type         = "number"
  default      = 1
  mutable      = false
  order        = 2

  option {
    name  = "1 GPU"
    value = 1
  }
  option {
    name  = "2 GPUs"
    value = 2
  }
  option {
    name  = "4 GPUs"
    value = 4
  }
  option {
    name  = "8 GPUs"
    value = 8
  }
}

data "coder_parameter" "runcrate_template" {
  name         = "runcrate_template"
  display_name = "Launch template"
  description  = "Optional Runcrate template ID (for example ubuntu-train). Leave empty for the base image."
  type         = "string"
  default      = "ubuntu-train"
  mutable      = false
  order        = 3
}

data "coder_parameter" "region" {
  name         = "region"
  display_name = "Region (optional)"
  description  = "Optional Runcrate region code. Leave empty to pick the lowest-priced live offer."
  type         = "string"
  default      = ""
  mutable      = false
  order        = 4
}

data "coder_parameter" "volume_id" {
  name         = "volume_id"
  display_name = "Persistent volume ID (optional)"
  description  = "Optional existing Runcrate volume ID to mount at /workspace across stops."
  type         = "string"
  default      = ""
  mutable      = false
  order        = 5
}

data "coder_parameter" "max_runtime_minutes" {
  name         = "max_runtime_minutes"
  display_name = "Max runtime (minutes)"
  description  = "Automatically terminate the GPU instance after this many minutes (5 to 10080, or 0 to disable)."
  type         = "number"
  default      = 240
  mutable      = true
  order        = 6

  validation {
    min = 0
    max = 10080
  }
}

data "coder_parameter" "idle_shutdown_minutes" {
  name         = "idle_shutdown_minutes"
  display_name = "Idle GPU shutdown (minutes)"
  description  = "Automatically terminate the instance after GPUs stay idle this many minutes (5 to 1440, or 0 to disable)."
  type         = "number"
  default      = 30
  mutable      = true
  order        = 7

  validation {
    min = 0
    max = 1440
  }
}

resource "coder_agent" "main" {
  count = data.coder_workspace.me.start_count
  arch  = "amd64"
  os    = "linux"
  dir   = "/workspace"

  startup_script = <<-EOT
    set -e
    mkdir -p /workspace
  EOT

  metadata {
    key          = "gpu"
    display_name = "GPU Usage"
    interval     = 10
    timeout      = 5
    script       = "command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi --query-gpu=utilization.gpu,memory.used,memory.total --format=csv,noheader | head -n 1 || echo 'N/A'"
  }

  metadata {
    key          = "cpu"
    display_name = "CPU Usage"
    interval     = 10
    timeout      = 5
    script       = "coder stat cpu"
  }

  metadata {
    key          = "memory"
    display_name = "Memory Usage"
    interval     = 10
    timeout      = 5
    script       = "coder stat mem"
  }

  metadata {
    key          = "disk"
    display_name = "Workspace Disk"
    interval     = 600
    timeout      = 30
    script       = "coder stat disk --path /workspace"
  }
}

# See https://registry.coder.com/modules/coder/code-server
module "code-server" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "~> 1.0"
  agent_id = coder_agent.main[0].id
  folder   = "/workspace"
  order    = 1
}

locals {
  workspace_name = lower("coder-${data.coder_workspace_owner.me.name}-${data.coder_workspace.me.name}")
  template_id    = trimspace(data.coder_parameter.runcrate_template.value)
  region_code    = trimspace(data.coder_parameter.region.value)
  volume_id      = trimspace(data.coder_parameter.volume_id.value)
  max_runtime    = tonumber(data.coder_parameter.max_runtime_minutes.value)
  idle_shutdown  = tonumber(data.coder_parameter.idle_shutdown_minutes.value)
}

resource "runcrate_instance" "workspace" {
  count = data.coder_workspace.me.start_count

  name      = local.workspace_name
  gpu_type  = data.coder_parameter.gpu_type.value
  gpu_count = tonumber(data.coder_parameter.gpu_count.value)
  template  = local.template_id != "" ? local.template_id : null
  region    = local.region_code != "" ? local.region_code : null
  volume_id = local.volume_id != "" ? local.volume_id : null

  max_runtime_minutes   = local.max_runtime >= 5 ? local.max_runtime : null
  idle_shutdown_minutes = local.idle_shutdown >= 5 ? local.idle_shutdown : null

  env_vars = {
    CODER_AGENT_TOKEN = coder_agent.main[0].token
  }

  # Install and launch the Coder agent detached so instance boot completes cleanly.
  # Write init_script verbatim (not base64-encoded) so Runcrate's gzip launch-script packer stays well under budget.
  launch_script = join("\n", [
    "set -eu",
    "mkdir -p /workspace /usr/local/bin /var/log",
    "cat > /usr/local/bin/coder-agent-init.sh <<'RUNCRATE_CODER_INIT_EOF'",
    coder_agent.main[0].init_script,
    "RUNCRATE_CODER_INIT_EOF",
    "chmod 700 /usr/local/bin/coder-agent-init.sh",
    <<-WRAPPER_SETUP
    cat > /usr/local/bin/start-coder-agent.sh <<'WRAPPER'
    #!/usr/bin/env bash
    set -euo pipefail
    if [ -r /etc/profile.d/runcrate-secrets.sh ]; then
      # shellcheck disable=SC1091
      . /etc/profile.d/runcrate-secrets.sh
    fi
    exec bash /usr/local/bin/coder-agent-init.sh
    WRAPPER
    chmod 700 /usr/local/bin/start-coder-agent.sh

    if [ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1; then
      cat > /etc/systemd/system/coder-agent.service <<'UNIT'
    [Unit]
    Description=Coder Workspace Agent
    After=network-online.target
    Wants=network-online.target

    [Service]
    Type=simple
    ExecStart=/usr/local/bin/start-coder-agent.sh
    Restart=always
    RestartSec=5

    [Install]
    WantedBy=multi-user.target
    UNIT
      systemctl daemon-reload
      systemctl enable --now coder-agent.service
    else
      nohup /usr/local/bin/start-coder-agent.sh </dev/null >/var/log/coder-agent.log 2>&1 &
    fi
    WRAPPER_SETUP
  ])

  timeouts {
    create = "20m"
    delete = "10m"
  }
}

resource "coder_metadata" "workspace_info" {
  count       = data.coder_workspace.me.start_count
  resource_id = runcrate_instance.workspace[0].id

  item {
    key   = "gpu"
    value = "${data.coder_parameter.gpu_count.value}x ${data.coder_parameter.gpu_type.value}"
  }
  item {
    key   = "price"
    value = format("$%.2f/hr", runcrate_instance.workspace[0].price_per_hour)
  }
  item {
    key   = "region"
    value = runcrate_instance.workspace[0].region
  }
  item {
    key   = "ip"
    value = runcrate_instance.workspace[0].ip
  }
}
