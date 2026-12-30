---
display_name: Omnigent
icon: ../../../../.icons/omnigent.svg
description: Run a private Omnigent multi-agent coding server in your workspace.
verified: false
tags: [agent, omnigent, ai, multi-agent]
---

# Omnigent

Run a private [Omnigent](https://github.com/omnigent-dev) multi-agent coding orchestrator server inside your Coder workspace. Each workspace gets its own isolated Omnigent instance with a stable, derived admin password, no shared credentials, no manual password management.

The module installs a pinned Omnigent release from PyPI, verifies `uv` and every Python package against SHA-256 digests bundled with the module, starts the server on a configurable port, waits for the health endpoint, and registers the local workspace as a host. The admin password is derived from the workspace ID at runtime and never stored in Terraform state.

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id
}
```

![Claude Code and Codex running in separate Omnigent sessions](../../.images/omnigent-sessions.gif)

## Use in a template

Add this module to any Coder template that has a Linux `coder_agent`. The module only needs the agent ID. It handles installing `uv`, installing Omnigent, starting the app server, and registering the workspace as an Omnigent host.

For the best multi-agent experience, install and configure any local agent CLIs before the Omnigent host starts. Omnigent snapshots the host's available tools at startup, so Claude Code, Codex, or other harnesses should finish setup first.

### Minimal existing-template integration

Use this when your template already has an agent and you only want the Omnigent app.

```tf
module "omnigent" {
  source  = "registry.coder.com/matifali/omnigent/coder"
  version = "0.1.0"

  agent_id = coder_agent.main.id
}
```

### Full AI workspace integration

Use this pattern when you want Omnigent, Claude Code, Codex, Coder AI Gateway, and a repository workdir in any existing Docker, Kubernetes, or VM template. Replace the Git URL and dependency installer for your base image as needed. The dependency script below targets Ubuntu or Debian images with `apt-get`.

```tf
locals {
  repo_ready_sync_name = "matifali-omnigent-git-clone"

  ai_tools_pre_install_commands = <<-EOT
    missing_packages=()
    command -v curl >/dev/null 2>&1 || missing_packages+=(curl)
    command -v jq >/dev/null 2>&1 || missing_packages+=(jq)
    command -v tmux >/dev/null 2>&1 || missing_packages+=(tmux)
    command -v bwrap >/dev/null 2>&1 || missing_packages+=(bubblewrap)

    need_node=false
    if ! command -v node >/dev/null 2>&1; then
      need_node=true
    elif ! node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 22 ? 0 : 1)' >/dev/null 2>&1; then
      need_node=true
    fi

    if [ "$${#missing_packages[@]}" -eq 0 ] && [ "$${need_node}" = false ]; then
      exit 0
    fi

    if ! command -v apt-get >/dev/null 2>&1; then
      echo "ERROR: missing required AI tool dependencies and apt-get is not available." >&2
      printf 'Missing packages: %s\n' "$${missing_packages[*]:-none}" >&2
      printf 'Need Node.js 22+: %s\n' "$${need_node}" >&2
      exit 1
    fi

    (
      flock 9
      sudo apt-get update

      if [ "$${need_node}" = true ]; then
        if ! command -v curl >/dev/null 2>&1; then
          sudo apt-get install -y curl ca-certificates
        fi
        curl -fsSL https://deb.nodesource.com/setup_22.x | sudo -E bash -
        sudo apt-get install -y nodejs
      fi

      if [ "$${#missing_packages[@]}" -gt 0 ]; then
        sudo apt-get install -y ca-certificates "$${missing_packages[@]}"
      fi
    ) 9>/tmp/coder-ai-tools-apt.lock
  EOT

  codex_pre_install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    coder exp sync want matifali-codex-repo-ready ${local.repo_ready_sync_name}
    coder exp sync start matifali-codex-repo-ready
    coder exp sync complete matifali-codex-repo-ready

    ${local.ai_tools_pre_install_commands}
  EOT

  claude_code_pre_install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    coder exp sync want matifali-claude-code-repo-ready ${local.repo_ready_sync_name}
    coder exp sync start matifali-claude-code-repo-ready
    coder exp sync complete matifali-claude-code-repo-ready

    ${local.ai_tools_pre_install_commands}
  EOT
}

