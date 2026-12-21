---
display_name: BrowserBox
description: Remote browser isolation container with audio, documents, and DevTools (commercial BYOL)
icon: ../../../../.icons/browserbox.svg
verified: false
tags: [browser, isolation, chromium, docker]
---

# BrowserBox

Run [BrowserBox](https://browserbox.io) remote browser isolation in a Coder workspace. Real Chromium runs in a container (`ghcr.io/browserbox/browserbox:21.1.9`) started with the workspace's own Docker daemon, and its viewer opens as a Coder app.

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.1.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"
}
```

Before the first apply you need a Docker daemon inside the workspace, a BrowserBox license key and a wildcard access URL on your Coder deployment. See [Requirements](#requirements) below, [Docker in workspaces](https://coder.com/docs/admin/templates/extending-templates/docker-in-workspaces) for the daemon, and [browserbox.io](https://browserbox.io) for a license.

## Clipboard and file transfers

The remote browser runs inside the workspace container; web pages and the browser profile stay there while the viewer receives the rendered session. Copy, paste, downloads, and uploads are **allowed by default** when no policy is configured. BrowserBox can deny each action. A screen photo, screenshot, or transcription can still capture visible content.

To block copy out and downloads for a new instance, run these commands in the workspace after the container starts (replace `browserbox` if you set `container_name`). They create a user policy from the compatibility baseline, then change two controls. If you already have a policy, back it up and edit that policy instead of initializing a new one.

```sh
docker exec -u bbuser browserbox bbx policy init --scope user --baseline compat
docker exec -u bbuser browserbox sh -c 'jq ".featureControls.copy = \"deny\" | .featureControls.downloads = \"deny\"" ~/.config/dosaygo/bbpro/policy/policy.json > /tmp/dlp-policy.json && bbx policy set --scope user --file /tmp/dlp-policy.json'
docker exec -u bbuser browserbox bbx policy check --action copy
docker exec -u bbuser browserbox bbx policy check --action downloads
```

The checks return exit code 2 for deny. Restart the workspace to start a new session with the policy. The user policy is stored under `data_dir` and persists across container recreation. To deny paste or uploads too, set `featureControls.paste` or `featureControls.uploads` to `deny` in the same policy. See the [policy guide](https://docs.browserbox.io/policy/) for validation, other controls and limits. Test the controls in your own deployment before relying on them.

> [!IMPORTANT]
> BrowserBox is commercial software (Bring Your Own License / BYOL). This module pulls the official container image and does not start without your own license key and explicit agreement (`accept_agreement = true`) to the [DOSAYGO Terms](https://dosaygo.com/terms.txt) and [BrowserBox License](https://github.com/BrowserBox/BrowserBox/blob/main/LICENSE.md). Obtain a commercial license, or start with a 7-day paid evaluation (US$29) or a 14-day organization evaluation, at [browserbox.io/evaluate](https://browserbox.io/evaluate).

## Requirements

- Terraform 1.9 or newer.
- An x86_64 Linux workspace with a Docker daemon **running inside the workspace** (the workspace host's own daemon, Docker Engine inside a Sysbox workspace container, or rootless Docker with `docker_host` set to its socket), and at least 4 GB RAM. A daemon on another host is not supported: the container port is published on the workspace's loopback and the license key file and `data_dir` are bind-mounted on the daemon's host.
- A BrowserBox license key in `license_key_file` (recommended, so the key stays out of Terraform state) or `license_key` (sensitive, but injected with `coder_env` as `BROWSERBOX_LICENSE_KEY`, so every workspace process can read it).
- Subdomain apps need a wildcard access URL on the Coder deployment (`subdomain = true`, the default).
- No sudo: the module's install, start and stop scripts do not call `sudo`, and `sudoless = true` (the default) tells BrowserBox to skip its own sudo and renice calls.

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
  version          = "1.1.0"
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
  version          = "1.1.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"
  image            = "registry.internal.example/browserbox/browserbox:21.1.9"
  pull_image       = false
}
```

The image must contain `/usr/local/bin/bbx-docker.d/chrome-seccomp.json`, as the official one does.

## Logging in from the Coder app

With the default image (21.1.9) and `login_token` set, the button logs in with no manual step. The app URL becomes `http://localhost:8080/?token=<token>`; BrowserBox sets its login cookie, redirects to `/?ui=true` without the token, and the viewer opens. The token is stored in the app URL of the template, so anyone who can read the workspace's apps can read it: keep `share = "owner"`.

Otherwise (no `login_token`, `login_at_root = false`, or an image older than 21.1.8) the first visit needs one manual login. Until then the BrowserBox button shows "Browser unavailable. Reason: missing-login-token". A login link cannot go in the app URL: Coder puts the path of the app URL in front of every request it forwards, so each later request (`/login/?ui=true`, scripts, the websocket) would go to the wrong path and BrowserBox would answer 401. The app URL therefore stays `http://localhost:8080`. To log in:

1. Get the token. If you set `login_token`, it is that value. If not, BrowserBox wrote it in a link of the form `https://localhost:8080/login?token=<token>` in `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container: run `docker exec browserbox cat /home/bbuser/.config/dosaygo/bbpro/login.link` in the workspace. The token is a secret.
2. Click the BrowserBox button. A new tab opens at the Coder app address, for example `https://browserbox--main--workspace--owner.example.com/`.
3. In that tab, keep the host and change the rest of the address to `/login?token=<token>`, then press Enter. BrowserBox logs in and shows the viewer.

![BrowserBox open from the Coder app](../../.images/browserbox.png)

After the login the viewer shows the start page:

![BrowserBox viewer after the manual login](../../.images/browserbox-after-login.png)

## Network access

With default settings the module and container contact only:

- `ghcr.io` (`ghcr.io/browserbox/browserbox:21.1.9@sha256:8289b0fd747e4108b55c324d6d6c0d35a1743a83926688e4f2040ad7a11dac92`): pulled during install when `pull_image = true`.
- `license.dosaygo.com`: contacted by the container at runtime to validate the license key.

For a restricted network: `ghcr.io` is not needed when you use your own image and `pull_image = false` (see [Air-gapped or pre-loaded images](#air-gapped-or-pre-loaded-images)). The module has no input to change the license address, so a restricted network has to allow `license.dosaygo.com`. The module's own Terraform source, `registry.coder.com/coder/coder-utils/coder`, is fetched by `terraform init`, not by the workspace.

## Troubleshooting

- Install and start logs: `~/.coder-modules/dosaygo/browserbox/logs/install.log` and `start.log`.
- Chromium logs: `docker exec browserbox sh -c 'tail -n 20 ~/.config/dosaygo/bbpro/pm2/bb-main/err.log'`. "No usable sandbox" means the container was not started with the seccomp profile above.
- Without `login_token`, BrowserBox generates a login link at `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container (kept under `data_dir`). The link is a secret.
- The module reads only `BROWSERBOX_LICENSE_KEY` and `BROWSERBOX_LOGIN_TOKEN` from the workspace environment, never generic `LICENSE_KEY` or `LOGIN_TOKEN`.
- If `accept_agreement` is `false`, the start script exits with code 2 without starting the container.
