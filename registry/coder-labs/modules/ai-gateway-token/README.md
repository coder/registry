---
display_name: AI Gateway Token
description: Create a narrowly scoped Coder API token for AI Gateway, as an alternative to the workspace owner's session token.
icon: ../../../../.icons/coder.svg
verified: false
tags: [helper, ai, ai-gateway]
---

# AI Gateway Token

Create a Coder API token with narrow scopes for [AI Gateway](https://coder.com/docs/ai-coder/ai-gateway), and pass it to an agent module instead of the workspace owner's session token.

> [!NOTE]
> This module is a workaround until Coder provides a dedicated AI Gateway token for workspaces.
> The token it creates isn't a workspace session token, so AI Gateway doesn't attribute these requests to the workspace.

```tf
module "ai_gateway_token" {
  source  = "registry.coder.com/coder-labs/ai-gateway-token/coder"
  version = "1.0.0"
}

module "claude-code" {
  source            = "registry.coder.com/coder/claude-code/coder"
  version           = "5.6.0"
  agent_id          = coder_agent.main.id
  enable_ai_gateway = true
  ai_gateway_token  = module.ai_gateway_token.token
}
```

## Why

By default, agent modules authenticate with AI Gateway using `data.coder_workspace_owner.me.session_token`, which has the owner's full access to the Coder API.
AI Gateway only needs a token that identifies the user, so admins who want least-privilege credentials in the workspace can use this module instead.

This module uses the session token only in the provisioner, during the build, to create a token with the `user:read_personal` scope.
Only that token is put in the workspace.

## How it works

- Each workspace has one token, named `ai-gateway-<workspace-id>`.
  On each start, the module looks up that token by name, deletes it, then creates a new one, so tokens do not pile up.
- All requests run at apply time. A plan neither deletes nor creates a token.
- Prebuilds get an empty token. The claim build creates a token for the new owner.
- If the Coder API returns an error, the build fails. The module never falls back to the owner's session token.
- The token is not revoked when the workspace stops or is deleted, because Coder deletes the session token before those builds run.
  It stays valid until the next start replaces it, or until it expires after `lifetime_hours`, or after the deployment's default token lifetime when `lifetime_hours` is `0`.

## Requirements

- The provisioner must reach the Coder access URL over HTTPS.
- The provisioner must have `curl`, which deletes the previous token. The Coder server image includes it.
- The `hashicorp/http` provider. Air-gapped deployments must mirror it.
- The owner must be allowed to create API tokens with the requested lifetime.

## Limitations

- AI Gateway does not attribute requests made with this token to the workspace, because it derives the workspace from the name of the workspace session token.
  Requests are still attributed to the owner.
  In a deployment with more than one organization, a request takes the organization of the owner's effective group instead of the workspace's organization.
- A workspace that runs longer than the token lifetime loses AI Gateway access until it restarts.
  Set `lifetime_hours` to cover the longest expected run.
- The token is stored in the Terraform state, as the owner's session token already is.
