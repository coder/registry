terraform {
  required_version = ">= 1.7"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.20.0"
    }
  }
}

locals {
  launcher_url = join("", [
    "orrisdev://coder/open?deployment=", urlencode(var.deployment_origin),
    "&workspace=", urlencode(var.workspace_id),
    "&config=", urlencode(var.config_path),
    "&folder=", urlencode(var.workspace_folder),
    "&app=", urlencode(var.helper_slug),
  ])
}

moved {
  from = coder_app.orrisdev_helper[0]
  to   = coder_app.orrisdev_helper
}

moved {
  from = coder_app.open_in_orrisdev[0]
  to   = coder_app.open_in_orrisdev
}

resource "coder_app" "orrisdev_helper" {
  agent_id     = var.subagent_id
  slug         = var.helper_slug
  display_name = var.helper_display_name
  icon         = "/icon/terminal.svg"
  url          = var.helper_loopback_url
  subdomain    = true
  share        = "owner"
}

resource "coder_app" "open_in_orrisdev" {
  agent_id     = var.subagent_id
  slug         = var.open_slug
  display_name = var.open_display_name
  icon         = "/icon/code.svg"
  external     = true
  order        = var.open_order
  url          = local.launcher_url

  lifecycle {
    precondition {
      condition     = var.open_slug != var.helper_slug
      error_message = "Helper and launcher must have distinct workspace app slugs."
    }
    precondition {
      condition     = length(local.launcher_url) <= 16384
      error_message = "The encoded launcher URL exceeds OrrisDev's 16384-byte limit."
    }
  }
}
