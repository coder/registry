run "pinned_version_by_default" {
  command = plan

  variables {
    agent_id = "example-agent-id"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "PINNED_COMMIT=\"fd6318a2a8b1aeb29f554dc25d55aaaa8febbdb0\"")
    error_message = "The default install must use the pinned 1.0.1 release commit"
  }

  assert {
    condition     = strcontains(resource.coder_script.rex.script, "amd64=5edbd023e837b88cc376b547ac0c8408091930ba61cb941e5b429da1e22a19ac")
    error_message = "The default install must verify the pinned amd64 checksum"
  }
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
