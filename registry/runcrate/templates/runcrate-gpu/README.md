---
display_name: Runcrate GPU Workspace
description: Launch an on-demand GPU workspace on Runcrate with the official Terraform provider, code-server, and automatic idle shutdown
icon: ../../../../.icons/cloud-devops.svg
verified: false
tags: [gpu, ai, ml, linux, runcrate, cloud]
---

# Runcrate GPU Workspace

Provision an on-demand GPU Coder workspace on [Runcrate](https://www.runcrate.ai) using the official [`runcrateai/runcrate`](https://registry.terraform.io/providers/runcrateai/runcrate) Terraform provider.

Stopping a workspace terminates its Runcrate GPU instance so GPU billing drops to zero while idle. Attach an optional persistent Runcrate volume mounted at `/workspace` to keep datasets, model weights, and checkpoints across workspace restarts.

![Runcrate GPU workspace overview in Coder](../../.images/runcrate-gpu-workspace.png)

## Prerequisites

1. Create an API key (`rc_live_...`) in the [Runcrate dashboard](https://www.runcrate.ai/dashboard/api-keys).
2. Provide the key either as a template variable (`runcrate_api_key`) when pushing the template or via `RUNCRATE_API_KEY` on your Coder provisioner:

   ```sh
   export RUNCRATE_API_KEY="rc_live_..."
   ```

## Usage

Push the template to your Coder deployment from this directory, passing the API key as a template variable:

```sh
coder templates push runcrate-gpu -d . --variable runcrate_api_key="rc_live_..."
```

Or omit `--variable runcrate_api_key` if `RUNCRATE_API_KEY` is already set in the provisioner environment:

```sh
coder templates push runcrate-gpu -d .
```

When creating a workspace, users can choose:

- **GPU type**: `A4000`, `RTX5090`, `RTXPro6000`, `A6000`, `L40S`, `A100_80G`, `H100`, `H200_nvl`, `MI300X`, `B200`, or `B300` (see live availability on [Runcrate pricing](https://www.runcrate.ai/pricing)).
- **GPU count**: `1`, `2`, `4`, or `8` GPUs per node.
- **Launch template**: optional Runcrate template ID (defaults to `ubuntu-train`, which installs Docker and the CUDA/PyTorch training stack and takes about 4 to 5 minutes on initial boot before the Coder agent connects; leave empty for a faster base Ubuntu image).
- **Region**: optional region code (leave empty to launch the lowest-priced live offer).
- **Max runtime and idle shutdown**: automatic safety limits enforced by Runcrate (`max_runtime_minutes` and `idle_shutdown_minutes`).
- **Persistent volume ID**: optional existing `runcrate_volume` ID mounted at `/workspace`.

![code-server running PyTorch with CUDA on a Runcrate GPU workspace](../../.images/runcrate-gpu-codeserver.png)

## Architecture

- **Ephemeral GPU compute**: `runcrate_instance.workspace` uses `count = data.coder_workspace.me.start_count`, so stopping the workspace terminates the instance and stops GPU billing immediately.
- **Encrypted agent bootstrap**: `CODER_AGENT_TOKEN` is delivered via `env_vars` (marked sensitive in Terraform state and encrypted by Runcrate) rather than embedded in the boot script.
- **Live telemetry**: The workspace sidebar displays live GPU utilization and memory (via `nvidia-smi` when available), CPU, memory, disk, and the live `price_per_hour` reported by the `runcrate_instance` resource.
- **IDE included**: Uses the official [`code-server`](https://registry.coder.com/modules/coder/code-server) registry module opened at `/workspace`.
