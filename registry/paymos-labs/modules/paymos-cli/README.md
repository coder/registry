---
display_name: Paymos CLI
description: Install the pinned, SHA-256-verified Paymos CLI (paymos) in Linux Coder workspaces for HMAC-SHA256 Merchant API calls and offline webhook testing.
icon: ../../../../.icons/paymos.svg
verified: false
tags: [cli, helper, integration, payments, webhooks]
supported_os: [linux]
---

# Paymos CLI

Install the official zero-dependency [Paymos CLI](https://github.com/Paymos-labs/paymos-cli) (`paymos`) in Linux Coder workspaces with fail-closed SHA-256 verification and zero secrets in Terraform state.

[Paymos](https://paymos.io/) is a custodial cryptocurrency payment processor with a unified double-entry ledger per asset, supporting 4 stablecoins (`USDT`, `USDC`, `USD1`, `DAI`, 2 decimal places) and gold-backed `XAUT` (6 decimal places) across 13 mainnet deposit networks (`TRC20`, `ERC20`, `BEP20`, `POLYGON`, `ARBITRUM`, `OPTIMISM`, `BASE`, `TON`, `AVAX`, `SOL`, `NEAR`, `SUI`, `PLASMA`) and 11 withdrawal networks (`NEAR` and `SUI` are deposit-only), with invoicing in 45 ISO 4217 fiat currencies or crypto. Standard incoming processing is 1.0% (reduced down to 0.3% on request for high-volume merchants) with 0% Paymos withdrawal commission (disclosed subsidised network fee only).

```tf
module "paymos_cli" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/paymos-labs/paymos-cli/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

## Prerequisites

- **Linux workspace (`amd64` or `arm64`)** with POSIX `sh`, `tar`, `awk`, `mktemp`, either `curl` or `wget`, and either `sha256sum` or `shasum` (not required when `install_paymos = false`).
- **Authenticated API commands** require scoped Merchant API keys from your [Paymos](https://paymos.io/docs/overview) merchant dashboard (`pk_live_*` / `pk_test_*` for invoices and `rk_live_*` / `rk_test_*` for balances and withdrawals). Both Production and Sandbox use the single canonical host `https://api.paymos.io`; see the [Sandbox & Testing Guide](https://paymos.io/docs/testing). Unauthenticated checks (`paymos version`, `paymos time --no-auth`) and offline webhook signing/verification (`paymos webhook sign` / `paymos webhook verify`) require no API account.

## What it does

On workspace start, the installer runs as an unprivileged user (never invoking `sudo`) and:

1. Detects Linux `amd64` or `arm64`, verifies a pinned SHA-256 digest is configured (built-in for `v1.0.0`, or caller-supplied `sha256_linux_amd64` / `sha256_linux_arm64` for newer versions), and validates required POSIX tools before downloading.
2. Checks a restart-safe release cache under `$HOME/.coder-modules/paymos-labs/paymos-cli/releases/` and skips re-downloading when the cached archive digest, cached binary SHA-256 (`.binary-sha256`), and `paymos --version` output all match the pinned release.
3. Downloads `SHA256SUMS.txt` over HTTPS, validates the 64-character hex digest against the pinned SHA-256 checksum, downloads the release tarball, verifies the archive SHA-256 fail-closed, validates archive paths against traversal, and extracts only `paymos`.
4. Stages the executable on the same filesystem under `$HOME/.coder-modules/paymos-labs/paymos-cli/releases/`, verifies `paymos --version`, atomically promotes the release cache, and atomically replaces `$HOME/.local/bin/paymos`.
5. Idempotently updates writable user shell startup profiles (`~/.profile`, `~/.bashrc`, `~/.bash_profile`, `~/.zshrc`, `~/.zprofile`, and fish if present — skipping read-only symlinks on NixOS) and writes install logs to `$HOME/.coder-modules/paymos-labs/paymos-cli/logs/install.log`.
6. Exports `PAYMOS_BASE_URL` (default `https://api.paymos.io`) via `coder_env` for companion Paymos SDKs and workspace scripts when enabled, and completes `coder exp sync` only after checksum and version verification succeed.

> [!NOTE]
> This module uses a direct POSIX `sh` `coder_script` instead of `coder-utils` so it works on minimal images without `bash` (such as Alpine Linux and NixOS) and keeps `coder exp sync` fail-closed if download, checksum, or version verification fails.

## Examples

### Custom install directory and blocking login

Install into a writable workspace directory and block SSH/IDE login until `paymos` is ready:

```tf
module "paymos_cli" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/paymos-labs/paymos-cli/coder"
  version            = "1.0.0"
  agent_id           = coder_agent.main.id
  paymos_cli_version = "1.0.0"
  install_dir        = "$HOME/.local/bin"
  start_blocks_login = true
}
```

### Internal HTTPS mirror and custom pinned SHA-256 digests

Point downloads at an internal HTTPS artifact mirror in restricted environments and pin both Linux architecture digests:

```tf
module "paymos_cli" {
  count              = data.coder_workspace.me.start_count
  source             = "registry.coder.com/paymos-labs/paymos-cli/coder"
  version            = "1.0.0"
  agent_id           = coder_agent.main.id
  paymos_cli_version = "1.0.0"
  download_base_url  = "https://artifacts.internal.example.com/paymos-cli/releases/download"
  sha256_linux_amd64 = "1884d2839e55fa5ca98319ebc7335200bb54670014ac850d32a086328f92323e"
  sha256_linux_arm64 = "b4f6819ef548f2664a3a5b6a626920ab4fa223be0cb3afdc5fb63a039c22594f"
}
```

### Bring-your-own binary (air-gapped image)

Skip all downloads when `paymos` is already baked into the workspace container image:

```tf
module "paymos_cli" {
  count          = data.coder_workspace.me.start_count
  source         = "registry.coder.com/paymos-labs/paymos-cli/coder"
  version        = "1.0.0"
  agent_id       = coder_agent.main.id
  install_paymos = false
  paymos_bin     = "/opt/paymos/bin/paymos"
}
```

If `paymos` is already on the workspace `PATH`, omit `paymos_bin` and set only `install_paymos = false`.

### Non-hardcoded authentication with Vault or 1Password

This module intentionally does **not** accept Paymos API keys or webhook signing secrets as Terraform inputs, keeping credentials out of Terraform state, plan output, and workspace startup scripts. Instead, compose `paymos_cli` with a Coder secret-manager module such as `coder/vault-cli` or `bpmct/onepassword` and inject `PAYMOS_API_KEY`, `PAYMOS_API_SECRET`, `PAYMOS_WEBHOOK_SECRET`, and optional `PAYMOS_WEBHOOK_SECRET_SECONDARY` at runtime:

```tf
module "vault" {
  count      = data.coder_workspace.me.start_count
  source     = "registry.coder.com/coder/vault-cli/coder"
  version    = "1.1.2"
  agent_id   = coder_agent.main.id
  vault_addr = var.vault_addr
}

module "paymos_cli" {
  count    = data.coder_workspace.me.start_count
  source   = "registry.coder.com/paymos-labs/paymos-cli/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

Inside the workspace terminal, load scoped credentials from your secret manager into the shell environment (never pass secrets as CLI flags):

```sh
# Example using HashiCorp Vault KV v2
export PAYMOS_API_KEY="$(vault kv get -field=api_key secret/paymos/sandbox)"
export PAYMOS_API_SECRET="$(vault kv get -field=api_secret secret/paymos/sandbox)"
export PAYMOS_WEBHOOK_SECRET="$(vault kv get -field=webhook_secret secret/paymos/sandbox)"

# Verify server clock skew and HMAC-SHA256 authentication against https://api.paymos.io
paymos time
```

### Serialize downstream workspace scripts

Downstream `coder_script` resources can wait on `module.paymos_cli.scripts` so they execute only after checksum-verified installation succeeds:

```tf
resource "coder_script" "verify_paymos" {
  agent_id     = coder_agent.main.id
  display_name = "Verify Paymos CLI"
  run_on_start = true
  script       = <<-EOT
    #!/usr/bin/env sh
    set -eu
    coder exp sync want verify-paymos ${join(" ", module.paymos_cli.scripts)}
    coder exp sync start verify-paymos
    "$HOME/.local/bin/paymos" version
    "$HOME/.local/bin/paymos" time --no-auth
    coder exp sync complete verify-paymos
  EOT
}
```

## Quick workspace usage

Once the workspace is running:

```sh
# Confirm binary version and unauthenticated clock check against https://api.paymos.io
paymos version
paymos time --no-auth

# Sign and verify an X-Webhook-Signature header offline using PAYMOS_WEBHOOK_SECRET from your secret manager
SIG="$(paymos webhook sign --payload '{"event_id":"evt_1","event_type":"invoice.paid","version":1,"occurred_at":1700000000,"data":{"invoice_id":"inv_1"}}' --timestamp 1700000000)"
paymos webhook verify \
  --signature "$SIG" \
  --payload '{"event_id":"evt_1","event_type":"invoice.paid","version":1,"occurred_at":1700000000,"data":{"invoice_id":"inv_1"}}' \
  --now 1700000000 \
  --tolerance 300
```

`paymos-cli` signs Merchant API requests with `Authorization: HMAC-SHA256 {api_key}:{base64_hmac_sha256}` and `X-Request-Timestamp`, verifies webhooks using `X-Webhook-Signature`, and restricts `paymos webhook send` strictly to loopback addresses (`127.0.0.1`, `localhost`, `[::1]`).

## Network egress

This module contacts the following external endpoints. Allow-list or mirror them (or set `install_paymos = false`) in restricted or air-gapped environments:

| Phase                             | Endpoint                                                                                                                                                          | Purpose                                                                                                                    | Control                                                                                                                                                     |
| --------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Install (`install_paymos = true`) | `https://github.com/Paymos-labs/paymos-cli/releases/download/<tag>/SHA256SUMS.txt`                                                                                | Official release SHA-256 manifest                                                                                          | Override via `download_base_url`, or disable via `install_paymos = false`                                                                                   |
| Install (`install_paymos = true`) | `https://github.com/Paymos-labs/paymos-cli/releases/download/<tag>/paymos-cli_<ver>_linux_<arch>.tar.gz` (redirects to `https://objects.githubusercontent.com/*`) | Official static Linux release archive                                                                                      | Override via `download_base_url`, or disable via `install_paymos = false`                                                                                   |
| Runtime (optional, user-invoked)  | `https://api.paymos.io`                                                                                                                                           | Single canonical Paymos Merchant API host for both Production and Sandbox (`GET /v1/time`, `/v1/invoices`, `/v1/balances`) | `PAYMOS_BASE_URL` is exported via `base_url` (disable with `configure_base_url_env = false`); `paymos-cli` itself is host-pinned to `https://api.paymos.io` |

In fully air-gapped workspaces, bake `paymos` into your container image and set `install_paymos = false` (optionally with `paymos_bin` pointing to the baked binary). Offline commands (`paymos version`, `paymos webhook sign`, `paymos webhook verify`, and loopback `paymos webhook send`) require zero outbound internet access.

## Security & troubleshooting

- **Logs and cache:** Installer output is recorded in `$HOME/.coder-modules/paymos-labs/paymos-cli/logs/install.log`, and verified release payloads are cached under `$HOME/.coder-modules/paymos-labs/paymos-cli/releases/`.
- **Fail-closed verification:** If no pinned SHA-256 digest is configured for the selected version and architecture, or if `SHA256SUMS.txt` is missing the target archive, disagrees with the pinned digest, fails archive SHA-256 verification, contains unsafe archive paths, or produces a binary whose `paymos --version` output does not match the pinned version, the installer exits non-zero, preserves any previously installed working binary, and skips `coder exp sync complete`.
- **Zero root privileges:** The installer never invokes `sudo`. Ensure `install_dir` is writable by the workspace user (the default `$HOME/.local/bin` is always user-owned).

## Documentation & resources

- [Paymos](https://paymos.io/)
- [Paymos Overview](https://paymos.io/docs/overview)
- [Official Server SDKs](https://paymos.io/docs/server-sdks)
- [Webhooks Reference](https://paymos.io/docs/webhooks)
- [Webhook Signature Verification](https://paymos.io/docs/webhooks/verify)
- [Supported Currencies & Networks](https://paymos.io/docs/supported-currencies)
- [Sandbox & Testing Guide](https://paymos.io/docs/testing)
- [API Error Codes](https://paymos.io/docs/errors/codes)
- [Pricing](https://paymos.io/pricing)
