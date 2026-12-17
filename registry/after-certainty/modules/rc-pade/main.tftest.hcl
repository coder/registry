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
    condition     = strcontains(local.install_body, "RC_PADE_ARCHIVE_SHA256=''")
    error_message = "archive checksum pin should default to empty"
  }

  assert {
    condition     = strcontains(local.install_script, "after-certainty-rc-pade-install")
    error_message = "wrapper should use the fail-closed install sync name"
  }

  assert {
    condition     = coder_script.install.icon == "/icon/rc-pade.svg"
    error_message = "install script should use the rc-pade icon Coder serves"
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

run "archive_checksum_pin" {
  command = plan

  variables {
    rc_pade_archive_sha256 = "FFE7D8AB8A7725855B13BE656DEF5F013FF6C8ED93CC739ECE98CFDE9185598B"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_PADE_ARCHIVE_SHA256='ffe7d8ab8a7725855b13be656def5f013ff6c8ed93cc739ece98cfde9185598b'")
    error_message = "archive pin should be normalized and passed to the installer"
  }
}

run "invalid_archive_checksum_pin" {
  command = plan

  variables {
    rc_pade_archive_sha256 = "not-a-sha256"
  }

  expect_failures = [var.rc_pade_archive_sha256]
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
