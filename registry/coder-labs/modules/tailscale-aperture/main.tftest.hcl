run "defaults" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = output.base_url == "http://127.0.0.1:8991"
    error_message = "base_url should be the bridge on the default port"
  }

  assert {
    condition     = output.anthropic_base_url == output.base_url
    error_message = "anthropic_base_url should equal base_url"
  }

  assert {
    condition     = length(output.coder_headers) == 4 && strcontains(output.anthropic_custom_headers, "X-Coder-Workspace: ")
    error_message = "coder_headers should carry owner, workspace, workspace ID, and template, and anthropic_custom_headers should list them as Name: value lines"
  }

  assert {
    condition     = output.openai_base_url == "http://127.0.0.1:8991/v1"
    error_message = "openai_base_url should be base_url plus /v1"
  }

  assert {
    condition     = output.mcp_url == "http://127.0.0.1:8991/v1/mcp"
    error_message = "mcp_url should be base_url plus /v1/mcp"
  }

  assert {
    condition     = local.module_directory == "$HOME/.coder-modules/coder-labs/tailscale-aperture"
    error_message = "module data should live under the standard module root"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_APERTURE_VERSION='v0.1.5'")
    error_message = "install script should pin Aperture CLI v0.1.5 by default"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_INSTALL_DIR='$HOME/.local/bin'")
    error_message = "install script should default to $HOME/.local/bin"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_APERTURE_URL='http://ai'")
    error_message = "install script should default to http://ai"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_BRIDGE_NAME='coder'") && strcontains(local.start_script, "ARG_BRIDGE_NAME='coder'")
    error_message = "both scripts should use the default bridge name coder"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_INSTALL_APERTURE='true'")
    error_message = "install_aperture should default to true"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_AUTH_KEY=$(echo -n '' | base64 -d)")
    error_message = "start script should have an empty auth key by default"
  }

  assert {
    condition     = strcontains(local.start_script, "-w '%%{http_code}'")
    error_message = "the curl format string should survive templatefile escaping"
  }
}

run "custom_settings" {
  command = plan

  variables {
    agent_id         = "test-agent"
    port             = 9000
    bridge_name      = "work"
    aperture_url     = "http://aperture"
    aperture_version = "v0.2.0"
    install_dir      = "/opt/aperture/bin"
    install_aperture = false
  }

  assert {
    condition     = output.base_url == "http://127.0.0.1:9000"
    error_message = "base_url should use the configured port"
  }

  assert {
    condition     = output.openai_base_url == "http://127.0.0.1:9000/v1"
    error_message = "openai_base_url should use the configured port"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_PORT='9000'") && strcontains(local.start_script, "ARG_PORT='9000'")
    error_message = "both scripts should use the configured port"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_APERTURE_URL='http://aperture'")
    error_message = "install script should use the configured Aperture URL"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_APERTURE_VERSION='v0.2.0'")
    error_message = "install script should use the configured version"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_INSTALL_DIR='/opt/aperture/bin'") && strcontains(local.start_script, "ARG_INSTALL_DIR='/opt/aperture/bin'")
    error_message = "both scripts should use the configured install_dir"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_BRIDGE_NAME='work'")
    error_message = "install script should use the configured bridge name"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_INSTALL_APERTURE='false'")
    error_message = "install_aperture = false should reach the install script"
  }
}

run "auth_key_is_encoded_not_plain" {
  command = plan

  variables {
    agent_id           = "test-agent"
    tailscale_auth_key = "tskey-auth-test-123"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_AUTH_KEY=$(echo -n '${base64encode("tskey-auth-test-123")}' | base64 -d)")
    error_message = "start script should carry the auth key base64 encoded"
  }

  assert {
    condition     = !strcontains(local.start_script, "tskey-auth-test-123")
    error_message = "start script should not contain the raw auth key"
  }

  assert {
    condition     = !strcontains(local.install_script, base64encode("tskey-auth-test-123"))
    error_message = "install script should not carry the auth key"
  }
}

run "scripts_output_lists_install_and_start" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition = output.scripts == [
      "coder-labs-tailscale-aperture-install_script",
      "coder-labs-tailscale-aperture-start_script",
    ]
    error_message = "scripts output should list the install and start scripts in order"
  }
}

run "rejects_bad_port" {
  command = plan

  variables {
    agent_id = "test-agent"
    port     = 70000
  }

  expect_failures = [
    var.port,
  ]
}

run "rejects_bad_url" {
  command = plan

  variables {
    agent_id     = "test-agent"
    aperture_url = "ai"
  }

  expect_failures = [
    var.aperture_url,
  ]
}

run "rejects_bad_version" {
  command = plan

  variables {
    agent_id         = "test-agent"
    aperture_version = "latest"
  }

  expect_failures = [
    var.aperture_version,
  ]
}

run "rejects_bad_bridge_name" {
  command = plan

  variables {
    agent_id    = "test-agent"
    bridge_name = "My Bridge"
  }

  expect_failures = [
    var.bridge_name,
  ]
}

run "external_auth" {
  command = plan

  variables {
    agent_id                   = "test-agent"
    tailscale_external_auth_id = "tailscale"
  }

  override_data {
    target = data.coder_workspace_owner.me
    values = {
      session_token = "test-session-token"
    }
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_EXTERNAL_AUTH_ID='tailscale'") && !strcontains(local.start_script, "ARG_UNLINK_TOKEN=$(echo -n '' | base64 -d)")
    error_message = "with an external auth ID, the start script should read the owner's Tailscale key from Coder and get a token to unlink it after use"
  }

  assert {
    condition     = !strcontains(local.start_script, "test-session-token") && !strcontains(local.install_script, base64encode("test-session-token"))
    error_message = "the session token should reach only the start script, base64 encoded"
  }
}

run "external_auth_without_unlink" {
  command = plan

  variables {
    agent_id                   = "test-agent"
    tailscale_external_auth_id = "tailscale"
    unlink_after_join          = false
  }

  override_data {
    target = data.coder_workspace_owner.me
    values = {
      session_token = "test-session-token"
    }
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_EXTERNAL_AUTH_ID='tailscale'") && strcontains(local.start_script, "ARG_UNLINK_TOKEN=$(echo -n '' | base64 -d)")
    error_message = "unlink_after_join = false should leave the session token out of the start script"
  }
}

run "rejects_bad_external_auth_id" {
  command = plan

  variables {
    agent_id                   = "test-agent"
    tailscale_external_auth_id = "tail scale"
  }

  expect_failures = [
    var.tailscale_external_auth_id,
  ]
}

run "auth_key_wins_over_external_auth" {
  command = plan

  variables {
    agent_id                   = "test-agent"
    tailscale_auth_key         = "tskey-auth-test"
    tailscale_external_auth_id = "tailscale"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_EXTERNAL_AUTH_ID=''") && strcontains(local.start_script, "ARG_UNLINK_TOKEN=$(echo -n '' | base64 -d)")
    error_message = "an explicit auth key should turn off external auth and the unlink token"
  }
}
