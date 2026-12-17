mock_provider "coder" {}

variables {
  agent_id = "test-agent-id"
}

run "defaults" {
  command = plan

  assert {
    condition     = output.rc_version == "v0.6.3"
    error_message = "rc_version should default to v0.6.3"
  }

  assert {
    condition     = output.executable_path == "~/.local/bin/rc"
    error_message = "executable_path should be stable"
  }

  assert {
    condition     = output.scripts == ["after-certainty-rc-cli-install"]
    error_message = "only the install synchronization name should be exposed"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_VERSION='v0.6.3'")
    error_message = "installer should be rendered with the normalized rc-cli version"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_VERSION_RAW='0.6.3'")
    error_message = "installer should receive the raw version for asset naming"
  }

  assert {
    condition     = strcontains(local.install_script, "after-certainty-rc-cli-install")
    error_message = "wrapper should use the fail-closed install sync name"
  }

  assert {
    condition     = coder_script.install.icon == "/icon/rc-cli.svg"
    error_message = "install script should use the rc-cli icon Coder serves"
  }

  assert {
    condition     = strcontains(local.install_body, "RELEASES_DIR=\"$HOME/.coder-modules/after-certainty/rc-cli/releases\"")
    error_message = "the release cache should live under the module's .coder-modules root"
  }
}

run "version_normalization" {
  command = plan

  variables {
    rc_version = "0.6.3"
  }

  assert {
    condition     = output.rc_version == "v0.6.3"
    error_message = "rc_version without a leading v should be normalized"
  }

  assert {
    condition     = strcontains(local.install_body, "RC_VERSION='v0.6.3'")
    error_message = "installer should receive the normalized version"
  }
}

run "version_with_prefix_unchanged" {
  command = plan

  variables {
    rc_version = "v0.6.3"
  }

  assert {
    condition     = output.rc_version == "v0.6.3"
    error_message = "rc_version with a leading v should be preserved"
  }
}

run "invalid_version" {
  command = plan

  variables {
    rc_version = "latest"
  }

  expect_failures = [var.rc_version]
}

run "no_credential_material" {
  command = plan

  assert {
    condition = !can(regex(
      "(?i)(token|secret|password|private key|ghp_|github_pat_|gho_|ghs_)",
      "${local.install_body}\n${local.install_script}",
    ))
    error_message = "installer must not contain credential material"
  }
}
