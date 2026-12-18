---
display_name: T3 Code
description: Run the T3 Code server in a workspace, open it from the Coder dashboard, and connect the T3 Code desktop and mobile apps.
icon: ../../../../.icons/t3code.png
verified: false
tags: [ai, agent, web, ide, mobile]
---

# T3 Code

Runs [T3 Code](https://github.com/pingdotgg/t3code), a GUI for coding agents such as Codex and Claude Code, in a Coder workspace. Open it in the browser from the Coder dashboard, or connect the T3 Code desktop and mobile apps to the workspace.

![T3 Code opened from the Coder dashboard, with its terminal running in the workspace](../../.images/t3-code.png)

```tf
module "t3-code" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/noahjenkins/t3-code/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  folder   = "/home/coder/project"
}
```

> [!IMPORTANT]
> T3 Code drives agent CLIs that run in the workspace. Install and sign in to the agents you want, for example with the [Claude Code](https://registry.coder.com/modules/coder/claude-code) or [Codex](https://registry.coder.com/modules/coder-labs/codex) modules.

## Requirements

- Linux on x86_64 or arm64 with glibc. Alpine and other musl-based images are not supported.
- `curl`, `tar`, and `sha256sum` in the workspace image.
- `python3` in the workspace image, for the dashboard app.
- A [wildcard access URL](https://coder.com/docs/admin/networking/wildcard-access-url) on the Coder deployment, for the dashboard app. T3 Code cannot run under a path, so the dashboard app only works as a subdomain app.
- No root access. The module installs everything under the home directory and runs as the workspace user.
- Persistent storage for the home directory. T3 Code keeps threads, paired devices, and the T3 Connect sign-in in `~/.t3`; set `data_dir` to move it.

## Open T3 Code from the Coder dashboard

The module adds a **T3 Code** app to the workspace. Clicking it signs the browser in to T3 Code without a pairing code:

1. Coder checks that the user owns the workspace before the request reaches the workspace.
2. A small launcher in the workspace creates a single-use T3 Code pairing token that expires after two minutes.
3. The launcher redirects the browser to T3 Code's own pairing page, on a hidden app named `<slug>-server`. T3 Code exchanges the token for a browser session that lasts 30 days. Opening the app again replaces that browser's session.

The T3 Code server in the workspace runs the agents, so closing the browser tab or the app does not stop a running thread. Reopen T3 Code from any client to continue the same threads. Threads are stored in `data_dir` and survive workspace restarts.

Both apps are shared with the workspace owner only. Anyone who can open T3 Code can run agents and terminals as the workspace user.

## Connect the desktop and mobile apps

T3 Code listens on `127.0.0.1` only. Choose how other devices reach it:

- **Coder Connect**: With [Coder Desktop](https://coder.com/docs/user-guides/desktop), every workspace port is reachable at `<workspace>.coder:<port>`, so the desktop app can connect to `http://<workspace>.coder:3773`. The **T3 Code: Pair Device** app prints a pairing URL for that address. Coder Desktop has no mobile app.
- **Tailscale**: Join the workspace to your tailnet, for example with the [Tailscale module](https://registry.coder.com/modules/dy-ma/tailscale), and set `tailscale = true`. T3 Code then publishes itself with Tailscale Serve, and **T3 Code: Pair Device** shows a QR code that the mobile app can scan.
- **T3 Connect**: Set `connect_app = true` and open **T3 Code: T3 Connect** to sign the workspace in to your T3 account with a device code.

### Tailscale

This module does not install or run Tailscale. With `tailscale = true`, T3 Code publishes itself with Tailscale Serve through the Tailscale node that already runs in the workspace. If Tailscale is not running when T3 Code starts, T3 Code starts without it.

The node needs:

- The workspace user as its [operator](https://tailscale.com/kb/1080/cli#up), because T3 Code runs `tailscale serve` as that user.
- [HTTPS certificates](https://tailscale.com/kb/1153/enabling-https) enabled in your tailnet.

The example below uses the [Tailscale module](https://registry.coder.com/modules/dy-ma/tailscale), which needs `sudo` in the workspace. Each user joins their own tailnet, so it asks for the auth key as a workspace parameter. T3 Code's `pre_install_script` waits for the Tailscale module's scripts, so T3 Code starts after Tailscale is up.

```tf
data "coder_parameter" "tailscale_auth_key" {
  name         = "tailscale_auth_key"
  display_name = "Tailscale auth key"
  description  = "A reusable, ephemeral, pre-approved key for the T3 Code mobile and desktop apps."
  type         = "string"
  mutable      = true
  styling      = jsonencode({ mask_input = true })
}

module "tailscale" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/dy-ma/tailscale/coder"
  version  = "1.0.1"
  agent_id = coder_agent.main.id
  auth_key = data.coder_parameter.tailscale_auth_key.value
  # The workspace's Linux user, so T3 Code can run `tailscale serve`.
  extra_flags = "--operator=coder"
}

module "t3-code" {
  count     = data.coder_workspace.me.start_count
  source    = "registry.coder.com/noahjenkins/t3-code/coder"
  version   = "1.0.0"
  agent_id  = coder_agent.main.id
  tailscale = true

  pre_install_script = <<-EOT
    #!/usr/bin/env bash
    set -euo pipefail
    coder exp sync want t3-code-after-tailscale ${join(" ", module.tailscale[0].scripts)}
    coder exp sync start t3-code-after-tailscale
    coder exp sync complete t3-code-after-tailscale
  EOT
}
```

Create a [reusable, ephemeral, pre-approved auth key](https://tailscale.com/kb/1085/auth-keys) with a tag and an expiry. The Tailscale module advertises `tag:coder-workspace` by default, and ephemeral nodes are removed after the workspace stops, so a one-time key cannot sign the workspace in again.

Your tailnet policy must let your devices reach the workspace on port 443. Grant your devices access to the tag:

```json
{
  "tagOwners": {
    "tag:coder-workspace": ["autogroup:member"]
  },
  "grants": [
    {
      "src": ["autogroup:member"],
      "dst": ["tag:coder-workspace"],
      "ip": ["tcp:443"]
    }
  ]
}
```

A tag keeps the grant working when a new ephemeral node replaces the old one with a different address. In a tailnet shared by several people, this grant lets every member reach every tagged workspace, although T3 Code still requires a pairing code. Without a matching grant, the apps report that the environment endpoint timed out, and the Tailscale daemon's log shows `Drop: ... no rules matched`.

### T3 Connect

```tf
module "t3-code" {
  count       = data.coder_workspace.me.start_count
  source      = "registry.coder.com/noahjenkins/t3-code/coder"
  version     = "1.0.0"
  agent_id    = coder_agent.main.id
  connect_app = true
}
```

## Examples

### Server only, for the desktop and mobile apps

```tf
module "t3-code" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/noahjenkins/t3-code/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  web_app  = false
}
```

### Use T3 Code from the workspace image

Set `install_t3 = false` when the image already has a `t3` on PATH, for example from `npm install -g t3`. The module then downloads nothing.

```tf
module "t3-code" {
  count      = data.coder_workspace.me.start_count
  source     = "registry.coder.com/noahjenkins/t3-code/coder"
  version    = "1.0.0"
  agent_id   = coder_agent.main.id
  install_t3 = false
}
```

### Download from a mirror

Point the download at an internal mirror that copies the release files with the same names. A mirror needs a pinned `t3_version`.

```tf
module "t3-code" {
  count           = data.coder_workspace.me.start_count
  source          = "registry.coder.com/noahjenkins/t3-code/coder"
  version         = "1.0.0"
  agent_id        = coder_agent.main.id
  t3_version      = "0.1.16"
  t3_download_url = "https://artifacts.example.com/t3code/releases/download"
}
```

### Pin a T3 Code release

T3 Code changes its CLI between releases. The module defaults to a release it was tested with; set `t3_version` to choose another.

```tf
module "t3-code" {
  count      = data.coder_workspace.me.start_count
  source     = "registry.coder.com/noahjenkins/t3-code/coder"
  version    = "1.0.0"
  agent_id   = coder_agent.main.id
  t3_version = "0.1.16"
}
```

## Network access

The module contacts these endpoints from the workspace:

| Endpoint                                      | When                                                             | Purpose                                                                               |
| --------------------------------------------- | ---------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `github.com` and GitHub's release asset hosts | Install, unless `install_t3 = false` or `t3_download_url` is set | T3 Code release and `SHA256SUMS`                                                      |
| Let's Encrypt, through Tailscale              | Runtime, with `tailscale = true`                                 | The HTTPS certificate for Tailscale Serve                                             |
| `accounts.t3.codes`, `relay.t3.codes`         | Runtime, after signing in to T3 Connect                          | T3 Connect sign-in and relay                                                          |
| `raw.githubusercontent.com`                   | Runtime                                                          | T3 Code's agent compatibility manifest                                                |
| `ingest.t3.codes`                             | Runtime                                                          | T3 Code's usage telemetry, controlled by T3 Code's `T3CODE_TELEMETRY_ENABLED` setting |

The agents that T3 Code runs also contact their own model providers. The dashboard app and Coder Connect only use the connection between the workspace and Coder. In an air-gapped workspace, set `install_t3 = false` or use a mirror, and leave Tailscale and T3 Connect off.

Browsers load the default app icon from `raw.githubusercontent.com`. If your users' browsers cannot reach it, set `icon` to the URL of an image they can load, such as one hosted on an internal server.

## Troubleshooting

Logs are in `~/.coder-modules/noahjenkins/t3-code/logs/`:

- `install.log` and `start.log`: the module's scripts.
- `t3.log`: the T3 Code server. It is readable only by the workspace user because T3 Code prints a pairing token at startup.
- `launcher.log`: the dashboard app's launcher.

Traffic through Tailscale or T3 Connect does not pass through Coder, so Coder may consider the workspace idle and stop it on schedule while you use the desktop or mobile app.
