---
display_name: Open in OrrisDev
description: Add an OrrisDev launcher and private workspace route to an existing Dev Container
icon: ../../../../.icons/code.svg
verified: false
tags: [ide, editor, devcontainers, ipad]
---

# Open in OrrisDev

Open an existing Terraform-managed Coder Dev Container in OrrisDev on iPad.
The module registers an external launcher and an owner-private subdomain app on
the same Dev Container sub-agent.

## Prepare the Dev Container

Install the OrrisDev Dev Container Feature
(`ghcr.io/orrisdev/features/orrisdev-helper:1`) in the project's Dev Container
configuration. The Feature starts the workspace service at container startup.
Provide the read-only workspace pairing identity, persistent project storage,
and a full-label wildcard HTTPS app domain such as `*.apps.example.com`.
Enable the integration for projects the workspace owner trusts.
[Coder setup guide](https://orrisdev.com/coder/)

## Add the module

```tf
module "open_in_orrisdev" {
  source  = "registry.coder.com/orrisdev/open-in-orrisdev/coder"
  version = "0.1.0"
  count   = data.coder_workspace.me.start_count

  subagent_id       = coder_devcontainer.repo[0].subagent_id
  deployment_origin = data.coder_workspace.me.access_url
  workspace_id      = data.coder_workspace.me.id
  config_path       = "/home/coder/repo/.devcontainer/devcontainer.json"
  workspace_folder  = "/home/coder/repo"
}
```

Use the same start count on the Dev Container and the module. When a workspace
stops, Terraform skips the module and its sub-agent lookup. Match the paths
reported by Coder and use distinct app slugs if the workspace has multiple
Dev Containers.

`deployment_origin` must be the address the iPad uses to reach Coder, with
HTTPS and a DNS hostname or IPv4 address. Terraform rejects HTTP, IPv6 literals
and hostnames containing underscores while the module is enabled. Leave the
module out of templates for those deployments.

Coder serves the private workspace route over HTTPS and forwards to
`http://localhost:8443` inside the container by default. Set
`helper_loopback_url` if the service uses a different port or loopback HTTPS.

## Connect from iPad

In Safari, open the running workspace and tap **Open in OrrisDev**. Select
the connected Coder account that owns the workspace or choose **Sign In in
Browser**. Use a personal API token if browser sign-in is unavailable.
OrrisDev verifies the exact Dev Container and pairs through the private app.
Keep credentials in OrrisDev and out of Terraform and the launcher link.
