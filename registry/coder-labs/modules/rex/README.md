---
display_name: Rex
description: Open your workspace's terminals and agents in Rex, from your phone, your Mac, or any other machine, next to your local terminals.
icon: ../../../../.icons/rex.svg
verified: false
tags: [terminal, helper, agent, cli, mobile]
---

# Rex

Pick up your workspace from your phone, your MacBook, or any other machine. [Rex](https://www.superlogical.com/rex) is a terminal and multiplexer from Superlogical with apps for Mac, iPhone, and iPad. This module runs a Rex server in the workspace, so the workspace shows up in Rex next to the terminals on your laptop. Its sessions and AI agents keep running when you close the laptop or lose the connection, and they come back after the workspace restarts.

```tf
module "rex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/rex/coder"
  version  = "1.2.0"
  agent_id = coder_agent.main.id
}
```

## Why Rex

Rex shows every machine's sessions in one list, with a status for each agent. A Coder workspace already keeps your work running after you disconnect. With Rex, you can see and pick it up from wherever you are:

- **From your phone.** Check on Claude Code or Codex from your iPhone, answer its question, and leave it running. Pairing goes through Rex's relays, so you need no VPN, no Tailscale, and no open port.
- **From your Mac.** Rex for Mac connects over Coder SSH, the same way your IDE does.
- **Sessions that last.** Sessions, tabs, and panes come back after a workspace restart, and Claude Code comes back in the same conversation.

## Connect from your phone

Rex for iPhone and iPad pairs with the workspace once, and then reaches it from anywhere.

1. In the workspace, open the **Pair phone** app. It runs `rex pair` in a web terminal and shows a QR code.
2. In Rex on your phone, choose **Remote Hosts**, **Add Host**, then **Pair via QR Code**, and scan the code.
3. Check that the 6-digit code on the phone matches the one in the terminal, and allow it.

If the code doesn't scan, copy the `rex://pair` link that the terminal prints below the code, and paste it in **Add Host** on the phone.

The workspace is now in your phone's host list. The pairing link works for 5 minutes, or until you close the terminal. To see or remove paired devices, run `rex pair list` and `rex pair remove <name>` in the workspace.

## Connect from your Mac

Rex for Mac connects over SSH through Coder.

1. On your Mac, run `coder config-ssh` once, or use [Coder Desktop](https://coder.com/docs/workspaces/desktop).
2. In Rex for Mac, choose **Add Remote Host…** and enter `ssh://<workspace>.coder`.

To check the connection from a terminal on your Mac:

```sh
rex -S ssh://my-workspace.coder ls
```

The module links `rex` into the directory that Coder adds to the `PATH` of every SSH session, so Rex finds it over a non-interactive SSH connection. Any machine with the `rex` CLI and Coder SSH connects the same way.

## Connect over Tailscale

If your devices are on a tailnet, Rex can join it too, and phones and Macs reach the workspace on a tailnet address instead of through Rex's relays. Add `"tailscale"` to `pairing`:

```tf
module "rex" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder-labs/rex/coder"
  version  = "1.2.0"
  agent_id = coder_agent.main.id
  pairing  = ["relay", "tailscale"]
}
```

1. In the workspace, open the **Pair over Tailscale** app. The first time, it prints a Tailscale sign-in link. Open it and approve the workspace's Rex node.
2. The app then shows a QR code with the node's address, `https://<owner>-<workspace>.<tailnet>.ts.net`. Scan it in Rex on a device on the same tailnet, or add the address as a host.

Rex keeps the node's identity in `~/.local/state/rex`, so you sign in once per workspace. To skip the browser sign-in, set `tailscale_auth_key` to an [auth key](https://tailscale.com/kb/1085/auth-keys), for example from a template parameter or a secret. Only the first start uses it. The module sets it as `REX_TAILSCALE_AUTH_KEY` in the workspace, so every process there can read it. Use a one-time key, not a reusable one: once Rex has used it, it can't add another device.

- `tailscale_hostname` sets the device name. It defaults to `<owner>-<workspace>`.
- `tailscale_tags` advertises [ACL tags](https://tailscale.com/kb/1068/tags), such as `["tag:rex"]`. The tags must be allowed for the key or the signed-in user.
- `tailscale_control_url` points the node at another control server, such as [Headscale](https://headscale.net).
- By default, only the node's owner can reach Rex. `tailscale_allow_tailnet_members = true` lets every tailnet member that your ACLs allow reach it, and each of them gets a shell as the workspace user.

Rex pairs over the node's HTTPS address, so the tailnet needs MagicDNS and HTTPS certificates. Right after sign-in, the app waits a few seconds for the certificate.

## What the module does

When the workspace starts, the module:

1. Installs a pinned `rex` under `~/.coder-modules/coder-labs/rex`, links it into `~/.local/bin`, and checks its SHA-256. It needs no root, and it picks the musl build on Alpine.
2. Starts a persistent Rex server (`rex server start`), on your tailnet too with `"tailscale"` in `pairing`. Containers have no systemd, so the module starts the server, not a service. It passes `PATH`, `CODER_*`, and `GIT_*` to the server, so Rex sessions can use Git external auth and the `coder` CLI as `coder ssh` sessions do.
3. Runs `rex skill setup`, so Claude Code and the other agent CLIs in the workspace can use Rex, and Claude Code resumes after a restart.

The install and start logs are in `~/.coder-modules/coder-labs/rex/logs`. The module uses [`coder-utils`](https://registry.coder.com/modules/coder/coder-utils), so you can add your own `pre_install_script` and `post_install_script`, and order other scripts after Rex with its `scripts` output.

## Sessions after a restart

Rex saves sessions in `~/.local/state/rex`. Keep the home directory on a persistent volume, as most templates do, and the sessions come back when the workspace starts again. Programs other than Claude Code come back as a shell in the same directory.

Rex keys saved sessions by the machine ID, which can change when a workspace container is recreated. When no Rex server is running yet, the module lets the workspace take its saved sessions back. Set `restore = false` to start with no sessions.

## Customize

### Set up only some agents

```tf
module "rex" {
  count        = data.coder_workspace.me.start_count
  source       = "registry.coder.com/coder-labs/rex/coder"
  version      = "1.2.0"
  agent_id     = coder_agent.main.id
  skill_agents = ["claude"]
}
```

`rex skill setup` sets up the agents that are installed when the workspace starts. If you install an agent CLI later, run `rex skill setup` again.

### Pass more variables to Rex sessions

The Rex server gives its sessions only the variables that the module names with `--env`. To add variables, such as ones your template sets with `coder_env`, list their names or prefixes:

```tf
module "rex" {
  count      = data.coder_workspace.me.start_count
  source     = "registry.coder.com/coder-labs/rex/coder"
  version    = "1.2.0"
  agent_id   = coder_agent.main.id
  server_env = ["PATH", "CODER_*", "GIT_*", "TZ", "LANG", "LC_*"]
}
```

A running server keeps its environment, so restart it (`rex server stop`, then restart the workspace) to apply changes.

### Run Rex in a systemd slice

To keep Rex sessions out of the Coder agent's process tree, for example in a slice with a memory cap, run `rex server start` under a command prefix:

```tf
module "rex" {
  count                = data.coder_workspace.me.start_count
  source               = "registry.coder.com/coder-labs/rex/coder"
  version              = "1.2.0"
  agent_id             = coder_agent.main.id
  start_command_prefix = ["systemd-run", "--user", "--scope", "--slice=workload.slice", "-p", "OOMPolicy=continue", "--quiet", "--"]
}
```

The prefix applies only to the server that the module starts. If that server stops, a `rex` client that starts a new one does not use the prefix.

### Mac only, on the stable release

Pairing through Rex's relays needs Rex 1.0.2, which is a preview build today. To use the stable 1.0.1 release, turn the Pair phone app off. Pairing over Tailscale works on 1.0.1, so `pairing = ["tailscale"]` is also an option.

```tf
module "rex" {
  count       = data.coder_workspace.me.start_count
  source      = "registry.coder.com/coder-labs/rex/coder"
  version     = "1.2.0"
  agent_id    = coder_agent.main.id
  rex_version = "1.0.1"
  pairing     = []
}
```

### Use the rex in your image

If your image already has Rex, the module can skip the download and use the `rex` on the `PATH`:

```tf
module "rex" {
  count       = data.coder_workspace.me.start_count
  source      = "registry.coder.com/coder-labs/rex/coder"
  version     = "1.2.0"
  agent_id    = coder_agent.main.id
  install_rex = false
}
```

The module checks that it is Superlogical Rex, not the unrelated `rex` that some distributions ship. For the Pair phone app, the image's Rex must be 1.0.2-preview.3 or later.

### Install from a mirror

```tf
module "rex" {
  count           = data.coder_workspace.me.start_count
  source          = "registry.coder.com/coder-labs/rex/coder"
  version         = "1.2.0"
  agent_id        = coder_agent.main.id
  rex_version     = "1.0.2-preview.3"
  download_url    = "https://mirror.example.com/rex/1.0.2-preview.3/rex-linux-amd64.tar.gz"
  download_sha256 = "b60c93aea4073f28208ea5fedc09d151e5b949c677b26930eb3b20ce37af6dd9"
}
```

### Use the newest release

```tf
module "rex" {
  count       = data.coder_workspace.me.start_count
  source      = "registry.coder.com/coder-labs/rex/coder"
  version     = "1.2.0"
  agent_id    = coder_agent.main.id
  rex_version = "latest"
  channel     = "preview"
}
```

Rex publishes only the newest archive in each channel, so `latest` changes over time. Pin a version for repeatable workspaces.

## Network

The module opens no port. It contacts:

- `blob.superlogical.com`, to download Rex when the workspace starts (and to read the release list with `rex_version = "latest"`). With `download_url`, it contacts only your mirror. With `install_rex = false`, it downloads nothing.
- Rex's relays, for phone pairing and for the phone's connection afterwards: `relays.superlogical.com` for the relay list, and relay hosts under `*.relays.superlogical.com`. Rex for Mac over Coder SSH does not use them. Leave `"relay"` out of `pairing` and Rex does not contact them.
- With `"tailscale"` in `pairing`, the Tailscale control server (`controlplane.tailscale.com` and `login.tailscale.com`, or your `tailscale_control_url`), DERP relays (`*.tailscale.com`), and `log.tailscale.com`. Tailscale lists its hosts in [What firewall ports should I open](https://tailscale.com/kb/1082/firewall-ports).

In a restricted network, install from a mirror (or from your image) and set `pairing = []`, or allow `*.relays.superlogical.com` to keep phone pairing. For the hosts that Coder itself contacts, see [Air-gapped deployments](https://coder.com/docs/install/airgap).

## Limits

- Phone pairing needs a preview build of Rex until Superlogical ships 1.0.2 as stable.
- Rex is closed source. Its apps run on Mac, iPhone, and iPad. A Windows client is in alpha, and there is no Linux client.
- A paired phone can use the Rex server as the workspace user until you remove it with `rex pair remove`.
- With Tailscale, each workspace is its own device on the tailnet, next to any Tailscale that the workspace already runs. Remove the devices of deleted workspaces in the Tailscale admin console, or use an ephemeral auth key.
- The `rex` CLI runs on Linux `amd64` and `arm64`.
