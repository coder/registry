run "pinned_version_by_default" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "PINNED_COMMIT=\"b74a3a36ea94fa14b30a6891bec2f6f7016a647d\"")
    error_message = "The default install must use the pinned 1.0.2-preview.3 release commit"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "PINNED_CHANNEL=\"preview\"")
    error_message = "The default install must download from the preview channel"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "amd64=b60c93aea4073f28208ea5fedc09d151e5b949c677b26930eb3b20ce37af6dd9")
    error_message = "The default install must verify the pinned amd64 checksum"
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
    pair_phone  = false
  }

  assert {
    condition     = length(resource.coder_app.pair_phone) == 0
    error_message = "pair_phone = false must not add the Pair phone app"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "PINNED_CHANNEL=\"stable\"")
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

run "skill_agents_are_passed" {
  command = plan

  variables {
    agent_id     = "example-agent-id"
    skill_agents = ["claude", "codex"]
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "SKILL_AGENTS=\"claude codex\"")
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

run "rejects_unpinned_version_without_url" {
  command = plan

  variables {
    agent_id    = "example-agent-id"
    rex_version = "0.9.0"
  }

  expect_failures = [resource.coder_script.rex]
}

run "unpinned_version_with_mirror_url" {
  command = plan

  variables {
    agent_id     = "example-agent-id"
    rex_version  = "0.9.0"
    download_url = "https://mirror.example.com/rex-linux-amd64.tar.gz"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "DOWNLOAD_URL=\"https://mirror.example.com/rex-linux-amd64.tar.gz\"")
    error_message = "download_url must reach the install script"
  }
}
