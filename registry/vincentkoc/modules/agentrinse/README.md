---
display_name: AgentRinse
description: Install AgentRinse for on-demand audits of coding-agent storage in persistent workspaces
icon: ../../../../.icons/terminal.svg
verified: false
tags: [helper, cli, storage]
---

# AgentRinse

Add [AgentRinse](https://github.com/vincentkoc/agentrinse) to a Linux workspace that keeps its agent home between starts. The module installs the CLI as the workspace user. Audits and cleanup are user-initiated.

```tf
module "agentrinse" {
  source   = "registry.coder.com/vincentkoc/agentrinse/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

Provide [Node.js 22.12 or newer and npm](https://nodejs.org/en/download) in the workspace image. To pin a different stable AgentRinse release, set `agentrinse_version` in the module block. In the workspace terminal, run:

```sh
export PATH="$HOME/.coder-modules/vincentkoc/agentrinse/bin:$PATH"
agentrinse audit --no-state --json --providers claude,codex,opencode
```

The audit reports which providers were found. `--no-state` leaves the filesystem unchanged. AgentRinse uses its normal configuration and recovery directories under the workspace user's home. Persist that home if users will apply cleanup and use recovery across workspace restarts.

![Stateless audit finding a Claude log store in a Coder workspace](../../.images/agentrinse-workspace-audit.png)

## Installation and network access

Set `agentrinse_version` to an exact published npm version to change the default. A matching installation on the module path or the workspace PATH is reused without contacting npm. Otherwise npm downloads the package and its dependencies from the workspace's configured registry (by default `https://registry.npmjs.org`). Supply an npm mirror in the workspace npm configuration before the agent starts. The audit runs locally.

Installation logs are under `~/.coder-modules/vincentkoc/agentrinse/logs/install.log`. If installation fails, check the workspace Node.js version and access to the configured npm registry.
