---
display_name: Rex
description: Run a Rex server in the workspace, so Rex for Mac shows its sessions next to your other machines.
icon: ../../../../.icons/superlogical.svg
verified: false
tags: [terminal, helper, agent, cli]
---

# Rex

Run a [Rex](https://www.superlogical.com/rex) server in your workspace. Rex is a terminal and multiplexer from Superlogical. With this module, your workspace shows up in Rex for Mac next to the terminals on your laptop. Its sessions keep running when your connection drops, and they come back after the workspace restarts.

```tf
module "rex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/rex/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

When the workspace starts, the module:

1. Installs a pinned `rex` into `~/.local/bin` and checks its SHA-256. It needs no root, and it picks the musl build on Alpine.
2. Starts a persistent Rex server (`rex server start`). Containers have no systemd, so the module starts the server, not a service.
3. Runs `rex skill setup`, so Claude Code and the other agent CLIs in the workspace can use Rex, and Claude Code resumes after a restart.

## Connect from Rex for Mac

Rex for Mac connects over SSH through Coder, so you open no ports and need no Tailscale.

1. On your Mac, run `coder config-ssh` once, or use [Coder Desktop](https://coder.com/docs/workspaces/desktop).
2. In Rex for Mac, choose **Add Remote Host…** and enter `ssh://<workspace>.coder`.

To check the connection from a terminal on your Mac:

```sh
rex -S ssh://my-workspace.coder ls
```

The module links `rex` into the directory that Coder adds to the `PATH` of every SSH session, so Rex finds it over a non-interactive SSH connection.

> [!NOTE]
> This module does not set up Rex for iPhone and iPad yet. Rex for iPhone and iPad cannot use Coder SSH. Today they connect over Tailscale, which this module does not configure.

## Sessions after a restart

Rex saves sessions in `~/.local/state/rex`. Keep the home directory on a persistent volume, as most templates do, and the sessions, tabs, and panes come back when the workspace starts again. Claude Code comes back in the same conversation. Other programs come back as a shell in the same directory.

Rex keys saved sessions by the machine ID, which can change when a workspace container is recreated. When no Rex server is running yet, the module lets the workspace take its saved sessions back. Set `restore = false` to start with no sessions.

## Examples

### Set up only some agents

```tf
module "rex" {
  count        = data.coder_workspace.me.start_count
  source       = "registry.coder.com/coder-labs/rex/coder"
  version      = "1.0.0"
  agent_id     = coder_agent.main.id
  skill_agents = ["claude"]
}
```

Place the module after the agent modules, so their config exists when `rex skill setup` runs.

### Install from a mirror

```tf
module "rex" {
  count           = data.coder_workspace.me.start_count
  source          = "registry.coder.com/coder-labs/rex/coder"
  version         = "1.0.0"
  agent_id        = coder_agent.main.id
  rex_version     = "1.0.1"
  download_url    = "https://mirror.example.com/rex/1.0.1/rex-linux-amd64.tar.gz"
  download_sha256 = "5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac"
}
```

### Use the newest release

```tf
module "rex" {
  count       = data.coder_workspace.me.start_count
  source      = "registry.coder.com/coder-labs/rex/coder"
  version     = "1.0.0"
  agent_id    = coder_agent.main.id
  rex_version = "latest"
  channel     = "preview"
}
```

Rex publishes only the newest archive in each channel, so `latest` changes over time. Pin a version for repeatable workspaces.
