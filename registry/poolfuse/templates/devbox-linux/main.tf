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
# through a PoolFuse BYOC connection. The machine is billed to your provider
# account; PoolFuse orchestrates the lease, records its lifetime and closes it
# when the TTL runs out or the workspace is deleted.
#
# The provisioner needs a PoolFuse API credential in POOLFUSE_API_KEY_ID and
# POOLFUSE_API_SECRET (or the provider block), plus exactly one validated
# connection for `poolfuse_cloud` or an explicit `poolfuse_credential_id`.

variable "poolfuse_credential_id" {
  type        = string
  default     = ""
  description = "BYOC connection ID. Leave empty to use the account's only validated connection for poolfuse_cloud."
  sensitive   = false
}

variable "poolfuse_cloud" {
  type        = string
  default     = "hetzner"
  description = "Provider key of the BYOC connection, used when poolfuse_credential_id is empty."
}

variable "poolfuse_plan" {
  type        = string
  default     = "cpx22"
  description = "Default native plan slug for the workspace server."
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
  default     = "8h"
  description = "Lease lifetime as a duration string. The machine is destroyed when it expires; 300s to 720h."
}

variable "lease_max_usd" {
  type        = string
  default     = "2.00"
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
    name  = "CPX22 - 2 vCPU / 4 GB"
    value = "cpx22"
  }

  option {
    name  = "CPX31 - 4 vCPU / 8 GB"
    value = "cpx31"
  }

  option {
    name  = "CPX41 - 8 vCPU / 16 GB"
    value = "cpx41"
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
  labels      = { app = "coder-workspace", template = "devbox-linux" }
  ttl         = var.lease_ttl
  max_usd     = var.lease_max_usd

  # Cloud-init creates the workspace user with the Coder owner's key so the agent
  # can be installed over SSH. Keep it minimal: the agent startup script installs
  # the developer tooling, so a machine that is never started costs almost
  # nothing.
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
      - direnv
  EOT
}

resource "coder_agent" "main" {
  count = data.coder_workspace.me.start_count

  arch = "amd64"
  os   = "linux"

  startup_script = <<-EOT
    set -euo pipefail
    export PATH="$HOME/.local/bin:$PATH"

    # devbox: per-project reproducible shells, provisioned on first use.
    if [ ! -x "$HOME/.local/bin/devbox" ]; then
      curl -fsSL https://get.jetify.com/devbox | bash -s -- -f
    fi
    # direnv loads the project's devbox shell on cd.
    grep -qxF 'eval "$(direnv hook bash)"' "$HOME/.bashrc" || echo 'eval "$(direnv hook bash)"' >> "$HOME/.bashrc"

    # code-server, exposed through the Coder app below.
    if [ ! -x "$HOME/.local/bin/code-server" ]; then
      curl -fsSL https://code-server.dev/install.sh | sh -s -- --method=standalone --prefix="$HOME/.local"
    fi
    mkdir -p "$HOME/workspace"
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

# Installs and starts the agent on the leased machine over SSH. This is the only
# provisioner in the template: the machine already exists, because PoolFuse
# created it in the customer's own cloud account.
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

resource "coder_app" "code_server" {
  count = data.coder_workspace.me.start_count

  agent_id     = coder_agent.main[0].id
  slug         = "code-server"
  display_name = "code-server"
  url          = "http://localhost:13337"
  subdomain    = false
  share        = "owner"

  healthcheck {
    url       = "http://localhost:13337/healthz"
    interval  = 5
    threshold = 30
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
