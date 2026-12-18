---
display_name: Tailscale Aperture
description: Connect workspace AI agents to Tailscale Aperture, the AI gateway on your tailnet, with each workspace as its owner's own tailnet device.
icon: ../../../../.icons/tailscale.svg
verified: false
tags: [ai, ai-gateway, tailscale, aperture, helper]
---

# Tailscale Aperture

Connect a workspace to [Tailscale Aperture](https://tailscale.com/docs/aperture), the AI gateway on your tailnet. Aperture applies your company's AI policy (model grants, guardrails, quotas, and request logs) to every tool that calls it, so agents in Coder follow the same rules as laptops and CI.

The module installs a pinned [Aperture CLI](https://github.com/tailscale/aperture-cli) and runs `aperture serve`, a small tailnet node that serves Aperture on a fixed local port. It needs no root, no TUN device, and no `tailscaled`. Agent CLIs in the workspace call `http://127.0.0.1:8991` as their model API, and Aperture sees each call as the workspace's tailnet identity.

The recommended setup joins the tailnet as the workspace owner, with their own Tailscale login in Coder. The template holds no Tailscale key:

> [!IMPORTANT]
> This setup needs a Tailscale external auth provider in Coder, with the ID `tailscale`. A Coder admin adds it once per deployment. If your deployment does not have one yet, follow [Set up Tailscale login in Coder](#set-up-tailscale-login-in-coder) first. To skip external auth, [join with an auth key](#join-with-an-auth-key) instead.

```tf
data "coder_external_auth" "tailscale" {
  id = "tailscale"
}

module "tailscale_aperture" {
  count                      = data.coder_workspace.me.start_count
  source                     = "registry.coder.com/coder-labs/tailscale-aperture/coder"
  version                    = "0.1.0"
  agent_id                   = coder_agent.main.id
  tailscale_external_auth_id = data.coder_external_auth.tailscale.id
  aperture_url               = "http://ai"
}
```

`aperture_url` is the Aperture gateway as the tailnet reaches it, for example `http://ai` with MagicDNS.

The module does not configure any agent CLI. Pass its outputs to the agent modules, as in the complete example below.

## Complete example

Claude Code and Codex call Aperture through the bridge, and Aperture holds the provider keys. Each call carries the Coder owner, workspace, and template as headers, so Aperture's log shows where it came from. Add this to a template that has a `coder_agent.main` and `data.coder_workspace.me`, after you [set up Tailscale login in Coder](#set-up-tailscale-login-in-coder):

```tf
data "coder_external_auth" "tailscale" {
  id = "tailscale"
}

module "tailscale_aperture" {
  count                      = data.coder_workspace.me.start_count
  source                     = "registry.coder.com/coder-labs/tailscale-aperture/coder"
  version                    = "0.1.0"
  agent_id                   = coder_agent.main.id
  tailscale_external_auth_id = data.coder_external_auth.tailscale.id
  aperture_url               = "http://ai"
}

module "claude_code" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/coder/claude-code/coder"
  version            = "5.5.3"
  agent_id           = coder_agent.main.id
  workdir            = "/home/coder/project"
  anthropic_base_url = module.tailscale_aperture[0].anthropic_base_url

  # Aperture adds the real key. The placeholder stops Claude Code from asking for a login.
  api_key_helper = {
    script = <<-EOT
      #!/usr/bin/env sh
      echo -
    EOT
  }
}

resource "coder_env" "claude_coder_headers" {
  count    = data.coder_workspace.me.start_count
  agent_id = coder_agent.main.id
  name     = "ANTHROPIC_CUSTOM_HEADERS"
  value    = module.tailscale_aperture[0].anthropic_custom_headers
}

module "codex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/codex/coder"
  version  = "5.5.2"
  agent_id = coder_agent.main.id
  workdir  = "/home/coder/project"

  base_config_toml = <<-EOT
    model_provider = "aperture"
    model = "gpt-6-sol"

    [model_providers.aperture]
    name = "Aperture"
    base_url = "${module.tailscale_aperture[0].openai_base_url}"
    wire_api = "responses"
    http_headers = { ${join(", ", [for k, v in module.tailscale_aperture[0].coder_headers : "\"${k}\" = \"${v}\""])} }
  EOT
}
```

The model names are placeholders: use models that your Aperture grants allow. To also send every call through Coder AI Gateway, see [Coder AI Gateway behind Aperture](#coder-ai-gateway-behind-aperture). The sections below explain each part.

## Set up Tailscale login in Coder

The recommended setup uses Coder [external auth](https://coder.com/docs/admin/external-auth) with a Tailscale OAuth app. When a user logs in with Tailscale on the create page, Tailscale gives Coder a single-use auth key for that user, so the device belongs to the workspace owner. Each developer must be a user in the tailnet.

To check whether your deployment already has the provider, open **Account settings > External Authentication** in Coder. If Tailscale is listed, skip to step 3. You need a tailnet admin for step 1 and a Coder admin for step 2.

1. **Create a Tailscale OAuth app.** Tailscale creates OAuth apps through its API, with an [API access token](https://tailscale.com/kb/1101/api) from the admin console (**Settings > Keys**). Use the scope `auth_keys:create:once` and Coder's callback as the redirect URI. See Tailscale's [device provisioning with OAuth apps](https://tailscale.com/docs/features/oauth-apps/device-provisioning) for details.

   ```shell
   curl -X POST -u "$TS_API_TOKEN:" -H 'Content-Type: application/json' \
     https://api.tailscale.com/api/v2/tailnet/-/oauth-apps \
     -d '{"name":"coder-workspaces","redirectUris":["https://coder.example.com/external-auth/tailscale/callback"],"scopes":["auth_keys:create:once"]}'
   ```

   The response has the app's client ID (`id`) and client secret (`clientSecret`). Keep the secret safe; Tailscale shows it once.

1. **Add it to Coder as an external auth provider.** Set these on the Coder server and restart it. The ID must be `tailscale`, so it matches the callback URL and the template's `coder_external_auth` data source:

   ```shell
   CODER_EXTERNAL_AUTH_0_ID=tailscale
   CODER_EXTERNAL_AUTH_0_TYPE=tailscale
   CODER_EXTERNAL_AUTH_0_DISPLAY_NAME=Tailscale
   CODER_EXTERNAL_AUTH_0_DISPLAY_ICON=/icon/tailscale.svg
   CODER_EXTERNAL_AUTH_0_CLIENT_ID=<id>
   CODER_EXTERNAL_AUTH_0_CLIENT_SECRET=<clientSecret>
   CODER_EXTERNAL_AUTH_0_AUTH_URL=https://login.tailscale.com/a/oauth_authorize
   CODER_EXTERNAL_AUTH_0_TOKEN_URL=https://api.tailscale.com/api/v2/oauth/token
   CODER_EXTERNAL_AUTH_0_SCOPES=auth_keys:create:once
   CODER_EXTERNAL_AUTH_0_NO_REFRESH=true
   ```

   If the deployment already has external auth providers, use the next free number instead of `0`. On Kubernetes, set them as `coder.env` values in the Helm chart. Tailscale's key has no refresh token, so `NO_REFRESH` must be `true`.

1. **Declare it in the template.** Add `data "coder_external_auth" "tailscale"` and pass its ID to the module, as in the examples above. The create page then shows **Login with Tailscale** as required.

On the first start, the start script gets the key from Coder, and the bridge joins with it:

```text
Joining the tailnet as the workspace owner, with the one-time key from their Tailscale login in Coder (external auth "tailscale").
```

Later starts reuse the saved login and need no key. Tailscale rejects the key after its first use, but Coder keeps handing it out until it expires an hour later. So once the bridge has joined, the script removes the owner's Tailscale link in Coder, and the next new workspace asks them to log in with Tailscale again:

```text
Removed the used Tailscale login from Coder, so the next new workspace asks for a new one.
```

To remove the link, the start script calls the Coder API with the owner's session token. Set `unlink_after_join = false` to leave the token out of the script. A second new workspace within the hour then fails to join until the owner unlinks Tailscale in their Coder account settings.

## Join with an auth key

As an alternative, pass a Tailscale auth key. The device then belongs to whoever created the key, or to its tags, so every workspace that uses the key looks like the same identity to Aperture. Use a tagged, ephemeral, reusable key, and keep it in a sensitive variable:

```tf
variable "tailscale_auth_key" {
  type      = string
  sensitive = true
}

module "tailscale_aperture" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/coder-labs/tailscale-aperture/coder"
  version            = "0.1.0"
  agent_id           = coder_agent.main.id
  tailscale_auth_key = var.tailscale_auth_key
}
```

The key takes precedence over `tailscale_external_auth_id`. It goes only to the `aperture serve` process, not to the workspace environment, so agents that run `env` do not see it.

With neither a key nor external auth, the bridge asks for an interactive login, and the start script shows the URL in the agent logs:

```text
Aperture bridge needs a Tailscale login. Open this URL to join the tailnet: https://login.tailscale.com/a/...
```

## How it starts

On every workspace start, the install script installs the Aperture CLI to `$HOME/.local/bin` and verifies the download against the release checksums. It skips the download when that version is already there. It then saves a bridge and an endpoint for `aperture_url` in `~/.config/aperture/settings.json`. Both steps are safe to repeat.

The start script runs `aperture serve` in the background and waits up to `ready_timeout` seconds for the bridge to list models:

```text
Aperture bridge is ready on http://127.0.0.1:8991 with 7 models.
```

Workspace login does not wait for this. If the script stops waiting, the bridge keeps running and serves the port as soon as it joins the tailnet.

The bridge keeps its tailnet login in `~/.config/aperture/bridges/`. Put the home directory on a persistent volume, or each start needs a new key and registers a new device. With an ephemeral key, Tailscale removes the device once it has been offline for a while, and the next start then needs a valid key again.

> [!NOTE]
> The bridge shows in the Tailscale admin console as `aperture-cli-bridge-<id>`. The Aperture CLI has no option to set the device name.

## Claude Code

When Aperture holds the provider keys, Claude Code needs no real key. A key helper that prints a placeholder stops it from asking for a login:

```tf
module "claude_code" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/coder/claude-code/coder"
  version            = "5.5.3"
  agent_id           = coder_agent.main.id
  workdir            = "/home/coder/project"
  anthropic_base_url = module.tailscale_aperture[0].anthropic_base_url

  api_key_helper = {
    script = <<-EOT
      #!/usr/bin/env sh
      echo -
    EOT
  }
}
```

Do not set `enable_ai_gateway` on the Claude Code module. It points Claude Code straight at Coder, so calls skip Aperture. To use Coder AI Gateway too, see [Coder AI Gateway behind Aperture](#coder-ai-gateway-behind-aperture).

## Codex

Codex reads its model provider from `config.toml`:

```tf
module "codex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/codex/coder"
  version  = "5.5.2"
  agent_id = coder_agent.main.id
  workdir  = "/home/coder/project"

  base_config_toml = <<-EOT
    model_provider = "aperture"
    model = "gpt-6-sol"

    [model_providers.aperture]
    name = "Aperture"
    base_url = "${module.tailscale_aperture[0].openai_base_url}"
    wire_api = "responses"
  EOT
}
```

The model names in these examples are placeholders. Use models that your Aperture grants allow.

## Coder AI Gateway behind Aperture

Aperture can forward calls to [Coder AI Gateway](https://coder.com/docs/ai-governance/ai-gateway) instead of straight to Anthropic or OpenAI. Then both see every call: Aperture applies its grants and guardrails to the tailnet user, and AI Gateway applies Coder's budgets and audit to the Coder user.

```text
agent CLI -> bridge (127.0.0.1:8991) -> Aperture -> Coder AI Gateway -> Anthropic / OpenAI
```

1. In the Aperture config, add one provider per API with AI Gateway as its base URL and `"auth_mode": "passthrough"`, so Aperture stores no key and forwards the client's credential. Use the provider paths and model names of your deployment, for example `https://coder.example.com/api/v2/ai-gateway/anthropic` and `https://coder.example.com/api/v2/ai-gateway/openai`.
1. Aperture must reach AI Gateway. Either the Coder access URL is reachable from Aperture (a public URL works), or the Coder server is a device on the same tailnet and the provider uses its tailnet name.
1. Each agent CLI sends the workspace owner's Coder session token in the `x-api-key` header. The bridge removes the `Authorization` header from every request, so a bearer token never reaches Aperture.

```tf
resource "coder_env" "aperture_token" {
  agent_id = coder_agent.main.id
  name     = "CODER_APERTURE_TOKEN"
  value    = data.coder_workspace_owner.me.session_token
}

module "claude_code" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/coder/claude-code/coder"
  version            = "5.5.3"
  agent_id           = coder_agent.main.id
  workdir            = "/home/coder/project"
  anthropic_base_url = module.tailscale_aperture[0].anthropic_base_url

  # Claude Code sends the helper's output as x-api-key.
  api_key_helper = {
    script = <<-EOT
      #!/usr/bin/env sh
      printf '%s' "$CODER_APERTURE_TOKEN"
    EOT
  }
}

module "codex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/codex/coder"
  version  = "5.5.2"
  agent_id = coder_agent.main.id
  workdir  = "/home/coder/project"

  base_config_toml = <<-EOT
    model_provider = "aperture"
    model = "gpt-6-sol"

    [model_providers.aperture]
    name = "Aperture"
    base_url = "${module.tailscale_aperture[0].openai_base_url}"
    wire_api = "responses"
    env_http_headers = { "x-api-key" = "CODER_APERTURE_TOKEN" }
  EOT
}
```

> [!IMPORTANT]
> The session token belongs to the workspace owner, and every process in the workspace can read `CODER_APERTURE_TOKEN`. Aperture forwards the token to the provider's base URL, so only point passthrough providers at a Coder deployment you trust.

## See which workspace made each call

The `coder_headers` output holds `X-Coder-Owner`, `X-Coder-Workspace`, `X-Coder-Workspace-Id`, and `X-Coder-Template`. When agent CLIs send them, Aperture stores them with each request. Claude Code reads extra headers from `ANTHROPIC_CUSTOM_HEADERS`, which is the `anthropic_custom_headers` output:

```tf
resource "coder_env" "claude_coder_headers" {
  count    = data.coder_workspace.me.start_count
  agent_id = coder_agent.main.id
  name     = "ANTHROPIC_CUSTOM_HEADERS"
  value    = module.tailscale_aperture[0].anthropic_custom_headers
}
```

For Codex, add this line to the `[model_providers.aperture]` table:

```toml
http_headers = { ${join(", ", [for k, v in module.tailscale_aperture[0].coder_headers : "\"${k}\" = \"${v}\""])} }
```

To filter by these headers in Aperture, list them under `database.headers.filterable` in the Aperture config, and grant `filterable_headers` to the admins who need them. The workspace sets these headers, so treat them as labels, not as proof of identity. The tailnet identity that Aperture sees is the one to trust.

## Aperture MCP connectors

Aperture's MCP endpoint (Streamable HTTP) is the `mcp_url` output. The connectors it lists depend on the Aperture grants for the workspace's tailnet identity.

```tf
module "claude_code" {
  # ...
  mcp = jsonencode({
    mcpServers = {
      aperture = {
        type = "http"
        url  = module.tailscale_aperture[0].mcp_url
      }
    }
  })
}
```

## Open Aperture from the dashboard

The bridge also serves Aperture's web pages (sessions, usage, and quotas) as the workspace's tailnet identity. They load files from the site root, so the app needs a subdomain, and the deployment needs a [wildcard access URL](https://coder.com/docs/admin/setup#wildcard-access-url):

```tf
resource "coder_app" "aperture" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  slug         = "aperture"
  display_name = "Aperture"
  icon         = "/icon/tailscale.svg"
  url          = module.tailscale_aperture[0].base_url
  subdomain    = true
  share        = "owner"
}
```

## Use a binary from the image

When the image already has the Aperture CLI, set `install_aperture = false`. The module then uses `aperture` from `install_dir` or `PATH`, and downloads nothing.

```tf
module "tailscale_aperture" {
  count                      = data.coder_workspace.me.start_count
  source                     = "registry.coder.com/coder-labs/tailscale-aperture/coder"
  version                    = "0.1.0"
  agent_id                   = coder_agent.main.id
  tailscale_external_auth_id = data.coder_external_auth.tailscale.id
  install_aperture           = false
}
```

## Network access

The workspace contacts:

- `raw.githubusercontent.com` for the release install script, and `github.com` for the release archive and its checksums. Only at install time, and only when `install_aperture` is true and the pinned version is missing.
- Tailscale's control plane and relays (`*.tailscale.com`) to join the tailnet. Direct connections use UDP. Without UDP, traffic goes over Tailscale's relays on HTTPS.
- The Aperture gateway itself, over the tailnet only.
- The Coder access URL, to get the Tailscale key from external auth and to remove the used link.

For a restricted network, bake the CLI into the image and set `install_aperture = false`. The workspace then needs only Tailscale and Coder access.

## Troubleshooting

Logs are in `$HOME/.coder-modules/coder-labs/tailscale-aperture/logs/`: `install.log` and `start.log` for the scripts, and `bridge.log` for `aperture serve`. The bridge's process ID is in `bridge.pid` in the folder above. The start script is saved as `scripts/start.sh` there, and you can run it again to restart the bridge.

- `Log in with Tailscale in Coder to join the tailnet as yourself`: the owner has no Tailscale link in Coder. Log in at the URL, then restart the workspace.
- The model list works, but model calls fail with `403`: Aperture's grants do not allow this tailnet identity, or AI Gateway rejected the token. Check that the client sends `x-api-key`, not `Authorization`.
- `port 8991 is in use by another process`: another program owns the port. Set `port` to a free one.
