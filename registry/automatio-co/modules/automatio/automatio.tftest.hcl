mock_provider "coder" {}

run "installs_and_leaves_the_key_out_by_default" {
  command = plan

  variables {
    agent_id = "agent"
  }

  assert {
    condition     = length(coder_env.api_key) == 0
    error_message = "No key variable may be set without a key."
  }

  assert {
    condition     = strcontains(coder_script.install[0].script, "v$VERSION") && strcontains(coder_script.install[0].script, "sha256sum -c")
    error_message = "The script must download a version and check it."
  }
}

run "sets_the_key_and_uses_a_mirror" {
  command = plan

  variables {
    agent_id          = "agent"
    api_key           = "not-a-key"
    download_base_url = "https://mirror.example.com/automatio/"
  }

  assert {
    condition     = coder_env.api_key[0].name == "AUTOMATIO_API_KEY"
    error_message = "The key must be exported under the name the CLI reads."
  }

  assert {
    condition     = strcontains(nonsensitive(coder_script.install[0].script), "BASE_URL=\"https://mirror.example.com/automatio\"")
    error_message = "The mirror must be used."
  }
}

run "can_skip_the_install" {
  command = plan

  variables {
    agent_id    = "agent"
    install_cli = false
  }

  assert {
    condition     = length(coder_script.install) == 0
    error_message = "No install script when the image has the command."
  }
}

run "refuses_a_bad_version" {
  command = plan

  variables {
    agent_id    = "agent"
    cli_version = "latest; rm"
  }

  expect_failures = [var.cli_version]
}
