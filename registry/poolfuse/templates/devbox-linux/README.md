---
display_name: "PoolFuse Devbox (Linux)"
description: "A Linux devbox on a PoolFuse BYOC lease: the server runs in your own cloud account, with devbox, direnv and code-server preinstalled on a TTL-limited lease and a max_usd that bounds the compute reservation."
icon: "../../../../.icons/linux.svg"
verified: false
tags: ["linux", "devbox", "hetzner", "byoc", "poolfuse"]
---

# PoolFuse Devbox (Linux)

A Linux developer workspace on a [PoolFuse](https://poolfuse.com) BYOC lease. The server runs in your own cloud account: PoolFuse orchestrates the lease, records its lifetime and closes it when the TTL runs out or the workspace is deleted. The machine is billed to your cloud provider, not to PoolFuse.

The template provisions a Hetzner Cloud server through your PoolFuse BYOC connection, boots an Ubuntu image, installs the Coder agent over SSH, and prepares [devbox](https://www.jetify.com/devbox), direnv and code-server.

## Prerequisites

- A Coder deployment with a provisioner that can reach the internet.
- A PoolFuse account with one validated BYOC connection. Set `POOLFUSE_API_KEY_ID` and `POOLFUSE_API_SECRET` in the provisioner environment, or configure the provider block.
- The workspace user's SSH key: the template installs `data.coder_workspace_owner.me.ssh_public_key` on the server, and the Coder agent installer uses the matching private key from Coder.

## How it works

1. `poolfuse_byok_lease.workspace` creates one server in your cloud account with a duration `ttl` and a `max_usd` value that bounds the compute reservation for that lifetime. The lease is the lifecycle owner, so a forgotten workspace cannot bill indefinitely.
2. Cloud-init creates the workspace user with the owner's key and installs the base packages.
3. `terraform_data.agent` connects over SSH, writes the Coder agent's init script on the machine and starts it.
4. The agent startup script installs devbox, direnv and code-server.
5. code-server is exposed as a Coder app on port 13337.

## Settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `poolfuse_credential_id` | `""` | BYOC connection ID. Leave empty to use the account's only validated connection for `poolfuse_cloud`. |
| `poolfuse_cloud` | `hetzner` | Provider key for the connection selected when no credential ID is set. |
| `poolfuse_plan` | `cpx22` | Default native plan slug. The `plan` parameter lets users pick cpx22, cpx31 or cpx41 per workspace. |
| `poolfuse_image` | `ubuntu-24.04` | Native image slug. |
| `poolfuse_location` | `fsn1` | Native location slug. |
| `lease_ttl` | `8h` | Lease lifetime. The server is destroyed when it expires; 300s to 720h. |
| `lease_max_usd` | `2.00` | Bounds the compute reservation for the lease lifetime. |
| `workspace_user` | `coder` | Linux user the agent runs as. |

## Cost

The server is billed by your cloud provider. `max_usd` bounds the compute reservation PoolFuse allows for the lease lifetime; it is not a bill from PoolFuse. Stopped workspaces still hold a lease until it expires or is deleted, so set `lease_ttl` to the longest session you actually need.

## Offline test

```sh
terraform init
terraform test
```

The test mocks both the Coder provider and the PoolFuse provider, so it needs no Coder deployment, no credential, no cloud account and no network. It asserts the lease defaults, the BYOC connection selection and the agent wiring.
