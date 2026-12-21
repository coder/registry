terraform {
  required_version = ">= 1.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.12"
    }
  }
}

variable "agent_id" {
  type        = string
  description = "The ID of a Coder agent."
}

variable "workdir" {
  type        = string
  description = "Path to the Expo project in the workspace. `coder-expo start` and the Metro autostart run here. When unset, `coder-expo` uses the directory it is run from."
  default     = null
}

variable "icon" {
  type        = string
  description = "Icon for the Metro app and the module's scripts."
  default     = "https://cdn.simpleicons.org/expo/4630EB"
}

variable "expo_token" {
  type        = string
  description = "Expo access token, exported to the workspace as EXPO_TOKEN so `eas` and Expo Simulators work without a browser login. Create one at https://expo.dev/settings/access-tokens. Leave empty to use a Coder user secret or `eas login` instead."
  default     = ""
  sensitive   = true
}

variable "install_eas_cli" {
  type        = bool
  description = "Whether to install EAS CLI (`eas`) globally with npm. Requires Node.js and npm in the image."
  default     = true
}

variable "eas_cli_version" {
  type        = string
  description = "Version of the eas-cli npm package to install, for example '18.5.0', or 'latest'."
  default     = "latest"
}

variable "npm_registry" {
  type        = string
  description = "npm registry URL to install eas-cli from, for example an internal mirror. Leave empty to use the npm configuration in the image."
  default     = ""
}

variable "metro_port" {
  type        = number
  description = "Port the Metro dev server listens on."
  default     = 8081

  validation {
    condition     = var.metro_port >= 1 && var.metro_port <= 65535
    error_message = "metro_port must be between 1 and 65535."
  }
}

variable "metro_connection" {
  type        = string
  description = "How devices reach Metro. 'coder' serves Metro through the workspace's Coder app URL (requires a wildcard access URL). 'tunnel' uses Expo's tunnel (`expo start --tunnel`), which needs an Expo login. 'local' leaves Metro on localhost for port forwarding."
  default     = "coder"

  validation {
    condition     = contains(["coder", "tunnel", "local"], var.metro_connection)
    error_message = "metro_connection must be one of 'coder', 'tunnel' or 'local'."
  }
}

variable "share" {
  type        = string
  description = "Sharing level of the Metro app. Expo Go on a phone and cloud simulators fetch the bundle without a Coder session, so they need 'public'. 'owner' and 'authenticated' still allow the web preview in a browser."
  default     = "owner"

  validation {
    condition     = contains(["owner", "authenticated", "public"], var.share)
    error_message = "share must be one of 'owner', 'authenticated' or 'public'."
  }
}

variable "start_metro" {
  type        = bool
  description = "Whether to start Metro in the background when the workspace starts. The project in `workdir` must have its dependencies installed."
  default     = false
}

variable "simulators" {
  type        = list(string)
  description = "Platforms that get a dashboard button which opens an Expo Simulators cloud device with the app loaded in Expo Go: 'ios', 'android', or both. Requires an EAS plan with Expo Simulators, an Expo token, a project linked to EAS, and a Metro URL that devices can reach (share = 'public' or metro_connection = 'tunnel')."
  default     = []

  validation {
    condition     = alltrue([for p in var.simulators : contains(["ios", "android"], p)])
    error_message = "simulators entries must be 'ios' or 'android'."
  }
}

variable "simulator_port" {
  type        = number
  description = "Port of the local launcher that serves the simulator apps."
  default     = 19080

  validation {
    condition     = var.simulator_port >= 1 && var.simulator_port <= 65535
    error_message = "simulator_port must be between 1 and 65535."
  }
}

variable "simulator_max_duration_minutes" {
  type        = number
  description = "Stop a simulator session after this many minutes. Capped by the EAS plan's maximum session length."
  default     = 30

  validation {
    condition     = var.simulator_max_duration_minutes >= 1
    error_message = "simulator_max_duration_minutes must be at least 1."
  }
}

