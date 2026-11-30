---
display_name: Open in OrrisDev
description: Add an OrrisDev launcher and private helper route to an existing Dev Container
icon: ../../../../.icons/terminal.svg
verified: false
tags: [ide, editor, devcontainers, ipad]
---

# Open in OrrisDev

Add **Open in OrrisDev** to an existing Terraform-managed Dev Container. The module registers an external launcher and an owner-private subdomain app for an already installed OrrisDev helper. Both attach to the selected container's sub-agent.

The module installs no software and creates no workspace or Dev Container. Prepare the Dev Container with the trusted OrrisDev Feature, persistent storage and wildcard HTTPS ingress first. Credentials are entered separately in OrrisDev; none belong in Terraform or launch URLs.

```tf
module "open_in_orrisdev" {
  source  = "registry.coder.com/orrisdev/open-in-orrisdev/coder"
  version = "0.1.0"

  subagent_id       = coder_devcontainer.repo[0].subagent_id
  start_count       = data.coder_workspace.me.start_count
  deployment_origin = data.coder_workspace.me.access_url
  workspace_id      = data.coder_workspace.me.id
  config_path       = "/home/coder/repo/.devcontainer/devcontainer.json"
  workspace_folder  = "/home/coder/repo"
}
```

Use the public deployment origin and the exact configuration/folder reported by Coder. The helper listens on `http://localhost:8443` by default, with Coder serving the app route over HTTPS. Set `helper_loopback_url` if your helper uses a different loopback port or is configured for HTTPS. Use unique app slugs for multiple containers. Keep both resources on `subagent_id`, rather than the parent agent.

The launcher carries only deployment, workspace UUID, configuration, folder and helper slug. It authorizes nothing. OrrisDev authenticates the account and revalidates the exact container/private helper before attaching. Coder supplies its normal TLS proxy and application authorization behavior.

The module has 16 mocked, plan-only checks with Terraform 1.14.3 and Coder provider 2.20.0. Running the tests requires Terraform 1.7 or later.

Start/stop, rebuild, helper installation/enrollment and account administration stay with the environment owner. This module supports explicit Terraform-managed Dev Containers; automatically discovered container customizations and path apps are outside its scope.
