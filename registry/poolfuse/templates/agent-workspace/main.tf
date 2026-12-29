terraform {
  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.9.0"
    }
    poolfuse = {
      source = "poolfuse/poolfuse"
    }
  }
}

# PoolFuse BYOC: the workspace server is created in YOUR OWN cloud account
# through a PoolFuse BYOC connection. PoolFuse does not host the machine; it
# orchestrates the lease, records the lifetime and closes it when the TTL runs
# out or the workspace is deleted. Your cloud provider bills the compute to
# your own account.
#
# The provisioner needs a PoolFuse API credential in POOLFUSE_API_KEY_ID and
# POOLFUSE_API_SECRET (or the provider block), plus exactly one validated
# connection for `poolfuse_cloud` or an explicit `poolfuse_credential_id`.

variable "poolfuse_credential_id" {
  type        = string
  default     = ""
  description = "BYOC connection ID. Leave empty to use the account's only validated connection for poolfuse_cloud."
}

variable "poolfuse_cloud" {
  type        = string
  default     = "hetzner"
  description = "Provider key of the BYOC connection, used when poolfuse_credential_id is empty."
}

variable "poolfuse_plan" {
  type        = string
  default     = "cpx31"
  description = "Default native plan slug. The agent workspace favours memory over cores."
}

variable "poolfuse_image" {
  type        = string
  default     = "ubuntu-24.04"
  description = "Native image slug for the workspace server."
}

variable "poolfuse_location" {
  type        = string
  default     = "fsn1"
  description = "Native location or region slug for the workspace server."
}

variable "lease_ttl" {
  type        = string
  default     = "4h"
  description = "Lease lifetime as a duration string. Agent sessions are short; 300s to 720h."
}

variable "lease_max_usd" {
  type        = string
  default     = "3.00"
  description = "Bounds the compute reservation for the lease lifetime. Your cloud provider bills the compute."
}

variable "workspace_user" {
  type        = string
  default     = "coder"
  description = "Linux user the Coder agent runs as."
}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "plan" {
  name         = "plan"
  display_name = "Server size"
  description  = "Native plan slug for the workspace server, billed to your own cloud account."
  type         = "string"
  form_type    = "dropdown"
  default      = var.poolfuse_plan
  mutable      = false
  order        = 1

  option {
    name  = "CPX31 - 4 vCPU / 8 GB"
    value = "cpx31"
  }

  option {
    name  = "CPX41 - 8 vCPU / 16 GB"
    value = "cpx41"
  }

  option {
    name  = "CPX51 - 16 vCPU / 32 GB"
    value = "cpx51"
  }
}

# The lease hostname must be 3-63 lowercase letters, digits or hyphens, and it
# cannot start or end with a hyphen. Lowercase the workspace name, turn every
# other character (underscores, dots, anything else) into a hyphen and trim the
# hyphens at either end. A name left shorter than three characters gets a ws-
# prefix, a name with no usable characters becomes "workspace", and the result
# is capped at the provider's 63-character maximum, trimming any hyphen the cut
# leaves at the end.
locals {
  lease_hostname_base = trim(replace(lower(data.coder_workspace.me.name), "/[^a-z0-9-]/", "-"), "-")

  lease_hostname = trim(substr(
    local.lease_hostname_base == "" ? "workspace" : (
      length(local.lease_hostname_base) < 3 ? "ws-${local.lease_hostname_base}" : local.lease_hostname_base
    ),
    0,
    63,
  ), "-")
}

resource "poolfuse_byok_lease" "workspace" {
  credential_id = var.poolfuse_credential_id != "" ? var.poolfuse_credential_id : null
  cloud         = var.poolfuse_credential_id == "" ? var.poolfuse_cloud : null

  name        = local.lease_hostname
  server_type = data.coder_parameter.plan.value
  image       = var.poolfuse_image
  location    = var.poolfuse_location
  ssh_keys    = [data.coder_workspace_owner.me.ssh_public_key]
  labels      = { app = "coder-workspace", template = "agent-workspace" }
  ttl         = var.lease_ttl
  max_usd     = var.lease_max_usd

  # Cloud-init keeps the machine boring and fast to boot: git, a Node runtime and
  # a tmux server. Coding-agent CLIs, model credentials and project checkouts are
  # deliberately not baked in: they belong to the workspace user, not the
  # template.
  user_data = <<-EOT
    #cloud-config
    users:
      - name: ${var.workspace_user}
        groups: [sudo]
        shell: /bin/bash
        sudo: ALL=(ALL) NOPASSWD:ALL
        ssh_authorized_keys:
          - ${data.coder_workspace_owner.me.ssh_public_key}
    package_update: true
    packages:
      - git
      - curl
      - unzip
      - tmux
      - ripgrep
      - jq
      - build-essential
  EOT
}