variable "simulator_max_idle_minutes" {
  type        = number
  description = "Stop a simulator session after this many minutes without activity, as Expo Simulators measures it."
  default     = 10

  validation {
    condition     = var.simulator_max_idle_minutes >= 1
    error_message = "simulator_max_idle_minutes must be at least 1."
  }
}

variable "simulator_unviewed_timeout_minutes" {
  type        = number
  description = "Stop a simulator session after no simulator page has been open for this many minutes, for example after its tab was closed. Set to 0 to keep sessions running until their idle or duration limit."
  default     = 2

  validation {
    condition     = var.simulator_unviewed_timeout_minutes == 0 || var.simulator_unviewed_timeout_minutes >= 2
    error_message = "simulator_unviewed_timeout_minutes must be 0 or at least 2, because browsers slow the page's checks in background tabs to once a minute."
  }
}

variable "agent_skills" {
  type        = list(string)
  description = "Skills from https://github.com/expo/skills to install for AI agents in the workspace (Coder Agents, Claude Code, Codex and other agents that read ~/.agents/skills). Set to [] to skip."
  default     = ["eas-simulator"]

  validation {
    condition     = alltrue([for s in var.agent_skills : can(regex("^[a-z0-9][a-z0-9-]*$", s))])
    error_message = "agent_skills entries must be skill directory names such as 'eas-simulator'."
  }
}

variable "agent_skills_archive_url" {
  type        = string
  description = "URL of a .tar.gz archive of the https://github.com/expo/skills repository to install skills from. Pin a tag or commit, or point it at an internal mirror."
  default     = "https://codeload.github.com/expo/skills/tar.gz/main"
}

variable "order" {
  type        = number
  description = "The order determines the position of the Expo app in the UI presentation. The lowest order is shown first and apps with equal order are sorted by name (ascending order)."
  default     = null
}

variable "group" {
  type        = string
  description = "The name of a group that the Expo app belongs to."
  default     = null
}

variable "pre_install_script" {
  type        = string
  description = "Custom script to run before the module's install script."
  default     = null
}

variable "post_install_script" {
  type        = string
  description = "Custom script to run after the module's install script."
  default     = null
}

locals {
  # The Coder app slug also names the app's subdomain, which `coder-expo`
  # rebuilds from VSCODE_PROXY_URI at runtime.
  app_slug        = "expo"
  workdir         = var.workdir != null ? trimsuffix(var.workdir, "/") : ""
  module_dir_name = ".coder-modules/coder-labs/expo"

  helper_script = templatefile("${path.module}/scripts/coder-expo.sh.tftpl", {
    ARG_PORT       = tostring(var.metro_port)
    ARG_SLUG       = local.app_slug
    ARG_CONNECTION = var.metro_connection
    ARG_WORKDIR    = local.workdir != "" ? base64encode(local.workdir) : ""
  })

  install_script = templatefile("${path.module}/scripts/install.sh.tftpl", {
    ARG_INSTALL_EAS_CLI = tostring(var.install_eas_cli)
    ARG_EAS_CLI_VERSION = base64encode(var.eas_cli_version)
    ARG_WORKDIR         = local.workdir != "" ? base64encode(local.workdir) : ""
    ARG_AGENT_SKILLS    = join(" ", var.agent_skills)
    ARG_SKILLS_ARCHIVE  = base64encode(var.agent_skills_archive_url)
    ARG_NPM_REGISTRY    = base64encode(var.npm_registry)
    ARG_HELPER_SCRIPT   = base64encode(local.helper_script)
    ARG_LAUNCHER_SCRIPT = length(var.simulators) > 0 ? filebase64("${path.module}/scripts/simulator-launcher.js") : ""
  })

  start_script = templatefile("${path.module}/scripts/start.sh.tftpl", {
    ARG_WORKDIR                = local.workdir != "" ? base64encode(local.workdir) : ""
    ARG_START_METRO            = tostring(var.start_metro)
    ARG_SIMULATORS             = join(" ", local.simulators)
    ARG_SIMULATOR_PORT         = tostring(var.simulator_port)
    ARG_SIMULATOR_MAX_DURATION = tostring(var.simulator_max_duration_minutes)
    ARG_SIMULATOR_MAX_IDLE     = tostring(var.simulator_max_idle_minutes)
    ARG_SIMULATOR_UNVIEWED     = tostring(var.simulator_unviewed_timeout_minutes)
  })

  stop_script = templatefile("${path.module}/scripts/stop.sh.tftpl", {
    ARG_WORKDIR    = local.workdir != "" ? base64encode(local.workdir) : ""
    ARG_SIMULATORS = join(" ", local.simulators)
  })

  simulators = distinct(var.simulators)
  simulator_apps = {
    ios     = { name = "iOS Simulator", icon = "/icon/apple.svg" }
    android = { name = "Android Simulator", icon = "https://cdn.simpleicons.org/android/3DDC84" }
  }
}

