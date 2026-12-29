terraform {
  required_version = ">= 1.6"
  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.12"
    }
  }
}

variable "atespace" {
  description = "Private Substrate atespace. Only trusted provisioners and administrators may read actor templates."
  type        = string
  default     = "coder-native"
  validation {
    condition     = can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.atespace))
    error_message = "Use a DNS label for the atespace."
  }
}

variable "image" {
  description = "Linux microVM workspace image with the Coder CLI, pinned by digest."
  type        = string
  validation {
    condition     = can(regex("^[^[:space:]]+@sha256:[a-f0-9]{64}$", var.image))
    error_message = "Pin the workspace image with @sha256:<digest>."
  }
}

variable "token_file" {
  description = "Path to the provisioner's projected Substrate service account token, not the Coder agent token."
  type        = string
  default     = "/var/run/ate/token"
  validation {
    condition     = startswith(var.token_file, "/")
    error_message = "Provide an absolute token file path."
  }
}

variable "prebuild_instances" {
  description = "Number of prebuilds per fixed profile. Each prebuild occupies a worker."
  type        = number
  default     = 0
  validation {
    condition     = var.prebuild_instances >= 0 && floor(var.prebuild_instances) == var.prebuild_instances
    error_message = "Use a nonnegative whole number."
  }
}

data "coder_workspace" "me" {}
data "coder_provisioner" "me" {}

resource "coder_agent" "dev" {
  os   = "linux"
  arch = data.coder_provisioner.me.arch
  dir  = "/home/coder"

  metadata {
    display_name = "Kernel"
    key          = "kernel"
    script       = "uname -r"
    interval     = 600
    timeout      = 5
  }
}

locals {
  actor = "ws-${data.coder_workspace.me.id}"
  cli = {
    SPACE      = var.atespace
    ACTOR      = local.actor
    TOKEN_FILE = var.token_file
  }
  # A cold boot reads the current build's environment, not another VM's memory.
  template = {
    metadata       = { atespace = var.atespace, name = local.actor }
    workerSelector = { matchLabels = { workload = "coder-microvm" } }
    resources      = { limits = { cpuMillicores = 2000, memoryBytes = 4294967296 } }
    snapshotConfig = {
      goldenSnapshotConfig = { mode = "GOLDEN_SNAPSHOT_MODE_DISABLED" }
      preferredFidelity    = "SNAPSHOT_FIDELITY_VOLUMES"
    }
    volumes = [{ name = "home", durableDir = {} }]
    containers = [{
      name            = "workspace"
      image           = var.image
      volumeMounts    = [{ name = "home", mountPath = "/home/coder" }]
      securityContext = { capabilities = { add = ["CHOWN", "SETUID", "SETGID"] } }
      command = ["/bin/sh", "-ec", <<-SH
        chown 1000:1000 /home/coder
        cd /home/coder || exit 1
        exec setpriv --reuid=1000 --regid=1000 --clear-groups --no-new-privs /usr/local/bin/coder agent
      SH
      ]
      env = [
        { name = "HOME", value = "/home/coder" },
        { name = "USER", value = "coder" },
        { name = "CODER_AGENT_URL", value = data.coder_workspace.me.access_url },
        # The agent's Tailscale client otherwise ignores the VM's only address (link-local).
        { name = "AWS_LAMBDA_FUNCTION_NAME", value = "coder-substrate-actor" },
        { name = "AWS_LAMBDA_FUNCTION_VERSION", value = "1" },
        { name = "AWS_LAMBDA_INITIALIZATION_TYPE", value = "on-demand" },
        { name = "AWS_LAMBDA_RUNTIME_API", value = "127.0.0.1:9" },
      ]
    }]
  }
}

# The actor owns the home volume. Its template is immutable, so keep a
# credential-free template for the suspended state and swap on each start.
resource "terraform_data" "actor" {
  input      = local.cli
  depends_on = [terraform_data.custom_check]
  lifecycle {
    precondition {
      condition     = can(regex("^https://[A-Za-z0-9.-]+(:443)?/?$", data.coder_workspace.me.access_url))
      error_message = "Coder must have an HTTPS hostname on port 443."
    }
    ignore_changes = [input.SPACE]
    postcondition {
      condition     = var.atespace == self.input.SPACE
      error_message = "The atespace cannot change."
    }
  }
  provisioner "local-exec" {
    environment = merge(local.cli, {
      TEMPLATE = jsonencode(local.template)
      POLICY   = jsonencode(local.policy)
    })
    command = <<-SH
      set -eu
      ate() { kubectl-ate --token-file="$${TOKEN_FILE}" "$@"; }
      printf '%s' "$${TEMPLATE}" | ate create actor-template -f -
      # Terraform skips destroy provisioners for a failed creation.
      trap 'ate delete actor-template "$${ACTOR}" -a "$${SPACE}"' EXIT
      ate create actor "$${ACTOR}" -a "$${SPACE}" --template "$${ACTOR}"
      trap 'ate delete actor "$${ACTOR}" -a "$${SPACE}" && ate delete actor-template "$${ACTOR}" -a "$${SPACE}"' EXIT
      printf '%s' "$${POLICY}" | ate create egress-policy "$${ACTOR}" -a "$${SPACE}" -f -
      trap - EXIT
    SH
  }
  provisioner "local-exec" {
    when        = destroy
    environment = self.input
    command     = <<-SH
      set -eu
      kubectl-ate --token-file="$${TOKEN_FILE}" delete actor "$${ACTOR}" -a "$${SPACE}"
      kubectl-ate --token-file="$${TOKEN_FILE}" delete actor-template "$${ACTOR}" -a "$${SPACE}"
    SH
  }
}

resource "terraform_data" "running" {
  count            = data.coder_workspace.me.start_count
  depends_on       = [terraform_data.actor]
  input            = local.cli
  triggers_replace = [coder_agent.dev.token, var.image]

  provisioner "local-exec" {
    environment = merge(local.cli, {
      TEMPLATE = sensitive(jsonencode(merge(local.template, {
        metadata = { name = "${local.actor}-run", atespace = var.atespace }
        containers = [merge(local.template.containers[0], {
          env = concat(local.template.containers[0].env, [{ name = "CODER_AGENT_TOKEN", value = coder_agent.dev.token }])
        })]
      })))
    })
    command = <<-SH
      set -eu
      ate() { kubectl-ate --token-file="$${TOKEN_FILE}" "$@"; }
      printf '%s' "$${TEMPLATE}" | ate create actor-template -f -
      trap 'ate delete actor-template "$${ACTOR}-run" -a "$${SPACE}"' EXIT
      ate update actor "$${ACTOR}" -a "$${SPACE}" --template "$${ACTOR}-run"
      trap 'ate update actor "$${ACTOR}" -a "$${SPACE}" --template "$${ACTOR}" && ate delete actor-template "$${ACTOR}-run" -a "$${SPACE}"' EXIT
      ate resume actor "$${ACTOR}" -a "$${SPACE}"
      trap - EXIT
    SH
  }
  provisioner "local-exec" {
    when        = destroy
    environment = self.input
    command     = <<-SH
      set -eu
      ate() { kubectl-ate --token-file="$${TOKEN_FILE}" "$@"; }
      ate suspend actor "$${ACTOR}" -a "$${SPACE}" --mode sync
      ate update actor "$${ACTOR}" -a "$${SPACE}" --template "$${ACTOR}"
      ate delete actor-template "$${ACTOR}-run" -a "$${SPACE}"
    SH
  }
}
