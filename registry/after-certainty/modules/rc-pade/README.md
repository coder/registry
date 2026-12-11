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
2. downloads the release `SHA256SUMS` and verifies the selected archive;
3. installs `rc-pade` under a restart-safe release cache and links
   `~/.local/bin/rc-pade`;
4. adds `~/.local/bin` to `PATH` in normal shell startup files;
5. runs `rc-pade --version` and probes `rc-pade bind --help`.

The module uses a non-blocking `coder_script` (login is not blocked) and
materializes the installer at
`~/.coder-modules/after-certainty/rc-pade/scripts/install.sh`, writing output to
`~/.coder-modules/after-certainty/rc-pade/logs/install.log`.

Unlike `coder-utils` installers, this module completes its Coder sync name
**only after** checksum verification and version checks succeed. A failed
install skips sync completion so dependents waiting on `module.rc_pade.scripts`
remain fail-closed. Dependent Coder scripts should wait with:

```bash
coder exp sync want <self> ${join(" ", module.rc_pade.scripts)}
```

The module reports the normalized release tag via `rc_pade_version`, the
installed path via `executable_path` and `rc_pade_command` (both
`~/.local/bin/rc-pade`), and the fail-closed synchronization names via
`scripts`.

Restart-safe installs skip re-download when the cached artifact digest still
matches and the cached binary still reports the expected version. Damaged or
wrong-version caches are reinstalled. Staged candidates are validated before
cache promotion so failed updates leave any previous working installation in
place.

> [!NOTE]
> This module intentionally uses a direct `coder_script` instead of
> `coder-utils`. `coder-utils` completes sync on EXIT even when the install
> fails; dependents waiting on `scripts` must stay fail-closed until
> checksum and version validation succeed.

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

### Composition with bindings (outside this Registry package)

Keep installation separate from handoff verification, capability projection, and
broker authorization. A separately owned bindings helper lives in the maintained
source repository and is **not** published here:

```tf
module "rc_pade" {
  source   = "registry.coder.com/after-certainty/rc-pade/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}

module "rc_pade_bindings" {
  source   = "git::https://github.com/After-Certainty/pade-coder.git//modules/rc-pade-bindings"
  agent_id = coder_agent.main.id

  verified_profile_path = "~/.config/pade/rc-downstream/verified-profile.yaml"
  policy_path           = "~/.config/pade/rc-downstream/policy.yaml"
  allow_capabilities    = ["github.repo.read"]

  broker_binding = module.pade.broker_binding
  bindings_path  = module.pade.bindings_path
  pade_scripts   = module.pade.scripts

  prerequisite_scripts = concat(
    ["rc-handoff-verify"],
    module.rc_pade.scripts,
  )

  rc_pade_command = module.rc_pade.rc_pade_command
}
```

The caller still owns signed-handoff verification. This module only installs the
released `rc-pade` binary.

## Boundaries

- Default pin is released **`v0.1.0`**.
- Official Linux architectures only (`amd64`, `arm64`).
- Does not require `rc-cli`, Go, PADE installation, or a signed handoff merely
  to install.
- Does not write PADE bindings or authorize broker capabilities.
- Apache License 2.0.

## Prerequisites

- A Linux workspace with `curl`, `tar`, `sha256sum`, `awk`, and `find`.
