---
display_name: BrowserBox
description: Remote browser isolation container with audio, documents, and DevTools (commercial BYOL)
icon: ../../../../.icons/browserbox.svg
verified: false
tags: [browser, isolation, chromium, docker]
---

# BrowserBox

Run [BrowserBox](https://browserbox.io) remote browser isolation in a Coder workspace. Real Chromium runs in a container (`ghcr.io/browserbox/browserbox:21.1.2`) started with the workspace's own Docker daemon, and its viewer opens as a Coder app.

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
> BrowserBox is commercial software (Bring Your Own License / BYOL). This module pulls the official container image and does not start without your own license key and explicit agreement (`accept_agreement = true`) to the [DOSAYGO Terms](https://dosaygo.com/terms.txt) and [BrowserBox License](https://github.com/BrowserBox/BrowserBox/blob/main/LICENSE.md). Obtain a commercial license or a 7-day evaluation at [browserbox.io](https://browserbox.io).

## Requirements

- Terraform 1.9 or newer.
- An x86_64 Linux workspace with a Docker daemon **running inside the workspace** (the workspace host's own daemon, or rootless Docker with `docker_host` set to its socket), and at least 4 GB RAM. A daemon on another host is not supported: the container port is published on the workspace's loopback and the license key file and `data_dir` are bind-mounted on the daemon's host.
- A BrowserBox license key in `license_key_file` (recommended, so the key stays out of Terraform state) or `license_key` (sensitive, injected with `coder_env` as `BROWSERBOX_LICENSE_KEY`).
- Subdomain apps need a wildcard access URL on the Coder deployment (`subdomain = true`, the default).

## Host settings

None beyond a working Docker daemon. Docker's default seccomp profile blocks the user namespaces Chromium's sandbox needs, so Chromium exits with "No usable sandbox" on a stock Ubuntu 24.04 host. The module therefore starts the container with `chrome-seccomp.json`, which ships inside the BrowserBox image at `/usr/local/bin/bbx-docker.d/chrome-seccomp.json` and adds only `clone` and `unshare` to Docker's default profile. The module copies it out of the image into `~/.coder-modules/dosaygo/browserbox/` at start. It does not use `seccomp=unconfined`, add `SYS_ADMIN`, or change `kernel.apparmor_restrict_unprivileged_userns`.

## What was tested

On 2026-12-16 on one Ubuntu 24.04 x86_64 host (Docker 29.10.2, stock sysctl settings, Terraform 1.10.5) with a Coder 2.40.2 server behind HTTPS with a wildcard app address (self-signed certificate, no port in the address):

- The workspace's agent started the module; the license certified; the Coder app at `https://browserbox--<workspace>--<user>.<wildcard>` showed the BrowserBox viewer with a real page (duckduckgo.com) loaded, checked with a screenshot.
- Stopping the workspace ran the stop script (`docker stop --time 300`, then `docker rm`); starting it again certified the license on the first try.
- `bun test main.test.ts` and `terraform test` pass.

Not tested: Docker inside a Docker or Sysbox workspace container (nested containers can need more than the seccomp profile), a Docker daemon on another host, arm64, `subdomain = false`, and `service_hosts` through Coder. With the single Coder app, BrowserBox logged "audio service origin is the same as main service origin"; the viewer and page loading worked, audio was not checked.

## Stopping and the license seat

The container is stopped with `docker stop --time 300` and then removed, both when the workspace stops (a `run_on_stop` script) and before each start. A container that is killed instead of stopped keeps its license seat for several minutes, so a quick restart would be refused. The container has no restart policy: it is started each time the workspace starts.

## Several workspaces

Each workspace needs its own Docker daemon, so the default container name `browserbox` and port `8080` cannot collide between workspaces. Two modules in one workspace need different `container_name`, `port` and `slug`.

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
  image            = "registry.internal.example/browserbox/browserbox:21.1.2"
  pull_image       = false
}
```

The image must contain `/usr/local/bin/bbx-docker.d/chrome-seccomp.json`, as the official one does.

## Network access

With default settings the module and container contact only:

- `ghcr.io` (`ghcr.io/browserbox/browserbox:21.1.2@sha256:b115f1dee7a9b3339f097deddafa562f801c8fc336df0c467aab0db7bab0f337`): pulled during install when `pull_image = true`.
- `license.dosaygo.com`: contacted by the container at runtime to validate the license key.

## Troubleshooting

- Install and start logs: `~/.coder-modules/dosaygo/browserbox/logs/install.log` and `start.log`.
- Chromium logs: `docker exec browserbox sh -c 'tail -n 20 ~/.config/dosaygo/bbpro/pm2/bb-main/err.log'`. "No usable sandbox" means the container was not started with the seccomp profile above.
- Without `login_token`, BrowserBox generates a login link at `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container (kept under `data_dir`). The link is a secret.
- The module reads only `BROWSERBOX_LICENSE_KEY` and `BROWSERBOX_LOGIN_TOKEN` from the workspace environment, never generic `LICENSE_KEY` or `LOGIN_TOKEN`.
- If `accept_agreement` is `false`, the start script exits with code 2 without starting the container.