module "git_clone" {
  source  = "registry.coder.com/coder/git-clone/coder"
  version = "2.0.1"

  agent_id    = coder_agent.main.id
  url         = "https://github.com/coder/coder"
  base_dir    = "/home/coder/workspace"
  folder_name = "coder"
  extra_args  = ["--depth=1"]

  post_clone_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    coder exp sync start ${local.repo_ready_sync_name}
    coder exp sync complete ${local.repo_ready_sync_name}
  EOT
}

module "codex" {
  source  = "registry.coder.com/coder-labs/codex/coder"
  version = "5.2.1"

  agent_id           = coder_agent.main.id
  workdir            = module.git_clone.repo_dir
  enable_ai_gateway  = true
  pre_install_script = local.codex_pre_install_script
}

module "claude_code" {
  source  = "registry.coder.com/coder/claude-code/coder"
  version = "5.2.0"

  agent_id           = coder_agent.main.id
  workdir            = module.git_clone.repo_dir
  enable_ai_gateway  = true
  pre_install_script = local.claude_code_pre_install_script
}

module "omnigent" {
  source  = "registry.coder.com/matifali/omnigent/coder"
  version = "0.1.0"

  agent_id = coder_agent.main.id

  # Wait for Claude Code and Codex setup before Omnigent snapshots host tools.
  pre_install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    coder exp sync want matifali-omnigent-ai-tools ${join(" ", concat(module.claude_code.scripts, module.codex.scripts))}
    coder exp sync start matifali-omnigent-ai-tools
    coder exp sync complete matifali-omnigent-ai-tools
  EOT
}
```

When the Codex module uses AI Gateway, the module also adds a `coder-ai-gateway` provider to `~/.omnigent/config.yaml`, because Omnigent 0.27.0 otherwise treats Codex as signed out. It leaves the file alone when you already have Omnigent providers or an `OPENAI_API_KEY`, and it never writes the token.

## Configuration examples

### Custom port

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id
  port     = 7878
}
```

### Additional trusted origins

The module automatically trusts Coder app origins derived from `CODER_AGENT_URL` and `VSCODE_PROXY_URI` when those environment variables are available. If you expose Omnigent through another reverse proxy, add that browser origin explicitly:

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id

  allowed_origins = ["https://omnigent.example.com"]
}
```

### Policies, server-wide

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id

  server_config = <<-YAML
    policies:
      cap_tool_calls:
        type: function
        handler: omnigent.policies.builtins.safety.max_tool_calls_per_session
        factory_params:
          limit: 50
      require_approval:
        type: function
        handler: omnigent.policies.builtins.safety.ask_on_os_tools
  YAML
}
```

### Custom agents

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id

  agents = [
    {
      name    = "reviewer"
      content = <<-YAML
        name: reviewer
        instructions: You are an expert code reviewer. Focus on correctness, security, and clarity.
        executor:
          harness: claude-sdk
          model: claude-sonnet-4-5
      YAML
    }
  ]
}
```

### Bring your own server config file

```tf
module "omnigent" {
  source             = "registry.coder.com/matifali/omnigent/coder"
  version            = "0.1.0"
  agent_id           = coder_agent.main.id
  server_config_path = "/home/coder/.omnigent/server_config.yaml"
}
```

### Use another Omnigent version

You can move to a new Omnigent release without waiting for a new module release. Each module release bundles the hashes for one Omnigent version, so for any other version you pass your own lock file with the hashes of Omnigent and all its dependencies.

Generate it with the script that ships with the module. It needs [uv](https://docs.astral.sh/uv/), and the module is available locally after `terraform init`:

```bash
bash .terraform/modules/omnigent/scripts/lock.sh 0.26.0 > omnigent.lock
```

Save the file next to your template and set both inputs:

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id

  omnigent_version      = "0.26.0"
  omnigent_requirements = file("${path.module}/omnigent.lock")
}
```

If your image already has the requested version, set only `omnigent_version`. The module uses the installed copy and downloads nothing.

### Always use the latest version