resource "coder_agent" "main" {
  count = data.coder_workspace.me.start_count

  arch = "amd64"
  os   = "linux"

  startup_script = <<-EOT
    set -euo pipefail
    export PATH="$HOME/.local/bin:$PATH"

    # Node 22 LTS plus pnpm: the usual runtime for coding agents and MCP servers.
    if ! command -v node >/dev/null 2>&1; then
      curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
      sudo apt-get install -y nodejs
    fi
    if ! command -v pnpm >/dev/null 2>&1; then
      corepack enable || npm install -g pnpm
    fi

    # One long-lived session per workspace: agent runs survive a dropped
    # terminal and the web terminal reattaches to it.
    mkdir -p "$HOME/workspace"
    tmux has-session -t agent 2>/dev/null || tmux new-session -d -s agent -c "$HOME/workspace"
  EOT

  display_apps {
    port_forwarding_helper = true
    ssh_helper             = true
    web_terminal           = true
  }

  metadata {
    key          = "cpu"
    display_name = "CPU Usage"
    interval     = 5
    timeout      = 5
    script       = "coder stat cpu"
  }

  metadata {
    key          = "memory"
    display_name = "Memory Usage"
    interval     = 5
    timeout      = 5
    script       = "coder stat mem"
  }

  metadata {
    key          = "disk"
    display_name = "Home Disk Usage"
    interval     = 600
    timeout      = 30
    script       = "coder stat disk --path $HOME"
  }
}

# Installs and starts the agent on the leased machine over SSH. The machine
# already exists: PoolFuse created it in the customer's own cloud account.
resource "terraform_data" "agent" {
  count = data.coder_workspace.me.start_count

  # A workspace start issues a new agent token, so the installer must re-run to
  # replace the previous agent process.
  triggers_replace = {
    agent_script = sha256(coder_agent.main[0].init_script)
    agent_token  = coder_agent.main[0].token
    lease        = poolfuse_byok_lease.workspace.id
  }

  connection {
    type        = "ssh"
    host        = poolfuse_byok_lease.workspace.ipv4
    user        = var.workspace_user
    private_key = data.coder_workspace_owner.me.ssh_private_key
    timeout     = "10m"
  }

  provisioner "remote-exec" {
    inline = [
      "cloud-init status --wait || true",
      "mkdir -p \"$HOME/.coder\"",
      "cat > \"$HOME/.coder/agent.sh\" <<'CODER_AGENT_EOF'",
      coder_agent.main[0].init_script,
      "CODER_AGENT_EOF",
      "chmod +x \"$HOME/.coder/agent.sh\"",
      "nohup env CODER_AGENT_TOKEN='${coder_agent.main[0].token}' \"$HOME/.coder/agent.sh\" > \"$HOME/.coder/agent.log\" 2>&1 &",
    ]
  }
}

resource "coder_metadata" "workspace" {
  count = data.coder_workspace.me.start_count

  resource_id = coder_agent.main[0].id

  item {
    key   = "cloud account"
    value = "your own ${poolfuse_byok_lease.workspace.provider_key} account (PoolFuse BYOC)"
  }

  item {
    key   = "plan"
    value = coalesce(poolfuse_byok_lease.workspace.plan_slug, data.coder_parameter.plan.value)
  }

  item {
    key   = "lease id"
    value = poolfuse_byok_lease.workspace.id
  }

  item {
    key   = "lease expires"
    value = poolfuse_byok_lease.workspace.expires_at
  }

  item {
    key   = "max_usd"
    value = var.lease_max_usd
  }
}
