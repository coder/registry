---
display_name: Runtime Conditions CLI
description: Install the released Runtime Conditions CLI (rc) in a Coder workspace with checksum verification
icon: ../../../../.icons/rc-cli.svg
verified: false
tags: [helper, integration, cli, tooling]
---

# Runtime Conditions CLI

Installs the released [Runtime Conditions CLI](https://github.com/runtimeconditions/rc-cli)
(`rc`) in a Coder workspace. This module is intentionally independent of PADE,
`rc-pade`, Go toolchains, and signed-handoff verification.

```tf
module "rc_cli" {
  source   = "registry.coder.com/after-certainty/rc-cli/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

## What it does

On workspace start, the module:

1. selects the Linux `amd64` or `arm64` release for the workspace architecture;
2. downloads the release `SHA256SUMS` and verifies the selected archive;
3. validates the staged executable before promoting the release cache;
4. installs `rc` under a restart-safe release cache and links `~/.local/bin/rc`;
5. adds `~/.local/bin` to `PATH` in normal shell startup files;
6. runs `rc --version` to confirm the install.

The module uses a non-blocking `coder_script` (login is not blocked) and
materializes the installer at
`~/.coder-modules/after-certainty/rc-cli/scripts/install.sh`, writing output to
`~/.coder-modules/after-certainty/rc-cli/logs/install.log`.

Installation sync completes **only after** checksum verification and version
checks succeed. A failed install skips sync completion so dependents waiting on
`module.rc_cli.scripts` remain fail-closed:

```bash
coder exp sync want <self> ${join(" ", module.rc_cli.scripts)}
```

The module reports the normalized release tag via `rc_version`, the installed
path via `executable_path` (`~/.local/bin/rc`), and the fail-closed
synchronization names via `scripts`.

Restart-safe installs skip re-download when the cached artifact digest still
matches and the cached binary still reports the expected version. Damaged or
wrong-version caches are reinstalled. Failed updates leave any previous working
installation in place.

> [!NOTE]
> This module intentionally uses a direct `coder_script` instead of
> `coder-utils`. `coder-utils` completes sync on EXIT even when the install
> fails; dependents waiting on `scripts` must stay fail-closed until
> checksum and version validation succeed.

## Examples

### Explicit release pin

```tf
module "rc_cli" {
  source     = "registry.coder.com/after-certainty/rc-cli/coder"
  version    = "1.0.0"
  agent_id   = coder_agent.main.id
  rc_version = "v0.6.3"
}
```

## Release trust

This module trusts the [`runtimeconditions/rc-cli` GitHub release account](https://github.com/runtimeconditions/rc-cli/releases)
for both the executable archive and its `SHA256SUMS` file. Checksum verification
checks archive integrity against the published digest, not independent publisher
authenticity. A compromised upstream release account could publish a malicious
archive and matching checksum that the installer would accept and execute in the
workspace. Pinning `rc_version` selects a release tag; it does not independently
pin the archive digest. Use this module only if you trust the upstream release
publisher and its release process.

## Boundaries

- Default pin is released **`v0.6.3`**.
- Official Linux architectures only (`amd64`, `arm64`).
- `rc profile validate` is local Profile tooling and is **not** a signed-handoff
  trust root.
- This module does not install PADE, `rc-pade`, or bind PADE capabilities.
- Apache License 2.0.

## Prerequisites

- A Linux workspace with `curl`, `tar`, `sha256sum`, `awk`, and `find`.
