---
display_name: Automatio CLI
description: Put the Automatio CLI in a workspace, to give an AI agent a task, search the web or read a page from the terminal.
icon: ../../../../.icons/automatio.svg
verified: false
tags: [ai, cli, automation, web-search]
---

# Automatio CLI

Installs the [Automatio](https://automatio.ai) command line tool in a workspace. From the terminal, a script or another coding agent you can then give Automatio's agent a job (it works at Automatio, with a browser and code), search the web, read a page as Markdown or take a screenshot.

```tf
module "automatio" {
  source   = "registry.coder.com/automatio-co/automatio/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
}
```

![The command in a Coder workspace](../../.images/automatio-terminal.png)

Each user then signs in once with `automatio login`, using a key made at [automatio.ai/integrations](https://automatio.ai/integrations?tab=api-keys). Automatio is a paid service with a free start: 1,000 credits, no card. Calls cost credits.

```bash
automatio run "Compare the changelogs of the last two Go releases"
automatio search "postgres connection pooling"
automatio read https://example.com
```

## One key for the template

To use one key for all workspaces of a template, pass it from a sensitive template variable. Every user of those workspaces can read it, so give the key a credit limit.

```tf
variable "automatio_api_key" {
  type      = string
  sensitive = true
  default   = ""
}

module "automatio" {
  source   = "registry.coder.com/automatio-co/automatio/coder"
  version  = "1.0.0"
  agent_id = coder_agent.main.id
  api_key  = var.automatio_api_key
}
```

Set the value with `TF_VAR_automatio_api_key` or `coder templates push --variable automatio_api_key=...`, not in the template's files.

## An image that already has the command

```tf
module "automatio" {
  source      = "registry.coder.com/automatio-co/automatio/coder"
  version     = "1.0.0"
  agent_id    = coder_agent.main.id
  install_cli = false
}
```

## Network access

| When            | Address                                                                               | Why                                     |
| --------------- | ------------------------------------------------------------------------------------- | --------------------------------------- |
| Workspace start | `github.com` and `release-assets.githubusercontent.com` (or your `download_base_url`) | The release archive and `checksums.txt` |
| Use             | `automatio.ai`                                                                        | Every command that does something       |

In a restricted network, set `download_base_url` to a mirror that holds `v<version>/<file>`, or bake the command into the image and set `install_cli = false`. The install needs `curl`, `tar` and `sha256sum`, and no root: the command goes to `$HOME/.local/bin`.
