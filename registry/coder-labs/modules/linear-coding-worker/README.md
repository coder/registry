---
display_name: Linear Coding Worker
description: Make a Coder workspace available to Linear as a local coding agent device.
icon: ../../../../.icons/linear.svg
verified: false
tags: [ai, agent, linear]
---

# Linear Coding Worker

Installs the [Linear local coding worker](https://linear.app/docs/workbench) and keeps it running, so the workspace shows up as a device under **Workbench → New chat… → Code → Local**. Linear then runs Claude Code, Codex, or OpenCode inside the workspace using your own agent subscription.

```tf
module "linear_coding_worker" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/linear-coding-worker/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

![The Linear app on a Coder workspace, with the worker install and start logs](../../.images/linear-coding-worker.gif)

## Requirements

- A Linear account with access to [Workbench](https://linear.app/docs/workbench).
- A Claude Code, Codex, or OpenCode login in the workspace.
- A Linux workspace on x64 or arm64 with glibc 2.28 or newer, plus `curl`, `openssl`, `tar`, and `sha256sum`.

Linear's own installer registers a systemd user service, which most workspaces do not have. This module downloads the same signed release, verifies it against Linear's pinned signing key, and runs the worker in the background without systemd. Each workspace start installs the newest build on the selected channel.

## Connect the workspace to Linear

Each workspace signs in to Linear once. The login is stored in `~/.linear/local-coding-worker`, so it survives restarts as long as the home directory is on a persistent volume.

1. On your own computer, forward the port that Linear's login returns to, and leave the command running. Replace `my-workspace` with your workspace's name:

   ```sh
   coder port-forward my-workspace --tcp 47653:47653
   ```

2. Open the **Linear** app on the workspace page, or run `linear-local-coding-worker login` in any workspace terminal.
3. Open the link it prints and approve access. Do this within a few minutes, before the login times out.
4. When the browser says "Login complete", stop the port forward.

Without the Coder CLI on your computer, skip the port forward. After you approve access, the browser lands on a `http://localhost:47653/callback` address that does not load. Copy that address and paste it into the terminal.

The worker connects within a few seconds, and the workspace appears as a device under **Workbench → New chat… → Code → Local**. Opening the **Linear** app again shows what is connected.

Coding sessions use the workspace's existing Claude Code, Codex, or OpenCode login, so an agent that is already signed in needs no extra step. To sign one in for Linear only, run `linear-local-coding-worker login:claude` or `linear-local-coding-worker login:codex`.

## Device name in Linear

Linear names the device after the workspace's hostname, and the worker has no setting to change it. To make devices show up by workspace name, set the hostname in the template:

```tf
# Docker
resource "docker_container" "workspace" {
  hostname = data.coder_workspace.me.name
  # ...
}

# Kubernetes, in the pod spec. Must be a DNS label of at most 63 characters.
hostname = lower(data.coder_workspace.me.name)
```

## Choose the folders agents can use

By default, coding sessions can read and change anything in the home directory. To limit them to specific folders:

```tf
module "linear_coding_worker" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/linear-coding-worker/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  folders  = ["~/src"]
}
```

The module creates folders that do not exist yet. Linear may not select one for you: when you start a chat, open **Source**, pick the folder, and select **Use folder** before you send the first message.

## Choose the release channel

The module installs from Linear's `prod` channel. To try newer builds first, use `beta` or `alpha`:

```tf
module "linear_coding_worker" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/linear-coding-worker/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  channel  = "beta"
}
```

## Restricted networks and file systems

The module writes only under the module directory, the worker's own state directory (`~/.linear/local-coding-worker`), and the install directory, which follows `XDG_DATA_HOME` (default `~/.local/share/linear-coding-worker`). The install script does not write to `/tmp`. The worker itself unpacks a native library into `$TMPDIR` (default `/tmp`) each time it starts, so if `/tmp` is not allowed or is mounted `noexec`, set `TMPDIR` on the agent to a writable directory that allows executables.

If the image already provides the worker, set `install = false`. The module then downloads nothing and only configures and runs the `linear-local-coding-worker` found on `PATH`:

```tf
module "linear_coding_worker" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/linear-coding-worker/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  install  = false
}
```

## Network access

The install script contacts only `https://releases.linear.app/local-coding-worker` to fetch the channel manifest and the release archive. The running worker connects to Linear (`linear.app`) to sign in and receive work, and downloads its agent packages (for example `@anthropic-ai/claude-agent-sdk`) into `~/.linear/local-coding-worker/agent-packages/`. Allow these endpoints, or set `install = false` and provide the worker in the image. The module needs no root access.

## Troubleshooting

Install and start output, and the worker's own log, are in `~/.coder-modules/coder-labs/linear-coding-worker/logs/`.
