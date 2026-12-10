---
display_name: BrowserBox
description: Remote browser isolation container with audio, documents, and DevTools (commercial BYOL)
icon: ../../../../.icons/browserbox.svg
verified: false
tags: [browser, isolation, chromium, docker]
---

# BrowserBox

Run [BrowserBox](https://browserbox.io) remote browser isolation inside a Docker-enabled Coder workspace. Real Chromium runs in a dedicated container (`ghcr.io/browserbox/browserbox:21.1.1`) and streams pixels, audio, document previews, and DevTools views to your browser through Coder's `coder_app` proxy.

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

## Prerequisites

- A Linux Coder workspace with a working Docker daemon (Docker-in-Docker, rootless Docker, or an explicit `docker_host`) and at least 4 GB RAM.
- A BrowserBox license key supplied via `license_key_file` (recommended so keys never sit in Terraform state or workspace variables) or `license_key` (marked `sensitive = true` and injected via `coder_env`).

## External TLS and Multi-Origin Routing

BrowserBox uses one HTTP port (`8080` by default) behind Coder or a reverse proxy (`tls_mode = "external"`) and dispatches four distinct origins (`main`, `audio`, `docs`, `devtools`) through its internal Nginx listener. Set `service_hosts` when terminating TLS across four custom origins in front of the workspace:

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

## Air-Gapped or Pre-Loaded Images

To use an internal registry mirror or a pre-loaded image without contacting `ghcr.io` at workspace start, override `image` and set `pull_image = false`:

```tf
module "browserbox" {
  count            = data.coder_workspace.me.start_count
  source           = "registry.coder.com/dosaygo/browserbox/coder"
  version          = "1.0.0"
  agent_id         = coder_agent.main.id
  accept_agreement = true
  license_key_file = "/run/secrets/browserbox-license.key"
  image            = "registry.internal.example/browserbox/browserbox:21.1.1"
  pull_image       = false
}
```

## Network Access

When running with default settings, this module and container contact only these external endpoints:

- `ghcr.io` (`ghcr.io/browserbox/browserbox:21.1.1@sha256:b587f49e48d33f01d5a97f1a87fd2342eb6dfa4186dd20cb886b6d8bee08677f`): pulled during module install when `pull_image = true`.
- `license.dosaygo.com`: contacted by the BrowserBox container at runtime to validate the commercial BYOL license key.

## Troubleshooting

- Module install and start logs live at `~/.coder-modules/dosaygo/browserbox/logs/install.log` and `~/.coder-modules/dosaygo/browserbox/logs/start.log`.
- When `login_token` is omitted, BrowserBox generates a first-boot login URL at `/home/bbuser/.config/dosaygo/bbpro/login.link` inside the container (persisted under `data_dir` on the workspace).
- Requests sent directly to `http://localhost:8080` with an unrecognized `Host` header receive HTTP `421` from BrowserBox's internal Nginx listener when `service_hosts` is configured; use one of the four configured hostnames instead of `GET /` HTTP probes.
- If `accept_agreement` is `false`, `start.sh` exits immediately with code `2` without starting the container.
