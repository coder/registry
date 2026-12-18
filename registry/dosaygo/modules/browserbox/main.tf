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

variable "image" {
  description = "Pinned BrowserBox OCI container image reference."
  type        = string
  default     = "ghcr.io/browserbox/browserbox:21.1.9@sha256:8289b0fd747e4108b55c324d6d6c0d35a1743a83926688e4f2040ad7a11dac92"

  validation {
    condition     = can(regex("^[^\\s'\"]+$", var.image))
    error_message = "image must be a non-empty container image reference without whitespace or quotes."
  }
}

variable "pull_image" {
  description = "Pull the BrowserBox container image during module install. Set to false in air-gapped environments where the image is pre-loaded; start then runs with --pull never and fails if the image is missing."
  type        = bool
  default     = true
}

variable "license_key" {
  description = "Commercial BrowserBox license key (8 groups of 4 uppercase alphanumeric characters separated by hyphens). Injected into the workspace via coder_env rather than written into materialized scripts. Mutually exclusive with license_key_file."
  type        = string
  default     = ""

  validation {
    condition     = var.license_key == "" || can(regex("^[A-Z0-9]{4}(-[A-Z0-9]{4}){7}$", var.license_key))
    error_message = "license_key must be empty or match XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX-XXXX."
  }

  sensitive = true
}

variable "license_key_file" {
  description = "Optional workspace path to a file containing the BrowserBox license key, mounted read-only at /run/browserbox-secrets/license.key. Mutually exclusive with license_key."
  type        = string
  default     = ""

  validation {
    condition     = var.license_key_file == "" || can(regex("^[^\\s'\"]+$", var.license_key_file))
    error_message = "license_key_file must be empty or a valid path without whitespace or quotes."
  }

  validation {
    condition     = !(nonsensitive(var.license_key != "") && var.license_key_file != "")
    error_message = "license_key and license_key_file are mutually exclusive; provide only one."
  }
}

variable "accept_agreement" {
  description = "Set to true to confirm acceptance of the DOSAYGO Terms (https://dosaygo.com/terms.txt) and BrowserBox License (https://github.com/BrowserBox/BrowserBox/blob/main/LICENSE.md). Container startup exits with code 2 until true."
  type        = bool
  default     = false
}

variable "port" {
  description = "Host loopback port mapped to BrowserBox's internal HTTP listener (must stay outside 8886-8889 and 5888)."
  type        = number
  default     = 8080

  validation {
    condition = (
      var.port >= 1 &&
      var.port <= 65535 &&
      floor(var.port) == var.port &&
      var.port != 5888 &&
      (var.port < 8886 || var.port > 8889)
    )
    error_message = "port must be an integer between 1 and 65535, excluding 5888 and 8886-8889."
  }
}

variable "service_hosts" {
  description = "Optional four-origin hostnames for BrowserBox routing (main, audio, docs, devtools). When set, all four must be distinct valid hostnames and the Coder app is not created: you serve the four hostnames yourself. Untested through Coder."
  type = object({
    main     = string
    audio    = string
    docs     = string
    devtools = string
  })
  default = null

  validation {
    condition = var.service_hosts == null ? true : (
      can(regex("^[a-zA-Z0-9.-]+$", var.service_hosts.main)) &&
      can(regex("^[a-zA-Z0-9.-]+$", var.service_hosts.audio)) &&
      can(regex("^[a-zA-Z0-9.-]+$", var.service_hosts.docs)) &&
      can(regex("^[a-zA-Z0-9.-]+$", var.service_hosts.devtools)) &&
      length(distinct([
        var.service_hosts.main,
        var.service_hosts.audio,
        var.service_hosts.docs,
        var.service_hosts.devtools,
      ])) == 4
    )
    error_message = "service_hosts must specify four distinct valid hostnames for main, audio, docs, and devtools."
  }
}

variable "hostname" {
  description = "Fallback single hostname passed as BBX_HOSTNAME when service_hosts is null."
  type        = string
  default     = "localhost"

  validation {
    condition     = can(regex("^[a-zA-Z0-9.-]+$", var.hostname))
    error_message = "hostname must contain only alphanumeric characters, dots, and hyphens."
  }
}

