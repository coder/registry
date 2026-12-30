---
display_name: NodeRings VM (Linux)
description: Provision Linux virtual machines across independent VPS providers on the NodeRings marketplace as Coder workspaces
icon: ../../../../.icons/noderings.svg
verified: false
tags: [vm, linux, noderings]
---

# Remote Development on NodeRings VMs (Linux)

Provision Linux virtual machines from [NodeRings](https://noderings.com) — a marketplace for VPS providers, founded in 2025 — as persistent [Coder workspaces](https://coder.com/docs/workspaces) using the official [NodeRings Terraform provider](https://registry.terraform.io/providers/noderings/noderings/latest).

## Prerequisites

To deploy workspaces on NodeRings, you need:

- A [NodeRings](https://noderings.com) account with prepaid credit or a saved payment method.
- A NodeRings **service-account token** with permissions to manage virtual machines and SSH keys.
  1. In the NodeRings console, open **Organization > Access Control > Service accounts** and create a service account.
  2. Assign a role with VM and SSH key permissions, then generate a token.
- Outbound SSH (port 22) from the Coder provisioner to the workspace VM so Terraform can bootstrap the Coder agent on start.

### Authentication

Set the `NODERINGS_TOKEN` environment variable on the Coder provisioner:

```bash
export NODERINGS_TOKEN="your-service-account-token"
```

For additional provider options (such as `organization_id` or custom rate limits), see the [NodeRings Terraform provider documentation](https://registry.terraform.io/providers/noderings/noderings/latest/docs).

## Architecture

This template provisions the following resources per workspace:

- **`noderings_marketplace_offer` data source:** Resolves the chosen plan code, city, and billing type to the lowest-priced matching marketplace offer.
- **`tls_private_key` + `noderings_ssh_key`:** Creates a dedicated Ed25519 SSH key for bootstrapping the Coder agent on the VM.
- **`noderings_virtual_machine`:** Persistent Linux VM whose `power_state` toggles between `running` and `stopped` when the workspace starts or stops.
- **`code-server` module:** Browser-based VS Code served through the Coder agent.

> [!IMPORTANT]
> **Persistence and Billing:** Stopping a workspace powers off the VM via `power_state = "stopped"` and keeps the disk intact. Deleting a workspace destroys the VM and cancels its subscription immediately (hourly `usage` billing is recommended for workspaces so you are not committed to a full month).

The Coder agent token is stored on the VM in `/etc/systemd/system/coder-agent.service`. This file is owned by root and only root can read or write it (mode `0600`).

## Customization

- **Regions and plans:** Edit the `region` and `plan_code` `coder_parameter` blocks in `main.tf` to match your preferred cities or sizes. You can inspect all active marketplace cities and plan codes using the `noderings_marketplace_regions` and `noderings_marketplace_plan_codes` data sources.
- **Pin a specific provider:** Add `provider_name` or `storefront_slug` to `data "noderings_marketplace_offer" "workspace"` if you want workspaces provisioned from one specific marketplace provider.
- **IDE modules:** Add any module from the [Coder Registry](https://registry.coder.com), such as JetBrains Gateway or Cursor, by referencing `coder_agent.main[0].id`.
