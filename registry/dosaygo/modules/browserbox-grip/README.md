---
display_name: Grip for BrowserBox
description: Let a coding agent in the workspace drive the BrowserBox browser with Grip, over the command line or MCP (commercial BYOL)
icon: ../../../../.icons/browserbox.svg
verified: false
tags: [browser, agent, mcp, automation]
---

# Grip for BrowserBox

[Grip](https://gripui.com) (`gripui`) is a command line tool and MCP server that lets a coding agent use a web browser: it lists the actions on a page as numbers, and the agent picks one. This module installs Grip in the workspace and attaches it to the browser started by the [BrowserBox module](https://registry.coder.com/modules/dosaygo/browserbox). The agent works in the same browser you watch in the BrowserBox app, and the workspace needs no browser of its own.

```tf
module "browserbox_grip" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox-grip/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/grip-license.key"
}
```

![Workspace terminal: the Grip license check passes, then Grip opens example.com in BrowserBox and lists its link](../../.images/browserbox-grip.png)

> [!IMPORTANT]
> Grip is commercial software. It needs its own license key, separate from the BrowserBox key, and will not connect without one. `accept_agreement = true` accepts the [Grip EULA](https://gripui.com/eula). The Pro Runner plan covers containers, virtual machines and headless use, on up to 3 activations at a time. Each running workspace is one activation: see [License key](#license-key). See [pricing](https://gripui.com/pricing).

## Requirements

- The [BrowserBox module](https://registry.coder.com/modules/dosaygo/browserbox) in the same workspace, with its own license and a Docker daemon running inside the workspace. If you change `container_name`, `port` or `docker_host` there, set the same value here.
- An x86_64 Linux workspace with `curl`, `tar` and `sha256sum`. Grip has no Linux arm64 build.
- A Docker setup where the workspace can reach a container by its own address. That is the normal case for Docker Engine on Linux. It is not the case for rootless Docker.
- Terraform 1.9 or newer.
- Sysbox 0.7.0 or newer, if the workspace runs its Docker daemon with Sysbox. With 0.6.7 and Docker 28.5.2, the BrowserBox container did not start; 0.7.2 worked.

## Use it with BrowserBox and Claude Code

The `mcp` output fits the `mcp` input of the [Claude Code module](https://registry.coder.com/modules/coder/claude-code).

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.1.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/home/coder/.browserbox-license.key"
}

module "browserbox_grip" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox-grip/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/home/coder/.grip-license.key"
}

module "claude-code" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/coder/claude-code/coder"
  version  = "5.5.3"
  agent_id = coder_agent.main.id
  mcp      = module.browserbox_grip[0].mcp
}
```

For Codex, run `codex mcp add gripui -- gripui mcp` in the workspace.

The Grip profile attached to BrowserBox is called `browserbox`. The MCP tool does not pick it by itself, so tell the agent, for example in `CLAUDE.md` or `AGENTS.md`:

```text
To use the web browser, call the gripui tool with profile "browserbox".
Start with ["go", "<url>"], then ["hud"] to see the numbered actions, then ["do", "<number>"], then ["hud"] again.
```

## Use it from the terminal

An agent without MCP, or a person, can run the same commands in the workspace:

```sh
gripui --profile browserbox go https://example.com
gripui --profile browserbox hud  # numbered actions on the page
gripui --profile browserbox do 1 # act on one
gripui --profile browserbox hud  # look again
```

`gripui teach` writes Grip's own usage guide into the skill directories of Claude Code, Codex, Gemini CLI, Copilot and Grok. The module does not run it for you.

If BrowserBox was restarted while the workspace was running, attach Grip again with `~/.coder-modules/dosaygo/browserbox-grip/scripts/start.sh`.

## License key

- `license_key_file` is a path in the workspace; nothing creates the file for you. The BrowserBox module's README shows [a script that writes such a file](https://registry.coder.com/modules/dosaygo/browserbox).
- `license_key` is passed as the environment variable `GRIP_LICENSE_KEY`. It is stored in Terraform state, and every process in the workspace can read it.
- With neither, the start script stops with an error. You can then run `gripui license activate <key>` and the start script above by hand. The module does not deactivate a license you activated yourself.

To use `license_key`, pass it from a sensitive template variable, so that the key is not written in the template:

```tf
variable "grip_license_key" {
  type      = string
  sensitive = true
}

module "browserbox_grip" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox-grip/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key      = var.grip_license_key
}
```

The module activates the key when the workspace starts and deactivates it when the workspace stops. The stop script only runs if your template stops the workspace instead of killing it. With a `docker_container` workspace, set this on the container, or the activation stays in use after a stop:

```tf
resource "docker_container" "workspace" {
  destroy_grace_seconds = 330
}
```

Grip counts activations by `/etc/machine-id` and the path of the home directory. Some images ship with a fixed id, and `codercom/enterprise-base:ubuntu` does, so all workspaces built from it would look like the same machine. The start script therefore writes an id made from the Coder workspace id to `/etc/machine-id`, the same one on every start. This needs root or passwordless `sudo`. Without it, the script logs a warning and carries on with the id that is there.

To keep the id that came with the image, set `per_workspace_machine_id = false`. The start script then only creates a missing or empty id.

```tf
module "browserbox_grip" {
  count                    = data.coder_workspace.me.start_count
  source                   = "registry.coder.com/dosaygo/browserbox-grip/coder"
  version                  = "1.0.0"
  agent_id                 = coder_agent.main.id
  accept_agreement         = true
  license_key_file         = "/run/secrets/grip-license.key"
  per_workspace_machine_id = false
}
```

> [!NOTE]
> With `per_workspace_machine_id = false`, workspaces with the same id share one activation. When a second one activates, it takes over the activation of the first, and the license service then refuses to renew the first. Grip has to renew every 5 hours. To avoid that, empty the file at the start of the container's entrypoint, before the Coder agent starts: `sudo truncate -s 0 /etc/machine-id`.

## Security

- Grip gets full control of the BrowserBox browser, including any site you are signed in to there. Everything that runs as the workspace user can use it, not only your agent.
- Grip connects to BrowserBox's engine port (`port` + 1) on the container's own address. The module publishes no port. BrowserBox answers there only with its login token.
- The token is passed to `gripui` as a command argument and saved in Grip's profile in the home directory. The module does not print it.
- By default the start script needs root or passwordless `sudo`, to write `/etc/machine-id`. Other software in the workspace that reads that file sees the new id. Set `per_workspace_machine_id = false` to skip the change.

## Network access

The workspace needs HTTPS access to these hosts:

| Host                                   | When                                                                 | What for                                              |
| -------------------------------------- | -------------------------------------------------------------------- | ----------------------------------------------------- |
| `github.com`                           | Install                                                              | Grip 6.5.3 release archive                            |
| `release-assets.githubusercontent.com` | Install                                                              | Where GitHub redirects that download                  |
| `gripui.com`                           | Workspace start and stop, and at least every 5 hours while Grip runs | License activation, validation, renewal, deactivation |

The BrowserBox container loads the web pages, not Grip.

The archive is checked against a pinned SHA-256. If the workspace cannot reach GitHub, copy the archive to a server it can reach and set `download_url` and `download_sha256` together. This is the checksum of the Grip 6.5.3 archive:

```tf
module "browserbox_grip" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox-grip/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/grip-license.key"
  download_url     = "https://artifacts.example.com/gripui/v6.5.3/gripui-linux-x64.tar.gz"
  download_sha256  = "5cdd46a33970474b535ab6f281f91b9f026d9846b6921482c3852960ac62aa89"
}
```

There is no mirror for the license service, so the module does not work in a fully air-gapped workspace.

## What was tested

On 2026-12-22, on Ubuntu 24.04 x86_64 (Docker 27.5.1) with BrowserBox 21.1.9 started by the BrowserBox module's own script: the install script; the start script waiting for a restarting BrowserBox and reaching its login page and engine port on the container's address (with a stand-in for the `gripui` binary); and, separately, Grip 6.3.2 on another machine driving that BrowserBox over a tunnel, from the terminal and through `gripui mcp`.

On the same day, in a Docker workspace on Coder 2.40.2 (Ubuntu 24.04 x86_64, Docker 29.10.2, image `codercom/enterprise-base:ubuntu`), without a Grip license key: the install, the `/etc/machine-id` step with the file present, missing and empty, the start script ending with its license error (Coder then marks the workspace's startup script as failed), and the stop script.

On 2026-12-23, on Coder 2.40.2 (Ubuntu 24.04 x86_64, Docker 28.5.2, Sysbox 0.7.2, image `codercom/enterprise-base:ubuntu`), with license keys:

- One workspace with both modules, BrowserBox 21.1.6 and Grip 6.5.3: Grip attached to BrowserBox, opened example.com and followed its link, from the terminal and through `gripui mcp`. `coder stop` gave the activation back. A second run, with version 1.1.0 of the BrowserBox module (BrowserBox 21.1.9) and `per_workspace_machine_id` at its default, reached the same attach on its first start, and Grip opened example.com and listed its link from the terminal.
- Two workspaces with the same Grip key and this module only, without BrowserBox and without a change to the template. They had different ids and used two activations, and `gripui license validate` passed in both after both had started. Stopping the first gave its activation back, so a stopped workspace does not hold one. After its next start it had the same `/etc/machine-id` as before and a new activation, and the second still validated.
- Earlier the same day, two workspaces with the image's own `/etc/machine-id`, which is what `per_workspace_machine_id = false` leaves in place: they shared one activation, and `gripui license validate` was refused in the first workspace after the second had started. Two more, with the file emptied in the entrypoint, used two activations. This was run before the variable existed.

Not tested yet: a Kubernetes template, or rootless Docker.
