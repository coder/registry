---
display_name: boxd Machine (Linux)
description: Run each Coder workspace in its own boxd machine, an Ubuntu VM that hibernates when the workspace stops
icon: ../../../../.icons/boxd.svg
verified: false
tags: [vm, linux, boxd, microvm]
---

# Remote Development on boxd Machines

Run each [Coder workspace](https://coder.com/docs/workspaces) in its own [boxd](https://boxd.sh?ref=registry) machine: an Ubuntu 24.04 VM with a persistent disk, Docker, Node, Python and Go installed. The Coder agent runs as the machine's `boxd` user, who has passwordless sudo.

The template has no boxd Terraform provider. It calls the [boxd CLI](https://docs.boxd.sh/cli/installation?ref=registry) from small bash scripts in `scripts/`, one per lifecycle step, the same way the [Railway template](../../../bpmct/templates/railway) calls its API.

## How the workspace maps to the machine

| Workspace | Machine                                                            |
| --------- | ------------------------------------------------------------------ |
| Create    | A new machine is created and labelled with the workspace id.       |
| Start     | The machine wakes and the Coder agent starts as a systemd service. |
| Stop      | The agent stops and the machine hibernates.                        |
| Delete    | The machine is deleted, with its disk.                             |

The scripts find a workspace's machine by its `coder-workspace-id` label, so they never act on a machine another workspace created. A build that is retried after a failure picks up the machine it already made.

> [!IMPORTANT]
> The whole disk survives a stop, including files outside your home directory and installed packages. Processes started from the workspace (terminals, code-server, dev servers) stop with the agent. Only deleting the workspace deletes the machine.

## Prerequisites

1. A boxd account and an API key. Create the key in the [boxd console](https://app.boxd.sh?ref=registry) under API keys, or with `boxd auth keys create coder`. The key is fenced to one boxd organization, and the machines are created there. A member key acts as the person who made it. An org key (`--kind org`) belongs to the organization itself and works with its shared machines.
2. The Coder provisioner needs `bash`, `curl` and outbound HTTPS to `boxd.sh` and `app.boxd.sh`. The official Coder image has all of this.
3. Workspaces dial out to your Coder access URL, so machines must be able to reach it over the internet.

On first use the scripts download the boxd CLI (a single static binary) to `~/.cache/coder-boxd/` on the provisioner and check it against the sha256 boxd publishes next to it. To use a CLI you installed yourself, set `boxd_cli_path`.

## Usage

Push the template with your API key:

```sh
coder templates push boxd-linux --directory . \
  --variable boxd_api_key="$BOXD_API_KEY"
```

The key stays a template variable on the Coder server. It never enters a workspace: the scripts exchange it for a short-lived token on the provisioner, and the agent token reaches the machine over the command's stdin.

## Isolation

Machines are created isolated by default: they join no private network, cannot reach other machines in your boxd organization, and get no boxd access of their own. Environment variables and secrets you set for the organization in boxd still reach their commands and SSH sessions.

Set `isolated = false` only if you trust every workspace user with your boxd organization. A machine that is not isolated has its own boxd access, which reaches the rest of the organization, so a user could act on other workspaces' machines from inside theirs.

People who can see the organization's machines in boxd can also reach these machines. Use an organization meant for your Coder workspaces.

## Cost

A running machine is billed for its size. A hibernated machine, which is what a stopped workspace is, bills only for the disk it has written. Hibernated machines still count toward your organization's machine limit. See [boxd pricing](https://boxd.sh/pricing?ref=registry).

Coder's autostop decides when a workspace stops. As a backstop, boxd hibernates a machine after an hour without network traffic (`idle_hibernate_timeout`). A running agent keeps its machine busy, so this only catches a machine left running outside a Coder build, for example one you woke by hand. A start that fails hibernates the machine again.

## Troubleshooting

- A build fails with `the boxd API key was refused`: the key is wrong or was revoked.
- A build fails with a size error: the size is above your organization's quota.
- The agent does not connect: find the machine with `boxd machine list --label coder-workspace-id=<workspace id>` (the label is shown on the workspace page) and run `boxd machine exec <machine> -- sudo journalctl -u coder-agent` with your own boxd login.
- If a workspace whose first build failed is deleted, Terraform skips the delete script. Look for a leftover machine with the same `boxd machine list` command.
- Stop and delete builds use the API key stored in the workspace's Terraform state by its last start. When you rotate the key, push a template version with the new key and keep the old key valid until every workspace has been updated to that version.
