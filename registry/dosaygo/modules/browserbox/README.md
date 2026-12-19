---
display_name: BrowserBox
description: Remote browser isolation container with audio, documents, and DevTools (commercial BYOL)
icon: ../../../../.icons/browserbox.svg
verified: false
tags: [browser, isolation, chromium, docker]
---

# BrowserBox

Run [BrowserBox](https://browserbox.io) remote browser isolation in a Coder workspace. Real Chromium runs in a container (`ghcr.io/browserbox/browserbox:21.1.6`) started with the workspace's own Docker daemon, and its viewer opens as a Coder app.

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"
}
```

> [!IMPORTANT]
> BrowserBox is commercial software (Bring Your Own License / BYOL). This module pulls the official container image and does not start without your own license key and explicit agreement (`accept_agreement = true`) to the [DOSAYGO Terms](https://dosaygo.com/terms.txt) and [BrowserBox License](https://github.com/BrowserBox/BrowserBox/blob/main/LICENSE.md). Obtain a commercial license, or start with a 7-day paid evaluation (US$29) or a 14-day organization evaluation, at [browserbox.io/evaluate](https://browserbox.io/evaluate).

## Requirements

- Terraform 1.9 or newer.
- An x86_64 Linux workspace with a Docker daemon **running inside the workspace** (the workspace host's own daemon, Docker Engine inside a Sysbox workspace container, or rootless Docker with `docker_host` set to its socket), and at least 4 GB RAM. A daemon on another host is not supported: the container port is published on the workspace's loopback and the license key file and `data_dir` are bind-mounted on the daemon's host.
- A BrowserBox license key in `license_key_file` (recommended, so the key stays out of Terraform state) or `license_key` (sensitive, but injected with `coder_env` as `BROWSERBOX_LICENSE_KEY`, so every workspace process can read it).
- Subdomain apps need a wildcard access URL on the Coder deployment (`subdomain = true`, the default).

## Getting the license key into the workspace

`/run/secrets/browserbox-license.key` in the examples above is a path you choose; nothing creates it for you, and `/run` is root-owned. The module needs no sudo, so use a file in the workspace home. This example takes the key as a sensitive template variable (set it with `coder templates push --variable browserbox_license=...`; `coder_parameter` has no sensitive option) and passes it to one script, which writes it with mode 600. The module's start script fails with "license_key_file is not readable" if the file is missing:

```tf
variable "browserbox_license" {
  type      = string
  sensitive = true
}

resource "coder_script" "browserbox_license" {
  count        = data.coder_workspace.me.start_count
  agent_id     = coder_agent.main.id
  display_name = "BrowserBox license key"
  run_on_start = true
  script       = <<-EOT
    umask 077
    printf '%s' '${base64encode(var.browserbox_license)}' | base64 -d > "$HOME/.browserbox-license.key"
  EOT
}
```

Then set `license_key_file = "/home/coder/.browserbox-license.key"` (use your workspace user's home). The key is not set as a workspace environment variable, but any process running as the workspace user can still read the file (and the script while it runs). A key passed this way is also stored in Terraform state; use `license_key_file` with a secret mounted by your own platform if that matters to you. The two scripts are not ordered: if the module's start script runs first it exits with the error above, and restarting the workspace fixes it, because the file then exists.

## Docker inside the workspace

The stock Docker starter template (`coder templates init --id docker`) does **not** work as it is: its workspace container has no Docker daemon. Install [Sysbox](https://github.com/nestybox/sysbox) on the Docker host, run the workspace container with its runtime, and start the daemon in the agent's startup script. The starter's image, `codercom/enterprise-base:ubuntu`, already contains Docker Engine and has its user `coder` in the `docker` group; with another image, install Docker Engine and add the workspace user to the `docker` group (`usermod -aG docker <user>`) when building it. A minimal diff to the starter template:

```diff
 resource "docker_container" "workspace" {
   count = data.coder_workspace.me.start_count
   image = "codercom/enterprise-base:ubuntu"
+  runtime = "sysbox-runc"
+  destroy_grace_seconds = 330
   ...
 }

 resource "coder_agent" "main" {
+  startup_script = <<-EOT
+    sudo dockerd >/tmp/dockerd.log 2>&1 &
+  EOT
 }
