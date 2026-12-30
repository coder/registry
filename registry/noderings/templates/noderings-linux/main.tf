terraform {
  required_version = ">= 1.4.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.0.0"
    }
    noderings = {
      source  = "noderings/noderings"
      version = "~> 0.2"
    }
    tls = {
      source  = "hashicorp/tls"
      version = "~> 4.0"
    }
  }
}

provider "coder" {}

# Authenticates via the NODERINGS_TOKEN environment variable on the Coder
# provisioner. See https://registry.terraform.io/providers/noderings/noderings/latest/docs
provider "noderings" {}

data "coder_workspace" "me" {}
data "coder_workspace_owner" "me" {}

data "coder_parameter" "region" {
  name         = "region"
  display_name = "Region"
  description  = "Marketplace city where the workspace VM will be provisioned."
  icon         = "/emojis/1f30e.png"
  type         = "string"
  default      = "Germany|Frankfurt"
  mutable      = false
  order        = 1

  option {
    name  = "Germany (Frankfurt)"
    value = "Germany|Frankfurt"
    icon  = "/emojis/1f1e9-1f1ea.png"
  }
  option {
    name  = "Netherlands (Amsterdam)"
    value = "Netherlands|Amsterdam"
    icon  = "/emojis/1f1f3-1f1f1.png"
  }
  option {
    name  = "United Kingdom (London)"
    value = "United Kingdom|London"
    icon  = "/emojis/1f1ec-1f1e7.png"
  }
  option {
    name  = "United States (New York)"
    value = "United States|New York"
    icon  = "/emojis/1f1fa-1f1f8.png"
  }
  option {
    name  = "United States (Los Angeles)"
    value = "United States|Los Angeles"
    icon  = "/emojis/1f1fa-1f1f8.png"
  }
  option {
    name  = "Singapore"
    value = "Singapore|Singapore"
    icon  = "/emojis/1f1f8-1f1ec.png"
  }
}

data "coder_parameter" "plan_code" {
  name         = "plan_code"
  display_name = "Plan"
  description  = "NodeRings marketplace plan code (vCPU, memory, and disk)."
  icon         = "/icon/memory.svg"
  type         = "string"
  default      = "SC-GC-2C-4G-80"
  mutable      = false
  order        = 2

  option {
    name  = "1 vCPU, 2 GB RAM, 40 GB disk (SC-GC-1C-2G-40)"
    value = "SC-GC-1C-2G-40"
  }
  option {
    name  = "2 vCPU, 4 GB RAM, 80 GB disk (SC-GC-2C-4G-80)"
    value = "SC-GC-2C-4G-80"
  }
  option {
    name  = "4 vCPU, 8 GB RAM, 160 GB disk (SC-GC-4C-8G-160)"
    value = "SC-GC-4C-8G-160"
  }
  option {
    name  = "8 vCPU, 16 GB RAM, 320 GB disk (SC-GC-8C-16G-320)"
    value = "SC-GC-8C-16G-320"
  }
}

data "coder_parameter" "billing_type" {
  name         = "billing_type"
  display_name = "Billing type"
  description  = "Hourly usage billing is recommended for development workspaces."
  type         = "string"
  default      = "usage"
  mutable      = false
  order        = 3

  option {
    name  = "Hourly (usage)"
    value = "usage"
  }
  option {
    name  = "Monthly (subscription)"
    value = "subscription"
  }
}

data "coder_parameter" "distro" {
  name         = "distro"
  display_name = "Operating system"
  description  = "Linux distribution installed on the workspace VM."
  type         = "string"
  default      = "ubuntu_24_04"
  mutable      = false
  order        = 4

  option {
    name  = "Ubuntu 24.04 LTS"
    value = "ubuntu_24_04"
    icon  = "/icon/ubuntu.svg"
  }
  option {
    name  = "Ubuntu 22.04 LTS"
    value = "ubuntu_22_04"
    icon  = "/icon/ubuntu.svg"
  }
  option {
    name  = "Debian 13"
    value = "debian_13"
    icon  = "/icon/debian.svg"
  }
  option {
    name  = "Debian 12"
    value = "debian_12"
    icon  = "/icon/debian.svg"
  }
  option {
    name  = "Fedora 43"
    value = "fedora_43"
    icon  = "/icon/fedora.svg"
  }
  option {
    name  = "Rocky Linux 9"
    value = "rocky_9"
    icon  = "/icon/rockylinux.svg"
  }
  option {
    name  = "AlmaLinux 9"
    value = "almalinux_9"
    icon  = "/icon/almalinux.svg"
  }
}

locals {
  region_parts = split("|", data.coder_parameter.region.value)
  country      = local.region_parts[0]
  city         = local.region_parts[1]
  username     = lower(data.coder_workspace_owner.me.name)
  hostname     = "coder-${lower(data.coder_workspace_owner.me.name)}-${lower(data.coder_workspace.me.name)}"
}