variable "tls_mode" {
  description = "BrowserBox TLS termination mode passed as BBX_TLS_MODE (external when Coder or a reverse proxy terminates TLS)."
  type        = string
  default     = "external"

  validation {
    condition     = contains(["external", "provided", "auto"], var.tls_mode)
    error_message = "tls_mode must be one of: external, provided, auto."
  }
}

variable "sudoless" {
  description = "Set BBX_SUDOLESS=true to skip sudo and renice calls cleanly in unprivileged container runtimes."
  type        = bool
  default     = true
}

variable "login_token" {
  description = "Optional 32 to 128 hex character login token injected via coder_env. If empty, BrowserBox generates one in /home/bbuser/.config/dosaygo/bbpro/login.link."
  type        = string
  default     = ""

  validation {
    condition     = var.login_token == "" || can(regex("^[0-9a-fA-F]{32,128}$", var.login_token))
    error_message = "login_token must be empty or 32 to 128 hexadecimal characters."
  }

  sensitive = true
}

variable "login_at_root" {
  description = "When login_token is set, put it in the app URL as /?token=<token> so the button logs in with no manual step. Needs a BrowserBox image that logs in at / (21.1.8 or later; the default is 21.1.9). Has no effect without login_token. Set to false for an older image."
  type        = bool
  default     = true
}

variable "container_name" {
  description = "Name assigned to the BrowserBox Docker container."
  type        = string
  default     = "browserbox"

  validation {
    condition     = can(regex("^[a-zA-Z0-9][a-zA-Z0-9_.-]*$", var.container_name))
    error_message = "container_name must start with an alphanumeric character and contain only alphanumeric, underscore, dot, or hyphen characters."
  }
}

variable "data_dir" {
  description = "Workspace directory bind-mounted to /home/bbuser inside the BrowserBox container."
  type        = string
  default     = "$HOME/.coder-modules/dosaygo/browserbox/data"
}

variable "shm_size" {
  description = "Shared memory size allocated to the BrowserBox container for Chromium (--shm-size)."
  type        = string
  default     = "1g"

  validation {
    condition     = can(regex("^[0-9]+[bkmgBKMG]?$", var.shm_size))
    error_message = "shm_size must be a valid Docker size value such as 1g or 512m."
  }
}

variable "add_sys_nice" {
  description = "Pass --cap-add SYS_NICE to docker run so BrowserBox can adjust streaming process priority where permitted."
  type        = bool
  default     = false
}

variable "policy" {
  description = "Optional BrowserBox policy as JSON (https://docs.browserbox.io/policy/). Mounted read-only as the container's global policy, /etc/browserbox/policy.json, which a user policy can only tighten."
  type        = string
  default     = ""

  validation {
    condition     = var.policy == "" || can(jsondecode(var.policy))
    error_message = "policy must be empty or a JSON document."
  }
}

variable "docker_host" {
  description = "Optional DOCKER_HOST for a Docker daemon running inside the workspace on a non-default socket (for example rootless Docker). A daemon on another host is not supported: the port is published on loopback and the key file and data_dir are bind-mounted on the daemon's host."
  type        = string
  default     = ""

  validation {
    condition     = var.docker_host == "" || can(regex("^[^\\s'\"]+$", var.docker_host))
    error_message = "docker_host must be empty or a URI without whitespace or quotes."
  }
}

variable "slug" {
  description = "Slug for the BrowserBox coder_app resource."
  type        = string
  default     = "browserbox"

  validation {
    condition     = can(regex("^[a-z0-9](?:[a-z0-9-]*[a-z0-9])?$", var.slug))
    error_message = "slug must contain only lowercase alphanumeric characters and hyphens, starting and ending with an alphanumeric character."
  }
}

variable "display_name" {
  description = "Display name shown in the Coder dashboard for the BrowserBox app."
  type        = string
  default     = "BrowserBox"
}

variable "subdomain" {
  description = "Whether the Coder app uses a dedicated subdomain instead of a path route."
  type        = bool
  default     = true
}

variable "icon" {
  description = "The icon for the BrowserBox app and scripts in the Coder dashboard: a path the Coder deployment serves (/icon/...) or an image URL."
  type        = string
  default     = "/icon/browserbox.svg"

  validation {
    condition     = trimspace(var.icon) != ""
    error_message = "icon must not be empty."
  }
}

