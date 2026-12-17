terraform {
  required_version = ">= 1.9"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.12"
    }
    http = {
      source  = "hashicorp/http"
      version = ">= 3.4"
    }
  }
}

variable "scopes" {
  description = "API key scopes for the token. The default lets the token read only the owner's own profile, which is enough to authenticate with AI Gateway."
  type        = list(string)
  default     = ["user:read_personal"]

  validation {
    condition     = length(var.scopes) > 0 && !contains(var.scopes, "coder:all") && !contains(var.scopes, "all")
    error_message = "scopes must be non-empty and must not grant full access."
  }
}

variable "lifetime_hours" {
  description = "How long the token is valid, in hours. 0 uses the deployment's default token lifetime. The token is not revoked when the workspace stops, so it stays valid until the next start replaces it or until it expires."
  type        = number
  default     = 0

  validation {
    condition     = var.lifetime_hours >= 0 && floor(var.lifetime_hours) == var.lifetime_hours
    error_message = "lifetime_hours must be a whole number greater than or equal to 0."
  }
}

data "coder_workspace" "me" {}

data "coder_workspace_owner" "me" {}

# The owner's session token has full access to the Coder API. It is used here
# only by the provisioner, during the build, to create a token with narrow
# scopes. Only that narrow token is returned to the template.
#
# Each workspace has one token with a fixed name. A start deletes the token
# from the previous start, then creates a new one, so tokens do not pile up.
# Coder deletes the session token before a stop build runs, so a stop can't
# delete the token. It stays valid until the next start or until it expires.
#
# A prebuild gets no token; the claim build creates one for the new owner.
locals {
  mint = (
    data.coder_workspace.me.start_count > 0 &&
    !data.coder_workspace.me.is_prebuild &&
    data.coder_workspace_owner.me.session_token != ""
  )
  keys_url   = "${data.coder_workspace.me.access_url}/api/v2/users/me/keys"
  token_name = "ai-gateway-${data.coder_workspace.me.id}"
  token_url  = "${local.keys_url}/tokens/${local.token_name}"
  previous_token_id = join("", [
    for t in data.http.existing_token : jsondecode(t.response_body).id if t.status_code == 200
  ])
  # timestamp() is unknown until apply, so this header defers every request
  # to apply. A plan neither deletes nor creates a token.
  request_headers = {
    "Coder-Session-Token" = data.coder_workspace_owner.me.session_token
    "Content-Type"        = "application/json"
    "X-Build-Time"        = timestamp()
  }
}

data "http" "existing_token" {
  count           = local.mint ? 1 : 0
  url             = local.token_url
  request_headers = local.request_headers

  lifecycle {
    postcondition {
      condition     = contains([200, 404], self.status_code)
      error_message = "Could not look up the AI Gateway token: HTTP ${self.status_code}."
    }
  }
}

# Deletes the token from the previous start, so the name is free again. The
# http data source can't send DELETE, so curl on the provisioner does it.
# timestamp() replaces this resource on every start, which runs the command.
resource "terraform_data" "delete_previous_token" {
  count            = local.mint ? 1 : 0
  triggers_replace = timestamp()

  provisioner "local-exec" {
    command = <<-EOT
      [ -n "$KEY_ID" ] || exit 0
      status=$(curl -sS -o /dev/null -w '%%{http_code}' -X DELETE \
        -H "Coder-Session-Token: $CODER_SESSION_TOKEN" "$KEYS_URL/$KEY_ID")
      case "$status" in
        204 | 404) ;;
        *)
          echo "Could not delete the previous AI Gateway token: HTTP $status." >&2
          exit 1
          ;;
      esac
    EOT
    environment = {
      CODER_SESSION_TOKEN = data.coder_workspace_owner.me.session_token
      KEYS_URL            = local.keys_url
      KEY_ID              = local.previous_token_id
    }
  }
}

data "http" "token" {
  count           = local.mint ? 1 : 0
  url             = "${local.keys_url}/tokens"
  method          = "POST"
  request_headers = local.request_headers
  request_body = jsonencode(merge(
    {
      token_name = local.token_name
      scopes     = var.scopes
    },
    # The API takes the lifetime in nanoseconds.
    var.lifetime_hours > 0 ? { lifetime = var.lifetime_hours * 3600 * 1000000000 } : {},
  ))

  depends_on = [terraform_data.delete_previous_token]

  lifecycle {
    postcondition {
      condition     = self.status_code == 201
      error_message = "Could not create the AI Gateway token: HTTP ${self.status_code}."
    }
  }
}

output "token" {
  description = "A Coder API token with only the requested scopes. Empty for prebuilds and stopped workspaces."
  value       = local.mint ? jsondecode(data.http.token[0].response_body).key : ""
  sensitive   = true
}
