mock_provider "coder" {}

variables {
  agent_id = "test-agent-id"
}

run "defaults" {
  command = plan

  assert {
    condition     = output.rc_pade_version == "v0.1.0"
    error_message = "rc_pade_version should default to v0.1.0"
  }

  assert {
    condition     = output.executable_path == "~/.local/bin/rc-pade"
    error_message = "executable_path should be stable"
  }

  assert {
    condition     = output.rc_pade_command == "~/.local/bin/rc-pade"
    error_message = "rc_pade_command should match executable_path for bindings consumers"
  }

  assert {
    condition     = output.scripts == ["after-certainty-rc-pade-install"]
    error_message = "only the install synchronization name should be exposed"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_PADE_VERSION='v0.1.0'")
    error_message = "installer should be rendered with the normalized rc-pade version"
  }

  assert {
    condition     = strcontains(local.install_script, "after-certainty-rc-pade-install")
    error_message = "wrapper should use the fail-closed install sync name"
  }
}

run "version_normalization" {
  command = plan

  variables {
    rc_pade_version = "0.1.0"
  }

  assert {
    condition     = output.rc_pade_version == "v0.1.0"
    error_message = "rc_pade_version without a leading v should be normalized"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_PADE_VERSION='v0.1.0'")
    error_message = "installer should receive the normalized version"
  }
}

run "version_with_prefix_unchanged" {
  command = plan

  variables {
    rc_pade_version = "v0.1.0"
  }

  assert {
    condition     = output.rc_pade_version == "v0.1.0"
    error_message = "rc_pade_version with a leading v should be preserved"
  }
}

run "invalid_version" {
  command = plan

  variables {
    rc_pade_version = "latest"
  }

  expect_failures = [var.rc_pade_version]
}

run "no_credential_material" {
  command = plan

  assert {
    condition = !can(regex(
      "(?i)(token|secret|password|private key|ghp_|github_pat_|gho_|ghs_)",
      local.install_script,
    ))
    error_message = "installer must not contain credential material"
  }
}
