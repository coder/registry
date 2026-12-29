run "pinned_version_by_default" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  assert {
    condition     = strcontains(local.install_script, "PINNED_COMMIT='b74a3a36ea94fa14b30a6891bec2f6f7016a647d'")
    error_message = "The default install must use the pinned 1.0.2-preview.3 release commit"
  }

  assert {
    condition     = strcontains(local.install_script, "PINNED_CHANNEL='preview'")
    error_message = "The default install must download from the preview channel"
  }

  assert {
    condition     = strcontains(local.install_script, "amd64=b60c93aea4073f28208ea5fedc09d151e5b949c677b26930eb3b20ce37af6dd9")
    error_message = "The default install must verify the pinned amd64 checksum"
  }

  assert {
    condition     = output.scripts == ["coder-labs-rex-install_script", "coder-labs-rex-start_script"]
    error_message = "The module must install, then start the server, through coder-utils"
  }
}

run "pair_phone_app_by_default" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "my-workspace"
    }
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 1
    error_message = "The Pair phone app must exist by default"
  }

  assert {
    condition     = resource.coder_app.pair_phone[0].command == "\"$HOME/.local/bin/rex\" pair --name my-workspace"
    error_message = "The Pair phone app must run rex pair named after the workspace"
  }
}

run "stable_release_without_pairing" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "1.0.1"
    pairing     = []
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 0
    error_message = "pairing = [] must not add the Pair phone app"
  }

  assert {
    condition     = strcontains(local.install_script, "PINNED_CHANNEL='stable'")
    error_message = "1.0.1 must download from the stable channel"
  }
}

run "rejects_pairing_on_a_release_without_it" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "1.0.1"
  }

  expect_failures = [resource.coder_app.pair_phone]
}

run "rejects_pairing_on_latest_stable" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "latest"
  }

  expect_failures = [resource.coder_app.pair_phone]
}

run "latest_preview_can_pair" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "latest"
    channel     = "preview"
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 1
    error_message = "latest on the preview channel must keep the Pair phone app"
  }
}

run "skill_agents_are_passed" {
  command = plan

  variables {
    agent_id     = "example-agent-id"
    skill_agents = ["claude", "codex"]
  }

  assert {
    condition     = strcontains(local.start_script, "SKILL_AGENTS='claude codex'")
    error_message = "skill_agents must reach rex skill setup"
  }
}

run "rejects_unknown_skill_agent" {
  command = plan

  variables {
    agent_id     = "example-agent-id"
    skill_agents = ["gemini"]
  }

  expect_failures = [var.skill_agents]
}

run "rejects_a_version_with_quotes" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "1.0.1'; rm -rf ~; '"
  }

  expect_failures = [var.rex_version]
}

run "rejects_unpinned_version_without_url" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "0.9.0"
    pairing     = []
  }

  expect_failures = [data.coder_workspace.me]
}

run "unpinned_version_with_mirror_url" {
  command = plan

  variables {
    agent_id     = "example-agent-id"
    rex_version  = "0.9.0"
    download_url = "https://mirror.example.com/rex-linux-amd64.tar.gz"
  }

  assert {
    condition     = strcontains(local.install_script, base64encode("https://mirror.example.com/rex-linux-amd64.tar.gz"))
    error_message = "download_url must reach the install script"
  }
}

run "uses_the_image_rex" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    install_rex = false
    rex_version = "9.9.9"
  }

  assert {
    condition     = strcontains(local.install_script, "INSTALL_REX='false'")
    error_message = "install_rex = false must reach the install script"
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 1
    error_message = "With the image's own rex, the Pair phone app stays"
  }
}

run "tailscale_pairing" {
  command = plan

  variables {
    agent_id           = "example-agent-id"
    pairing            = ["relay", "tailscale"]
    tailscale_tags     = ["tag:rex"]
    tailscale_auth_key = "tskey-auth-secret"
  }

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "My_Workspace"
    }
  }

  override_data {
    target = data.coder_workspace_owner.me
    values = {
      name = "alice"
    }
  }

  assert {
    condition     = length(resource.coder_app.pair_tailscale) == 1 && length(resource.coder_app.pair_phone) == 1
    error_message = "Both pairing apps must exist"
  }

  assert {
    condition     = strcontains(local.start_script, "TAILSCALE='true'") && strcontains(local.start_script, "TS_HOSTNAME='alice-my-workspace'")
    error_message = "The start script must enable Tailscale with the <owner>-<workspace> hostname"
  }

  assert {
    condition     = strcontains(local.start_script, "TS_TAGS='tag:rex'")
    error_message = "tailscale_tags must reach the start script"
  }

  assert {
    condition     = !strcontains(local.start_script, "tskey-auth-secret") && !strcontains(resource.coder_app.pair_tailscale[0].command, "tskey-auth-secret")
    error_message = "The auth key must not be in a script or app command"
  }

  assert {
    condition     = resource.coder_env.tailscale_auth_key[0].name == "REX_TAILSCALE_AUTH_KEY"
    error_message = "The auth key must reach the start script through coder_env"
  }
}

run "tailscale_only_on_stable" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "1.0.1"
    pairing     = ["tailscale"]
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 0 && length(resource.coder_app.pair_tailscale) == 1
    error_message = "Tailscale pairing works on 1.0.1 without the relay app"
  }

  assert {
    condition     = length(resource.coder_env.tailscale_auth_key) == 0
    error_message = "Without an auth key there is no auth key env"
  }
}

run "rejects_unknown_pairing" {
  command = plan

  variables {
    agent_id = "example-agent-id"
    pairing  = ["wireguard"]
  }

  expect_failures = [var.pairing]
}

run "server_env_is_passed" {
  command = plan

  variables {
    agent_id   = "example-agent-id"
    server_env = ["TZ", "LC_*"]
  }

  assert {
    condition     = strcontains(local.start_script, "SERVER_ENV='TZ LC_*'")
    error_message = "server_env must reach the start script"
  }
}

run "default_server_env" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  assert {
    condition     = strcontains(local.start_script, "SERVER_ENV='PATH CODER_* GIT_*'")
    error_message = "By default the module passes PATH, CODER_*, and GIT_*"
  }
}

run "rejects_a_bad_server_env" {
  command = plan

  variables {
    agent_id   = "example-agent-id"
    server_env = ["FOO'; rm -rf ~; '"]
  }

  expect_failures = [var.server_env]
}

run "start_command_prefix_is_passed" {
  command = plan

  variables {
    agent_id             = "example-agent-id"
    start_command_prefix = ["systemd-run", "--slice=a b", "--"]
  }

  assert {
    condition     = strcontains(local.start_script, "START_PREFIX_B64='${base64encode("systemd-run")} ${base64encode("--slice=a b")} ${base64encode("--")}'")
    error_message = "start_command_prefix must reach the start script one argument at a time"
  }
}

run "no_prefix_by_default" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  assert {
    condition     = strcontains(local.start_script, "START_PREFIX_B64=''")
    error_message = "By default rex server start runs with no prefix"
  }
}

run "rejects_a_bad_tailscale_tag" {
  command = plan

  variables {
    agent_id       = "example-agent-id"
    tailscale_tags = ["rex"]
  }

  expect_failures = [var.tailscale_tags]
}
