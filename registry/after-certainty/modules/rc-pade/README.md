---
display_name: rc-pade
description: Install the released rc-pade CLI in a Coder workspace with checksum verification
icon: ../../../../.icons/rc-pade.svg
verified: false
tags: [helper, integration, cli, security]
---

# rc-pade

Installs the released [`rc-pade`](https://github.com/After-Certainty/rc-pade)
CLI in a Coder workspace. Installation is intentionally independent of PADE,
`rc-cli`, Go compilation, and signed-handoff verification.

```tf
module "rc_pade" {
  source   = "registry.coder.com/after-certainty/rc-pade/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

## What it does

On workspace start, the module:

1. selects the Linux `amd64` or `arm64` release for the workspace architecture;
2. verifies the selected archive using an independently pinned SHA-256 digest,
   or downloads the release `SHA256SUMS` if no pin is configured;
3. verifies the binary's version and `bind --help` output before promoting
   it to the release cache and linking `~/.local/bin/rc-pade`.

Run `"$HOME/.local/bin/rc-pade" --version` in the workspace. If
`~/.local/bin` is already on your `PATH`, you can run `rc-pade` directly.
The module leaves shell startup files to the workspace template or user.

The module uses a non-blocking `coder_script` (login is not blocked) and
materializes the installer at
`~/.coder-modules/after-certainty/rc-pade/scripts/install.sh`, writing output to
`~/.coder-modules/after-certainty/rc-pade/logs/install.log`.

Pass `module.rc_pade.scripts` to a dependent script's
`coder exp sync want` call. The install sync completes only after the
checksum and CLI validation succeed. If installation fails, the Coder UI
reports a failed install script while dependent waiters stay blocked until
their wait is canceled or times out. Give unattended waiters a timeout and
exit on a failed wait before invoking the CLI. Check the Coder script output
or the install log above for the failure.

The release cache lives under
`~/.coder-modules/after-certainty/rc-pade/releases/`. Restarts reuse the
cached binary when its recorded archive digest matches the expected digest
and it passes both CLI checks. The installer replaces damaged or
wrong-version caches only after validating a staged replacement.

> [!NOTE]
> This module intentionally uses a direct `coder_script` instead of
> `coder-utils`. `coder-utils` completes sync on EXIT even when the install
> fails; dependents waiting on `scripts` must stay fail-closed until
> checksum and version validation succeed.

## Network access

Unpinned installs fetch `SHA256SUMS` from `github.com` on every start,
including when a cached binary is available. If the release manifest is
unreachable, installation fails and the sync stays incomplete. A pinned
install with a valid cache can restart offline. On a cache miss, the
installer downloads the archive from GitHub Releases, which can redirect
to `release-assets.githubusercontent.com`. Allow HTTPS access to both
hosts for downloads. The installed CLI's network needs depend on how you use it.

## Release trust and checksum pinning

By default, this module trusts the After-Certainty GitHub release account and
executes its published binary in the workspace. `SHA256SUMS` comes from the same
release as the archive: it detects corruption but does not protect against a
compromised release publisher that replaces both files.

For stronger supply-chain assurance, obtain the expected archive SHA-256 digest
through an independently trusted source and set `rc_pade_archive_sha256` in the
workspace template. The pin must correspond to the selected release version and
Linux architecture (`amd64` or `arm64`); use the appropriate digest for each
architecture in a multi-architecture template. With a pin configured, the
installer uses it instead of the release checksum file and fails without
completing sync if the downloaded archive does not match. A cache is reused only
when its recorded archive digest matches the expected digest and the executable
passes validation. This does not protect against an attacker who can modify the
workspace's local files.

## Examples

### Explicit release pin

```tf
module "rc_pade" {
  source          = "registry.coder.com/after-certainty/rc-pade/coder"
  version         = "1.0.0"
  agent_id        = coder_agent.main.id
  rc_pade_version = "v0.1.0"
}
```

### Independent archive checksum pin (Linux amd64)

```tf
module "rc_pade" {
  source                 = "registry.coder.com/after-certainty/rc-pade/coder"
  version                = "1.0.0"
  agent_id               = coder_agent.main.id
  rc_pade_version        = "v0.1.0"
  rc_pade_archive_sha256 = "ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b"
}
```

### Composition with bindings (outside this Registry package)

The [pade-coder bindings helper](https://github.com/After-Certainty/pade-coder/tree/main/modules/rc-pade-bindings)
can wait on `module.rc_pade.scripts` alongside the caller's signed-handoff
verification and consume `module.rc_pade.rc_pade_command` directly. For
other consumers, resolve the leading `~/` against the workspace user's
home before passing the path to a quoted shell command or an exec API.
For shell scripts, use `"$HOME/.local/bin/rc-pade"`.

## Boundaries

- Default pin is released **`v0.1.0`**.
- Official Linux architectures only (`amd64`, `arm64`).
- Does not require `rc-cli`, Go, PADE installation, or a signed handoff merely
  to install.
- Does not write PADE bindings or authorize broker capabilities.
- Apache License 2.0.

## Prerequisites

- A Linux workspace with Bash, the Coder CLI, `curl`, `tar` with gzip
  support, `awk`, `find`, and the standard utilities `base64`, `cat`,
  `chmod`, `cp`, `ln`, `mkdir`, `mktemp`, `mv`, `rm`, `sha256sum`,
  `tee`, and `uname`. Installation runs as the workspace user.