variable "share" {
  description = "Who can open the BrowserBox app in Coder: owner, authenticated, or public."
  type        = string
  default     = "owner"

  validation {
    condition     = contains(["owner", "authenticated", "public"], var.share)
    error_message = "share must be one of: owner, authenticated, public."
  }
}

variable "order" {
  description = "Display order of the BrowserBox app in the Coder UI."
  type        = number
  default     = null
}

variable "group" {
  description = "Optional group name for organizing the BrowserBox app in the Coder UI."
  type        = string
  default     = null
}

locals {
  icon             = var.icon
  app_url          = var.login_at_root && nonsensitive(var.login_token != "") ? "http://localhost:${var.port}/?token=${var.login_token}" : "http://localhost:${var.port}"
  module_directory = "$HOME/.coder-modules/dosaygo/browserbox"

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_IMAGE           = var.image
    ARG_PULL_IMAGE      = tostring(var.pull_image)
    ARG_DOCKER_HOST_B64 = var.docker_host != "" ? base64encode(var.docker_host) : ""
  })

  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_IMAGE            = var.image
    ARG_CONTAINER_NAME   = var.container_name
    ARG_PORT             = tostring(var.port)
    ARG_ACCEPT_AGREEMENT = tostring(var.accept_agreement)
    ARG_TLS_MODE         = var.tls_mode
    ARG_SUDOLESS         = tostring(var.sudoless)
    ARG_HOSTNAME         = var.hostname
    ARG_SERVICE_HOSTS_B64 = (
      var.service_hosts != null
      ? base64encode(jsonencode(var.service_hosts))
      : ""
    )
    ARG_DATA_DIR_B64         = base64encode(var.data_dir)
    ARG_SHM_SIZE             = var.shm_size
    ARG_ADD_SYS_NICE         = tostring(var.add_sys_nice)
    ARG_LICENSE_KEY_FILE_B64 = var.license_key_file != "" ? base64encode(var.license_key_file) : ""
    ARG_DOCKER_HOST_B64      = var.docker_host != "" ? base64encode(var.docker_host) : ""
    ARG_PULL_IMAGE           = tostring(var.pull_image)
    ARG_POLICY_B64           = var.policy != "" ? base64encode(var.policy) : ""
  })

  stop_script = templatefile("${path.module}/scripts/stop.sh.tftpl", {
    ARG_CONTAINER_NAME  = var.container_name
    ARG_DOCKER_HOST_B64 = var.docker_host != "" ? base64encode(var.docker_host) : ""
  })
}

resource "coder_script" "stop" {
  agent_id     = var.agent_id
  display_name = "BrowserBox: stop"
  icon         = local.icon
  run_on_stop  = true
  timeout      = 330
  script       = local.stop_script
}

resource "coder_env" "license_key" {
  count    = nonsensitive(var.license_key != "") ? 1 : 0
  agent_id = var.agent_id
  name     = "BROWSERBOX_LICENSE_KEY"
  value    = var.license_key
}

resource "coder_env" "login_token" {
  count    = nonsensitive(var.login_token != "") ? 1 : 0
  agent_id = var.agent_id
  name     = "BROWSERBOX_LOGIN_TOKEN"
  value    = var.login_token
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = local.module_directory
  display_name_prefix = "BrowserBox"
  icon                = local.icon
  install_script      = local.install_script
  start_script        = local.start_script
}

# With service_hosts set, BrowserBox's Nginx answers HTTP 421 to any Host that is not
# one of the four configured names, and Coder forwards its own app hostname. So the
# Coder app exists only when service_hosts is null; with service_hosts, put your own
# proxy in front of the four hostnames. No healthcheck: a GET / probe would get a 421.
resource "coder_app" "browserbox" {
  count        = var.service_hosts == null ? 1 : 0
  agent_id     = var.agent_id
  slug         = var.slug
  display_name = var.display_name
  url          = local.app_url
  icon         = local.icon
  subdomain    = var.subdomain
  share        = var.share
  order        = var.order
  group        = var.group
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the BrowserBox install and start scripts."
  value       = module.coder_utils.scripts
}