```

Any process running as the workspace user, including an agent, can control this Docker daemon, which is root-level access: this is safe on Sysbox or VM-backed workspaces only. The module itself uses no sudo; the lines above are for starting the daemon only. See [Docker in workspaces](https://coder.com/docs/admin/templates/extending-templates/docker-in-workspaces) for the options Coder supports.

## Host settings

None beyond a working Docker daemon. Docker's default seccomp profile blocks the user namespaces Chromium's sandbox needs, so Chromium exits with "No usable sandbox" on a stock Ubuntu 24.04 host. The module therefore starts the container with `chrome-seccomp.json`, which ships inside the BrowserBox image at `/usr/local/bin/bbx-docker.d/chrome-seccomp.json` and adds only `clone` and `unshare` to Docker's default profile. The module copies it out of the image into `~/.coder-modules/dosaygo/browserbox/` at start. It does not use `seccomp=unconfined`, add `SYS_ADMIN`, or change `kernel.apparmor_restrict_unprivileged_userns`.

## Security: user namespaces

Chromium's sandbox needs to create user namespaces, so the profile the module uses allows `clone` and `unshare`. A compromised process in the BrowserBox container can therefore create user namespaces too, which gives it access to more kernel code (and more kernel attack surface) than Docker's default profile allows. A kernel bug reached that way is a way out of the container.

- Reasonable: a workspace with its own kernel or VM (a VM per workspace, or a single-user machine), or a node that only runs your own workloads. The kernel bug has nowhere to go but that workspace.
- Risky: a node whose kernel is shared with other people's workspaces. A kernel escape there reaches their workspaces too. Put BrowserBox workspaces on dedicated nodes, or keep the module off shared-kernel pools. A Sysbox workspace container shares the node's kernel, so this applies to it as to any other container.

The module never uses `seccomp=unconfined`, never adds `SYS_ADMIN`, and never turns off Chromium's own sandbox. For kernel, network and secrets isolation around agents and browsers in Coder workspaces, see [Sandbox agents](https://coder.com/docs/admin/templates/extending-templates/sandbox-agents).

## What was tested

On 2026-12-16, with a Coder 2.40.2 server behind HTTPS and a wildcard app address (self-signed certificate, no port in the address), on one Ubuntu 24.04 x86_64 Hetzner VM (kernel 6.8, Docker 29.10.2, `kernel.apparmor_restrict_unprivileged_userns=1` as shipped). In every run below the license certified only where stated, and a page was "shown" only if a screenshot of the Coder app address showed the BrowserBox viewer with a loaded page.

- Workspace that uses the VM's own Docker daemon: Works. License certified, viewer showed duckduckgo.com, stop and start worked.
- Docker workspace container started with the `sysbox-runc` runtime (Sysbox 0.7.2, [Docker in workspaces](https://coder.com/docs/admin/templates/extending-templates/docker-in-workspaces)), Docker Engine running inside it: Works with no extra settings. The workspace container was not privileged, the VM's sysctl was not changed, the module ran unchanged. License certified, 15 Chromium processes, viewer showed duckduckgo.com through the Coder app address (screenshot checked).
- Privileged `docker:dind` sidecar, workspace reaches it with `docker_host = tcp://<sidecar>:2375` (same docs page): Does not work. The BrowserBox container exited before the license step.

Why the sidecar fails: the module's license file and `data_dir` are bind mounts and its port is published on the Docker daemon's host, which here is the sidecar container, not the workspace. The daemon created an empty root-owned directory at the license file's path, and `localhost:8080` in the workspace (where the Coder app points) refused connections. This is the "daemon on another host" case below. The smallest change would be a template that shares the workspace's home and network with the sidecar; that was not tried.

Also seen: stopping the workspace ran the stop script (`docker stop --time 300`, then `docker rm`) and starting it again certified the license on the first try (host-daemon setup). `bun test main.test.ts` and `terraform test` pass.

Not tested: Envbox (Kubernetes only), Sysbox on Kubernetes, rootless Podman, a Docker daemon on another host, gVisor or Kata, arm64, `subdomain = false`, `service_hosts` through Coder, and whether the stop script releases the license seat when the Sysbox workspace container is removed straight away by the template (a container that is killed keeps its seat for several minutes). With the single Coder app, BrowserBox logged "audio service origin is the same as main service origin"; the viewer and page loading worked, audio was not checked.