Set `omnigent_version = "latest"` to install the newest Omnigent release from PyPI on every workspace start:

```tf
module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id

  omnigent_version = "latest"
}
```

> [!WARNING]
> The module cannot verify Omnigent or its dependencies against known hashes in this mode, so a compromised release reaches your workspaces on their next start. A new release can also break Omnigent without a template change. Use the default pinned version unless you accept both.

If the install fails, for example because PyPI is unreachable, the workspace keeps the version it has.

### Use another uv version

The module installs `uv` only when the image has none. To use another release, copy the digests from the `.sha256` files on its [release page](https://github.com/astral-sh/uv/releases):

```tf
locals {
  uv = {
    version        = "0.14.0"
    sha256_x86_64  = "faea6f7a44be208b108a0356a889cad02491e558920276c8622cf8c9d2caca08"
    sha256_aarch64 = "b2e6fd5c9810c7a510850c23d53b673c46c38cbdf88c20c20a4e2f2fcc6c699c"
  }
}

module "omnigent" {
  source   = "registry.coder.com/matifali/omnigent/coder"
  version  = "0.1.0"
  agent_id = coder_agent.main.id
  uv       = local.uv
}
```

### Restricted networks

If the image already has the requested exact Omnigent version, the install step contacts nothing. Otherwise it needs these hosts:

| Host                                                 | Used for                           |
| ---------------------------------------------------- | ---------------------------------- |
| `github.com`, `release-assets.githubusercontent.com` | `uv`, if the image has none        |
| `releases.astral.sh`                                 | Python 3.12, if the image has none |
| `pypi.org`, `files.pythonhosted.org`                 | Omnigent and its dependencies      |

At runtime, Omnigent connects to the model providers you configure. It also checks PyPI for new releases, which only shows a reminder, and sends telemetry through `config.omnigent-telemetry.io`. Set `OMNIGENT_NO_UPDATE_CHECK=1` and `OMNIGENT_DISABLE_TELEMETRY=1` in the agent's environment to turn these off.

For air-gapped workspaces, use uv's own configuration to install from Artifactory or another internal repository. Preinstall `uv` and Python 3.12 in the image, and add your index to `/etc/uv/uv.toml`:

```toml
[[index]]
url = "https://artifactory.example.com/artifactory/api/pypi/pypi-remote/simple"
default = true
```

You can also set `UV_DEFAULT_INDEX` in the agent's environment instead. For private repositories, see [uv's authentication docs](https://docs.astral.sh/uv/concepts/authentication/). Unless you use `latest`, packages from your repository must still match the locked hashes.

## Upgrading to 0.1.0

- `latest` is no longer the default. Templates that do not set `omnigent_version` now get the pinned, verified version. Set it to `latest` to [keep the old behavior](#always-use-the-latest-version).
- Any other exact version needs `omnigent_requirements`, or must be preinstalled in the image.
- A workspace that already runs something newer than 0.27.0 moves back to 0.27.0 on its existing data. To avoid that, set `latest`, or pin your current version as described in [Use another Omnigent version](#use-another-omnigent-version).
- A copy of the requested version that an earlier module release installed is kept as is. To replace it with a verified install, run `uv tool uninstall omnigent` and restart the workspace.
- The Databricks CLI is no longer installed. Add it to your image if you need `databricks auth login`.

## Troubleshooting

Script logs are written to `~/.coder-modules/matifali/omnigent/logs/`. If the Omnigent app shows as unhealthy or the server fails to start, check:

```bash
cat ~/.coder-modules/matifali/omnigent/logs/server.log
cat ~/.coder-modules/matifali/omnigent/logs/start.log
cat ~/.coder-modules/matifali/omnigent/logs/install.log
cat ~/.coder-modules/matifali/omnigent/logs/host.log
```

The health endpoint is available at `http://localhost:<port>/health`. You can check it directly:

```bash
curl -sf http://localhost:6767/health && echo "healthy" || echo "not ready"
```

### Finding the admin password

The admin password is derived from the workspace ID at runtime. To retrieve it inside the workspace:

```bash
echo -n "$CODER_WORKSPACE_ID" | tr -d '-' | cut -c1-16
```
