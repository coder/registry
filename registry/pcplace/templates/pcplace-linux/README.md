---
display_name: PC Place PC (Linux)
description: Run each Coder workspace on its own PC Place PC, an Ubuntu VM with a desktop that keeps its memory when stopped
icon: ../../../../.icons/pcplace.svg
verified: false
tags: [vm, linux, pcplace, desktop, ai]
---

# Remote Development on PC Place PCs

Run each [Coder workspace](https://coder.com/docs/workspaces) on its own [PC Place](https://pc.place?ref=coder-registry) PC: an Ubuntu 24.04 virtual machine with its own kernel, a persistent disk and a desktop. Docker, Python, Node.js, Google Chrome and Claude Code are installed. The Coder agent runs as the PC's `pc` user, who has passwordless sudo.

The template has no Terraform provider of its own. It calls the [PC Place API](https://pc.place/docs/agents.md) from small bash scripts in `scripts/`, one per lifecycle step.

## How the workspace maps to the PC

| Workspace | PC                                                                       |
| --------- | ------------------------------------------------------------------------ |
| Create    | A new PC is made, named `coder-` and the start of the workspace id.      |
| Start     | The PC starts, gets the chosen size, and the agent runs as a service.    |
| Stop      | The agent stops and the PC pauses. It keeps its disk **and its memory**. |
| Delete    | The PC is deleted, with its disk.                                        |

> [!NOTE]
> Programs carry on where they were at the next start: a dev server, a `tmux` session, a browser with its tabs. The whole disk stays too, including installed packages. Changing the size restarts the PC, which keeps files only.

## Prerequisites

1. A PC Place account and its API token, which starts with `pcp_`. See [how to get one](https://pc.place/auth.md). The PCs are created on that account.
2. The Coder provisioner needs `bash`, `curl` and outbound HTTPS to `api.pc.place`. The official Coder image has all of this.
3. Workspaces dial out to your Coder access URL, so it must be reachable over the internet.

## Usage

Push the template with your token:

```sh
coder templates push pcplace-linux --directory . \
  --variable pcplace_token="$PC_TOKEN"
```

The token stays a template variable on the Coder server and never enters a workspace.

To start workspaces from [an image of your own](https://pc.place/docs/agents.md), with your tools installed, add `--variable pc_image=<name>`.

## Desktop

The **Desktop** button opens the PC's desktop in the browser: programs a workspace starts with a window show up there, and so does a browser an agent works in. It has a password of its own. Choose one in the workspace's terminal, then sign in as `pc`:

```sh
kasmvncpasswd -u pc -w
```

## Who can reach a PC

Ports that a program on the PC listens on are public at `https://<port>-<PC name>.on.pc.place`. To keep a dev server behind Coder's sign-in, bind it to `127.0.0.1` and open it with Coder's port forwarding. Everyone with the account's API token can reach its PCs, so use an account meant for your Coder workspaces.

## Cost

A running PC is billed by the minute for its size, up to a monthly price. A paused PC, which is what a stopped workspace is, pays only for its disk. See [prices](https://pc.place?ref=coder-registry). A PC runs until something pauses it, so set [autostop](https://coder.com/docs/user-guides/workspace-scheduling) on the template.

## Troubleshooting

- `PC Place refused the API token`: the token is wrong or was replaced. Stop and delete builds use the token stored by the workspace's last start, so keep an old token valid until every workspace has started once with the new one.
- `payment needed`: the account has no card, or its credit is used up.
- The agent does not connect: look at `sudo journalctl -u coder-agent` on the PC. The PC's name is on the workspace page.
