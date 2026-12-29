---
display_name: Agent Substrate (Kubernetes)
description: Run a Linux workspace in a Substrate microVM with a persistent home directory and a hostname allowlist
icon: ../../../../.icons/agent-substrate.svg
verified: false
tags: [kubernetes, microvm, sandbox, firewall, ai, prebuilds]
---

# Agent Substrate (Kubernetes)

Run each workspace as an [Agent Substrate](https://github.com/agent-substrate/substrate) actor on a Kubernetes microVM worker. Each workspace boots its own kernel. Stop saves `/home/coder` and releases the worker. Start boots a new process with the saved files. Running programs and changes outside the home directory do not survive a stop.

> [!WARNING]
> This is an experiment for a private Substrate installation. Anyone who can read a running workspace's actor template can read its Coder agent token. Do not grant users access to the atespace, the provisioner, its logs, or Terraform state.

## Prerequisites

Follow the [cluster setup](./cluster/README.md) to prepare a worker pool, a private atespace, and a trusted Coder provisioner with `kubectl-ate`. Set `image` to the digest of a Linux workspace image that includes the Coder CLI. Use the same architecture as the provisioner and worker and the same CLI version as your Coder server.

The server must be reachable from the Substrate gateway at an HTTPS hostname on port 443 with a certificate the workspace trusts. The agent connects directly to this address. If your deployment requires separate relay hostnames, allow them before using this template.

## Architecture

Terraform calls the upstream `kubectl-ate` CLI from the provisioner. It creates an actor and sets its network policy before the first boot. No controller runs between Coder and Substrate.

Substrate actor templates are immutable. At start, Terraform switches the suspended actor to a private template with the current build's credentials. It starts the Coder agent as UID 1000. At stop, Terraform waits for the home volume to reach snapshot storage, switches back to a template without credentials, and deletes the temporary template. Deleting the workspace deletes the actor and its storage.

The agent's environment sets `AWS_LAMBDA_*` because its Tailscale client otherwise treats the microVM's link-local address as offline. This does not grant AWS access.

## Network isolation

The default profile allows only Coder. Choose GitHub, GitHub and package registries, or Custom at creation. The choice is fixed for the life of the workspace. Custom allows HTTPS on port 443 or HTTP on port 80 for the names you enter. A wildcard like `*.example.com` does not include `example.com`.

The gateway enforces the policy outside the VM. Allowed hosts can receive data, including user content. Restrict gateway access to private networks at the cluster boundary. Hostname validation alone cannot prevent access to internal services.

Prebuilds are off by default. On Coder Premium, set `prebuild_instances` to reserve workers for each of the three fixed profiles.
