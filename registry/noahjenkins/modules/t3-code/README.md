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
- **Tailscale**: Set `tailscale_auth_key` and the module runs a rootless Tailscale node that needs no TUN device or root, then publishes T3 Code with Tailscale Serve. **T3 Code: Pair Device** then shows a QR code that the mobile app can scan. Your tailnet must have [HTTPS certificates](https://tailscale.com/kb/1153/enabling-https) enabled.
- **T3 Connect**: Set `connect_app = true` and open **T3 Code: T3 Connect** to sign the workspace in to your T3 account with a device code.

### Tailscale

Each user joins their own tailnet, so ask for the auth key as a workspace parameter. Create a [reusable, ephemeral, pre-approved auth key](https://tailscale.com/kb/1085/auth-keys). Ephemeral nodes are removed after the workspace stops, and a one-time key cannot sign the workspace in again after that.

```tf
data "coder_parameter" "tailscale_auth_key" {
  name         = "tailscale_auth_key"
  display_name = "Tailscale auth key"
  description  = "Optional. A reusable, ephemeral, pre-approved key for the T3 Code mobile and desktop apps."
  type         = "string"
  default      = ""
  mutable      = true
  styling      = jsonencode({ mask_input = true })
}

module "t3-code" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/noahjenkins/t3-code/coder"
  version            = "1.0.0"
  agent_id           = coder_agent.main.id
  tailscale_auth_key = data.coder_parameter.tailscale_auth_key.value
}
```

Coder stores parameter values in its database, where template administrators can read them. The module passes the key to the workspace in the `CODER_T3_TAILSCALE_AUTH_KEY` environment variable, so any process in the workspace can read it. To limit what a leaked key can do, create it with a tag and an expiry. Under a policy like the one below, a node with the tag can only receive connections from your devices. When the key expires, enter a new one in the workspace parameter.

Your tailnet policy must let your devices reach the workspace on port 443. Tailscale's default policy allows this between a user's own devices. If your policy restricts traffic, create the auth key with a tag such as `tag:coder-workspace`, and grant your devices access to that tag:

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

A tag keeps the grant working when a new ephemeral node replaces the old one with a different address. In a tailnet shared by several people, this grant lets every member reach every tagged workspace, although T3 Code still requires a pairing code. Without a matching grant, the apps report that the environment endpoint timed out, and `tailscaled.log` shows `Drop: ... no rules matched`.

The node is named `<workspace>-<owner>` unless you set `tailscale_hostname`. If Tailscale cannot sign in, T3 Code still starts without it. Do not enable this if the workspace image already runs `tailscaled`.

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

Set `install_t3 = false` when the image already has a `t3` on PATH, for example from `npm install -g t3`. The module then downloads nothing unless Tailscale is enabled.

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

Point the downloads at an internal mirror that copies the release files with the same names. A mirror needs a pinned `t3_version`.

```tf
module "t3-code" {
  count                  = data.coder_workspace.me.start_count
  source                 = "registry.coder.com/noahjenkins/t3-code/coder"
  version                = "1.0.0"
  agent_id               = coder_agent.main.id
  t3_version             = "0.1.16"
  t3_download_url        = "https://artifacts.example.com/t3code/releases/download"
  tailscale_download_url = "https://artifacts.example.com/tailscale/stable"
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

| Endpoint                                                                 | When                                                             | Purpose                                                                               |
| ------------------------------------------------------------------------ | ---------------------------------------------------------------- | ------------------------------------------------------------------------------------- |
| `github.com` and GitHub's release asset hosts                            | Install, unless `install_t3 = false` or `t3_download_url` is set | T3 Code release and `SHA256SUMS`                                                      |
| `pkgs.tailscale.com`                                                     | Install, with Tailscale, unless `tailscale_download_url` is set  | Tailscale release and checksum                                                        |
| `controlplane.tailscale.com`, Tailscale DERP relays, `log.tailscale.com` | Runtime, with Tailscale                                          | Tailnet coordination, relayed traffic, and Tailscale's client logs                    |
| Let's Encrypt, through Tailscale                                         | Runtime, with Tailscale                                          | The HTTPS certificate for Tailscale Serve                                             |
| `accounts.t3.codes`, `relay.t3.codes`                                    | Runtime, after signing in to T3 Connect                          | T3 Connect sign-in and relay                                                          |
| `raw.githubusercontent.com`                                              | Runtime                                                          | T3 Code's agent compatibility manifest                                                |
| `ingest.t3.codes`                                                        | Runtime                                                          | T3 Code's usage telemetry, controlled by T3 Code's `T3CODE_TELEMETRY_ENABLED` setting |

The agents that T3 Code runs also contact their own model providers. The dashboard app and Coder Connect only use the connection between the workspace and Coder. In an air-gapped workspace, set `install_t3 = false` or use a mirror, and leave Tailscale and T3 Connect off.

Browsers load the default app icon from `raw.githubusercontent.com`. If your users' browsers cannot reach it, set `icon` to an image your Coder deployment serves, such as `/icon/t3code.svg` on Coder versions that include it.

## Troubleshooting

Logs are in `~/.coder-modules/noahjenkins/t3-code/logs/`:

- `install.log` and `start.log`: the module's scripts.
- `t3.log`: the T3 Code server. It is readable only by the workspace user because T3 Code prints a pairing token at startup.
- `launcher.log`: the dashboard app's launcher.
- `tailscaled.log`: the Tailscale node, when enabled.

Traffic through Tailscale or T3 Connect does not pass through Coder, so Coder may consider the workspace idle and stop it on schedule while you use the desktop or mobile app.
