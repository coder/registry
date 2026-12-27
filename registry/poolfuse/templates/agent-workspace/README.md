---
display_name: "PoolFuse Agent Workspace (Linux)"
description: "A Linux workspace sized for coding agents on a PoolFuse BYOC lease: the server runs in your own cloud account, with a short TTL, a max_usd that bounds the compute reservation, Node, pnpm and a persistent tmux session."
icon: "../../../../.icons/agent-sandbox.svg"
verified: false
tags: ["linux", "agents", "hetzner", "byoc", "poolfuse"]
---

# PoolFuse Agent Workspace (Linux)

A Linux workspace for coding agents and long-running agent jobs, on a [PoolFuse](https://poolfuse.com) BYOC lease. The server runs in your own cloud account: PoolFuse orchestrates the lease, records its lifetime and closes it when the TTL runs out or the workspace is deleted. The machine is billed to your cloud provider, not to PoolFuse.

Compared with the devbox template, this one favours memory over cores, keeps a shorter default lease (agent sessions are short), and prepares Node and a persistent tmux session instead of an IDE server.

## Prerequisites

- A Coder deployment with a provisioner that can reach the internet.
- A PoolFuse account with one validated BYOC connection. Set `POOLFUSE_API_KEY_ID` and `POOLFUSE_API_SECRET` in the provisioner environment, or configure the provider block.
- The workspace user's SSH key: the template installs `data.coder_workspace_owner.me.ssh_public_key` on the server, and the Coder agent installer uses the matching private key from Coder.

## How it works

1. `poolfuse_byok_lease.workspace` creates one server in your cloud account with a duration `ttl` and a `max_usd` value that bounds the compute reservation for that lifetime.
2. Cloud-init creates the workspace user with the owner's key and installs git, tmux, ripgrep, jq and a compiler toolchain.
3. `terraform_data.agent` connects over SSH, writes the Coder agent's init script on the machine and starts it.
4. The agent startup script installs Node 22 LTS and pnpm, then opens a `tmux` session named `agent` in `~/workspace`, so an agent run survives a dropped terminal and the web terminal reattaches to it.
5. The web terminal, SSH helper and port-forwarding helper are enabled in the agent bar.

Coding-agent CLIs, model credentials and project checkouts are not baked into the template. They belong to the workspace user, and keeping them out means a workspace starts from a clean, reproducible image.

## Settings

| Variable | Default | Meaning |
| --- | --- | --- |
| `poolfuse_credential_id` | `""` | BYOC connection ID. Leave empty to use the account's only validated connection for `poolfuse_cloud`. |
| `poolfuse_cloud` | `hetzner` | Provider key for the connection selected when no credential ID is set. |
| `poolfuse_plan` | `cpx31` | Default native plan slug. The `plan` parameter lets users pick cpx31, cpx41 or cpx51 per workspace. |
| `poolfuse_image` | `ubuntu-24.04` | Native image slug. |
| `poolfuse_location` | `fsn1` | Native location slug. |
| `lease_ttl` | `4h` | Lease lifetime. The server is destroyed when it expires; 300s to 720h. |
| `lease_max_usd` | `3.00` | Bounds the compute reservation for the lease lifetime. |
| `workspace_user` | `coder` | Linux user the agent runs as. |

## Cost

The server is billed by your cloud provider. `max_usd` bounds the compute reservation PoolFuse allows for the lease lifetime; it is not a bill from PoolFuse. A stopped workspace still holds a lease until it expires or is deleted, so a short `lease_ttl` is the cheapest guard against an idle agent machine.

## Offline test

```sh
terraform init
terraform test
```

The test mocks both the Coder provider and the PoolFuse provider, so it needs no Coder deployment, no credential, no cloud account and no network. It asserts the shorter TTL, the larger default plan, the workspace-name normalisation (including dotted, `_x_`-padded and one-character names) and the agent wiring.