data "noderings_marketplace_offer" "workspace" {
  plan_code    = data.coder_parameter.plan_code.value
  country      = local.country
  city         = local.city
  billing_type = data.coder_parameter.billing_type.value
  sort         = "price"
}

resource "tls_private_key" "workspace" {
  algorithm = "ED25519"
}

resource "noderings_ssh_key" "workspace" {
  name       = "coder-${data.coder_workspace.me.id}"
  public_key = trimspace(tls_private_key.workspace.public_key_openssh)
}

resource "noderings_virtual_machine" "workspace" {
  hostname    = local.hostname
  plan_id     = data.noderings_marketplace_offer.workspace.plan_id
  region_id   = data.noderings_marketplace_offer.workspace.region_id
  distro      = data.coder_parameter.distro.value
  ssh_key_ids = [noderings_ssh_key.workspace.id]
  power_state = data.coder_workspace.me.transition == "start" ? "running" : "stopped"
  tags        = ["coder", "coder-workspace-${data.coder_workspace.me.id}"]

  timeouts {
    create = "20m"
  }

  # Keep the existing VM across stop/start even if a cheaper marketplace offer
  # appears later for the same plan code and city.
  lifecycle {
    ignore_changes = [plan_id, region_id]
  }
}

resource "coder_agent" "main" {
  count = data.coder_workspace.me.start_count
  os    = "linux"
  arch  = "amd64"

  startup_script = <<-EOT
    set -e
    # Install the latest code-server or custom tools here if needed.
  EOT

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
    display_name = "Home Disk"
    interval     = 600
    timeout      = 30
    script       = "coder stat disk --path /home/${local.username}"
  }
}

resource "terraform_data" "bootstrap_agent" {
  count = data.coder_workspace.me.start_count

  triggers_replace = [
    noderings_virtual_machine.workspace.id,
    coder_agent.main[0].token,
  ]

  connection {
    type        = "ssh"
    host        = noderings_virtual_machine.workspace.ipv4
    user        = "root"
    private_key = tls_private_key.workspace.private_key_openssh
    timeout     = "10m"
  }

  provisioner "remote-exec" {
    inline = [
      "set -eu",
      "if ! id -u '${local.username}' >/dev/null 2>&1; then useradd -m -s /bin/bash '${local.username}'; fi",
      "echo '${local.username} ALL=(ALL) NOPASSWD:ALL' > '/etc/sudoers.d/coder-${local.username}'",
      "chmod 0440 '/etc/sudoers.d/coder-${local.username}'",
      "if ! command -v curl >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then if command -v apt-get >/dev/null 2>&1; then DEBIAN_FRONTEND=noninteractive apt-get update -y && DEBIAN_FRONTEND=noninteractive apt-get install -y curl git; elif command -v dnf >/dev/null 2>&1; then dnf install -y curl git; fi; fi",
      "install -d -m 0755 /opt/coder",
      "printf '%s' '${base64encode(coder_agent.main[0].init_script)}' | base64 -d > /opt/coder/init",
      "chmod 0755 /opt/coder/init",
      "install -o root -g root -m 0600 /dev/null /etc/systemd/system/coder-agent.service",
      <<-EOT
      cat <<'EOF' > /etc/systemd/system/coder-agent.service
      [Unit]
      Description=Coder Agent
      After=network-online.target
      Wants=network-online.target

      [Service]
      User=${local.username}
      ExecStart=/opt/coder/init
      Environment=CODER_AGENT_TOKEN=${coder_agent.main[0].token}
      Restart=always
      RestartSec=10
      TimeoutStopSec=90
      KillMode=process
      OOMScoreAdjust=-900
      SyslogIdentifier=coder-agent

      [Install]
      WantedBy=multi-user.target
      EOF
      EOT
      ,
      "systemctl daemon-reload",
      "systemctl enable coder-agent.service",
      "systemctl restart coder-agent.service",
    ]
  }
}

# See https://registry.coder.com/modules/coder/code-server
module "code-server" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/code-server/coder"
  version  = "~> 1.0"
  agent_id = coder_agent.main[0].id
  order    = 1
}

resource "coder_metadata" "workspace_info" {
  count       = data.coder_workspace.me.start_count
  resource_id = noderings_virtual_machine.workspace.id

  item {
    key   = "provider"
    value = noderings_virtual_machine.workspace.provider_name
  }
  item {
    key   = "region"
    value = "${noderings_virtual_machine.workspace.region_city}, ${noderings_virtual_machine.workspace.region_country}"
  }
  item {
    key   = "plan"
    value = noderings_virtual_machine.workspace.plan_code
  }
  item {
    key   = "distro"
    value = noderings_virtual_machine.workspace.distro
  }
  item {
    key   = "billing"
    value = noderings_virtual_machine.workspace.plan_billing_type
  }
  item {
    key   = "ipv4"
    value = noderings_virtual_machine.workspace.ipv4
  }
}