resource "coder_env" "expo_token" {
  count    = var.expo_token != "" ? 1 : 0
  agent_id = var.agent_id
  name     = "EXPO_TOKEN"
  value    = var.expo_token
}

# Devices load the app through this app's URL. It is hidden because Metro
# answers browsers with its raw manifest; people use the "connect" app.
resource "coder_app" "metro" {
  agent_id     = var.agent_id
  slug         = local.app_slug
  display_name = "Expo Metro"
  icon         = var.icon
  url          = "http://localhost:${var.metro_port}"
  subdomain    = true
  share        = var.share
  hidden       = true

  # Without autostart, Metro is often not running, and a failing healthcheck
  # would mark the whole workspace unhealthy.
  dynamic "healthcheck" {
    for_each = var.start_metro ? [1] : []
    content {
      url       = "http://localhost:${var.metro_port}/status"
      interval  = 10
      threshold = 60
    }
  }
}

# Opens a terminal that shows QR codes for Expo Go and development builds and
# follows the Metro log, or starts Metro when it is not running.
resource "coder_app" "connect" {
  agent_id     = var.agent_id
  slug         = "${local.app_slug}-connect"
  display_name = "Expo"
  icon         = var.icon
  command      = "$HOME/${local.module_dir_name}/bin/coder-expo connect"
  order        = var.order
  group        = var.group
}

# Each button opens the launcher page, which starts an Expo Simulators session
# and embeds its live preview. The preview controls the device, so only the
# workspace owner can open these apps.
resource "coder_app" "simulator" {
  for_each = toset(local.simulators)

  agent_id     = var.agent_id
  slug         = "${each.key}-simulator"
  display_name = local.simulator_apps[each.key].name
  icon         = local.simulator_apps[each.key].icon
  url          = "http://127.0.0.1:${var.simulator_port}/?platform=${each.key}"
  subdomain    = true
  share        = "owner"
  order        = var.order
  group        = var.group

  lifecycle {
    precondition {
      condition     = local.workdir != ""
      error_message = "simulators requires workdir, the Expo project the simulators load."
    }
  }
}

module "coder_utils" {
  source  = "registry.coder.com/coder/coder-utils/coder"
  version = "0.0.3"

  agent_id            = var.agent_id
  module_directory    = "$HOME/${local.module_dir_name}"
  display_name_prefix = "Expo"
  icon                = var.icon
  pre_install_script  = var.pre_install_script
  install_script      = local.install_script
  post_install_script = var.post_install_script
  start_script        = var.start_metro || length(local.simulators) > 0 ? local.start_script : null
}

# Simulator sessions bill until they stop, so end them with the workspace.
# Stop scripts only run when the template gives the workspace a grace period
# to shut down, such as destroy_grace_seconds on a docker_container.
resource "coder_script" "stop_simulators" {
  count = length(local.simulators) > 0 ? 1 : 0

  agent_id           = var.agent_id
  display_name       = "Expo: Stop Simulators"
  icon               = var.icon
  run_on_stop        = true
  start_blocks_login = false
  timeout            = 60
  script             = local.stop_script
}

output "scripts" {
  description = "Ordered list of coder exp sync names for the coder_script resources this module creates, in run order (pre_install, install, post_install, start). Scripts that were not configured are absent from the list."
  value       = module.coder_utils.scripts
}

output "app_id" {
  description = "ID of the hidden Metro coder_app that devices load the app through."
  value       = coder_app.metro.id
}
