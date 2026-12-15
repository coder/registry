---
display_name: Codex CLI
icon: ../../../../.icons/openai.svg
description: Install and configure the Codex CLI in your workspace.
verified: true
tags: [agent, codex, ai, openai, ai-gateway]
---

# Codex CLI

Install and configure the [Codex CLI](https://github.com/openai/codex) in your workspace.

```tf
module "codex" {
  source         = "registry.coder.com/coder-labs/codex/coder"
  version        = "5.6.0"
  agent_id       = coder_agent.main.id
  openai_api_key = var.openai_api_key
}
```

> [!WARNING]
> If upgrading from v4.x.x of this module: v5 is a major refactor that drops support for Coder Tasks and [Boundary](https://coder.com/docs/ai-coder/agent-firewall). Keep using v4.x.x if you depend on them. See the [PR description](https://github.com/coder/registry/pull/879) for a full migration guide.

## Linux sandbox prerequisites

The workspace image or template should install the distribution's `bubblewrap`
package, which provides `bwrap`. Codex uses the first `bwrap` on `PATH`; its bundled
fallback requires support for unprivileged user namespace creation.

On Ubuntu 24.04, installing the package may not be sufficient: an additional
AppArmor profile may need to be installed and loaded by the workspace or host
administrator. Follow OpenAI's [OS-specific sandbox prerequisites](https://developers.openai.com/codex/concepts/sandboxing#prerequisites).
The module does not install system packages or change host security settings.

After validating the CLI, the module logs a non-fatal warning on Linux when
`bwrap` is missing, including with `install_codex = false` or `manage_config = false`.
A successful `codex --version` or a `bwrap` executable on `PATH` does not verify
that sandboxed commands can run under the workspace's kernel and security policy.

## Existing user-managed configuration

For persistent workspaces where users own their Codex configuration, set
`manage_config = false`. The module will not create, replace, or edit `config.toml`,
including on the first run. Installation and binary validation still run, as does
API-key authentication when explicitly configured. Existing authentication is left in place when no API key is supplied.

```tf
module "codex" {
  source        = "registry.coder.com/coder-labs/codex/coder"
  version       = "5.6.0"
  agent_id      = coder_agent.main.id
  manage_config = false
}
```

Configuration inputs such as MCP servers, model reasoning effort, custom base TOML,
and AI Gateway require configuration management to remain enabled. A `workdir` still
creates the directory when management is disabled, but does not mark it trusted in
Codex. The default (`manage_config = true`) preserves the existing module behavior.

## Examples

### Standalone mode with a launcher app

```tf
locals {
  codex_workdir = "/home/coder/project"
}

module "codex" {
  source         = "registry.coder.com/coder-labs/codex/coder"
  version        = "5.6.0"
  agent_id       = coder_agent.main.id
  workdir        = local.codex_workdir
  openai_api_key = var.openai_api_key
}

resource "coder_app" "codex" {
  agent_id     = coder_agent.main.id
  slug         = "codex"
  display_name = "Codex"
  icon         = "/icon/openai.svg"
  open_in      = "slim-window"
  command      = <<-EOT
    #!/usr/bin/env bash
    set -e
    cd "${local.codex_workdir}"
    codex
  EOT
}
```

> [!NOTE]
> The `coder_app` command re-executes on every pane reconnect. This works for interactive `codex` (which stays alive), but one-shot commands like `codex exec` will re-run each time. For one-shot prompts, use a `coder_script` (runs once at startup) and a `coder_app` that attaches to the existing session (e.g. via tmux/screen).

### Usage with AI Gateway

[AI Gateway](https://coder.com/docs/ai-coder/ai-gateway) is a Premium Coder feature that provides centralized LLM proxy management. Requires Coder >= 2.30.0.

```tf
module "codex" {
  source            = "registry.coder.com/coder-labs/codex/coder"
  version           = "5.6.0"
  agent_id          = coder_agent.main.id
  workdir           = "/home/coder/project"
  enable_ai_gateway = true
}
```

When `enable_ai_gateway = true`, the module configures Codex to use the `aigateway` model provider in `config.toml`. By default it authenticates with the workspace owner's session token, which has full access to the Coder API. To give Codex a token with narrower scopes, use the [ai-gateway-token](https://registry.coder.com/modules/coder-labs/ai-gateway-token) module. AI Gateway doesn't attribute these requests to the workspace; refer to that module's README for details.

```tf
module "ai_gateway_token" {
  source  = "registry.coder.com/coder-labs/ai-gateway-token/coder"
  version = "1.0.0"
}

module "codex" {
  source            = "registry.coder.com/coder-labs/codex/coder"
  version           = "5.6.0"
  agent_id          = coder_agent.main.id
  workdir           = "/home/coder/project"
  enable_ai_gateway = true
  ai_gateway_token  = module.ai_gateway_token.token
}
```

> [!CAUTION]
> `enable_ai_gateway = true` is mutually exclusive with `openai_api_key`. Setting both fails at plan time.

> [!NOTE]
> If you provide a custom `base_config_toml`, the module writes it verbatim and does not inject `model_provider = "aigateway"` automatically. Add it to your config yourself:
>
> ```toml
> model_provider = "aigateway"
> ```

### Advanced Configuration

```tf
module "codex" {
  source         = "registry.coder.com/coder-labs/codex/coder"
  version        = "5.6.0"
  agent_id       = coder_agent.main.id
  workdir        = "/home/coder/project"
  openai_api_key = var.openai_api_key

  codex_version = "0.128.0"

  base_config_toml = <<-EOT
    sandbox_mode = "danger-full-access"
    approval_policy = "never"
    preferred_auth_method = "apikey"
  EOT

  mcp = <<-EOT
    [mcp_servers.GitHub]
    command = "npx"
    args = ["-y", "@modelcontextprotocol/server-github"]
    type = "stdio"
  EOT

  mcp_config_remote_path = [
    "https://example.com/team-mcp-servers.toml",
    "https://raw.githubusercontent.com/your-org/your-repo/main/.codex/mcp.toml",
  ]
}
```

> [!NOTE]
> Servers configured through `mcp` or `mcp_config_remote_path` are appended to `$CODEX_HOME/config.toml` (default: `~/.codex/config.toml`), so they apply to every Codex session in the workspace. Each remote URL should return a body in Codex's native TOML format, e.g.:
>
> ```toml
> [mcp_servers.my-tool]
> command = "my-tool-server"
> args = ["--port", "8080"]
> type = "stdio"
> ```
>
> Fetch failures (network errors or non-2xx responses) log a warning and the install continues with the remaining URLs. Bodies are appended verbatim without further validation, so make sure the URL returns valid Codex TOML.

### Serialize a downstream `coder_script` after the install pipeline

The module exposes the `scripts` output: an ordered list of `coder exp sync` names for the scripts this module creates (pre_install, install, post_install). Scripts that were not configured are absent.

```tf
module "codex" {
  source         = "registry.coder.com/coder-labs/codex/coder"
  version        = "5.6.0"
  agent_id       = coder_agent.main.id
  openai_api_key = var.openai_api_key
}

resource "coder_script" "post_codex" {
  agent_id     = coder_agent.main.id
  display_name = "Run after Codex install"
  run_on_start = true
  script       = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    trap 'coder exp sync complete post-codex' EXIT
    coder exp sync want post-codex ${join(" ", module.codex.scripts)}
    coder exp sync start post-codex

    codex --version
  EOT
}
```

## Configuration

The module writes configuration to `$CODEX_HOME/config.toml` when `CODEX_HOME` is non-empty, and to `$HOME/.codex/config.toml` otherwise. Set `CODEX_HOME` in the environment used by both the install script and the Codex CLI.

When no custom `base_config_toml` is provided, the module uses a minimal default with `preferred_auth_method = "apikey"`. For advanced options, see [Codex config docs](https://developers.openai.com/codex/config-advanced).

When `openai_api_key` is set, the module authenticates with `codex login --with-api-key` over standard input. The key remains in the `OPENAI_API_KEY` workspace environment variable and is not rendered into the install script or written to `auth.json` by the module.

If `install_codex = false`, a working `codex` executable must already be available on `PATH`. Workspace startup fails if the binary is missing or `codex --version` cannot run.

> [!NOTE]
> Content you add outside the managed block is preserved across workspace restarts. The module structures the file as:
>
> ```toml
> # bare keys you add above the managed block (root scope)
> my_flag = true
>
> # >>> coder-managed: codex module >>>
> preferred_auth_method = "apikey"
> # ... module-managed content ...
> # <<< coder-managed: codex module <<<
>
> # [sections] you add below the managed block
> [mcp_servers.my_tool]
> command = "my-tool"
> ```
>
> Two constraints to keep the TOML valid:
>
> - Bare keys you place **above** the managed block must not duplicate keys already inside it (duplicate keys are a TOML error).
> - `[section]` headers you place **below** the managed block must not duplicate a table name already defined inside it (same reason). Bare keys placed after the managed block will fall under whatever `[section]` preceded them — place bare keys above the block to keep them at root scope.

## Troubleshooting

Check the log files in `~/.coder-modules/coder-labs/codex/logs/` for detailed information.

```bash
cat ~/.coder-modules/coder-labs/codex/logs/install.log
cat ~/.coder-modules/coder-labs/codex/logs/pre_install.log
cat ~/.coder-modules/coder-labs/codex/logs/post_install.log
```

## References

- [Codex CLI Documentation](https://github.com/openai/codex)
- [AI Gateway](https://coder.com/docs/ai-coder/ai-gateway)