## Stopping and the license seat

The container is stopped with `docker stop --time 300` and then removed, both when the workspace stops (a `run_on_stop` script) and before each start. A container that is killed instead of stopped keeps its license seat for several minutes, so a quick restart would be refused. The container has no restart policy: it is started each time the workspace starts.

When Docker runs inside the workspace container, removing that container also takes BrowserBox with it. Set `destroy_grace_seconds = 330` on the workspace's `docker_container` so Terraform tries to stop it first and leaves the stop script time to finish (not tested).

## Several workspaces

Each workspace needs its own Docker daemon, so the default container name `browserbox` and port `8080` cannot collide between workspaces. A workspace supports one BrowserBox module. Two instances in the same workspace would share the module directory, the start script and its logs, the sync names and, by default, the data directory, so they overwrite each other.

## External TLS and multiple origins

`tls_mode = "external"` (the default) is for Coder or another proxy terminating TLS. With the default settings one Coder app serves BrowserBox's main origin. Set `service_hosts` only if you serve BrowserBox's four origins (`main`, `audio`, `docs`, `devtools`) yourself: BrowserBox answers HTTP 421 to any other `Host`, so when `service_hosts` is set the module does not create a Coder app. This mode has not been tested.

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"

  service_hosts = {
    main     = "browser.example.com"
    audio    = "audio.example.com"
    docs     = "docs.example.com"
    devtools = "devtools.example.com"
  }
}
```

## Air-gapped or pre-loaded images

Override `image` and set `pull_image = false`. The module then runs every `docker run` with `--pull never`, so a missing image fails at once instead of trying to reach `ghcr.io`.

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"
  image            = "registry.internal.example/browserbox/browserbox:21.1.6"
  pull_image       = false
}
```

The image must contain `/usr/local/bin/bbx-docker.d/chrome-seccomp.json`, as the official one does.

## Logging in from the Coder app

The first time you click the BrowserBox button, BrowserBox shows "Browser unavailable. Reason: missing-login-token". The browser has to log in once with the workspace's token, through the Coder app address. Coder adds a trailing slash to the app path, so the module cannot put `/login?token=...` in the button's URL: BrowserBox answers `/login/?token=...` with 401 Unauthorized.

1. Get the token. If you set `login_token`, it is that value. If not, BrowserBox wrote it in a link of the form `https://localhost:8080/login?token=<token>` in `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container: run `docker exec browserbox cat /home/bbuser/.config/dosaygo/bbpro/login.link` in the workspace. The token is a secret.
2. Click the BrowserBox button. A new tab opens at the Coder app address, for example `https://browserbox--main--workspace--owner.example.com/`.
3. In that tab, keep the host and change the rest of the address to `/login?token=<token>`, then press Enter. BrowserBox logs in and shows the viewer. The login belongs to that tab: a tab opened by clicking the button again shows the message again (seen in headless Chromium), so repeat this step.

![BrowserBox open from the Coder app](../../.images/browserbox.png)

## Network access

With default settings the module and container contact only:

- `ghcr.io` (`ghcr.io/browserbox/browserbox:21.1.6@sha256:6babe0e86d03500a9cb5d8987489c84897c035c4119817502bd2fa0b6b5517c8`): pulled during install when `pull_image = true`.
- `license.dosaygo.com`: contacted by the container at runtime to validate the license key.

## Troubleshooting

- Install and start logs: `~/.coder-modules/dosaygo/browserbox/logs/install.log` and `start.log`.
- Chromium logs: `docker exec browserbox sh -c 'tail -n 20 ~/.config/dosaygo/bbpro/pm2/bb-main/err.log'`. "No usable sandbox" means the container was not started with the seccomp profile above.
- Without `login_token`, BrowserBox generates a login link at `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container (kept under `data_dir`). The link is a secret.
- The module reads only `BROWSERBOX_LICENSE_KEY` and `BROWSERBOX_LOGIN_TOKEN` from the workspace environment, never generic `LICENSE_KEY` or `LOGIN_TOKEN`.
- If `accept_agreement` is `false`, the start script exits with code 2 without starting the container.
