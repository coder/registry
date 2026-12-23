mock_provider "coder" {}

run "defaults" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_ACCEPT_AGREEMENT='false'")
    error_message = "The agreement must not be accepted by default."
  }

  assert {
    condition     = strcontains(var.download_url, "/v6.5.3/gripui-linux-x64.tar.gz") && length(var.download_sha256) == 64
    error_message = "The default download must be a pinned release with a checksum."
  }

  assert {
    condition     = length(coder_env.license_key) == 0 && strcontains(local.stop_script, "ARG_DEACTIVATE='false'")
    error_message = "Without a key there must be no license env and no deactivation on stop."
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_CONTAINER_NAME='browserbox'") && strcontains(local.start_script, "ARG_PORT='8080'")
    error_message = "Container name and port must match the browserbox module's defaults."
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_PER_WORKSPACE_MACHINE_ID='true'")
    error_message = "Each workspace must get its own machine id by default."
  }

  assert {
    condition     = coder_script.stop.run_on_stop
    error_message = "The stop script must run when the workspace stops."
  }

  assert {
    condition     = jsondecode(output.mcp).mcpServers.gripui.command == "gripui" && jsondecode(output.mcp).mcpServers.gripui.args[0] == "mcp"
    error_message = "The mcp output must run gripui mcp."
  }

  assert {
    condition     = join(" ", output.scripts) == "dosaygo-browserbox-grip-install_script dosaygo-browserbox-grip-start_script"
    error_message = "The scripts output must list the install and start scripts in order."
  }
}

run "license_key" {
  command = plan

  variables {
    agent_id    = "test-agent"
    license_key = "TEST-KEY_1"
  }

  assert {
    condition     = coder_env.license_key[0].name == "GRIP_LICENSE_KEY" && nonsensitive(coder_env.license_key[0].value) == "TEST-KEY_1"
    error_message = "license_key must be injected as GRIP_LICENSE_KEY."
  }

  assert {
    condition     = !strcontains(local.install_script, "TEST-KEY_1") && !strcontains(local.start_script, "TEST-KEY_1") && !strcontains(local.stop_script, "TEST-KEY_1")
    error_message = "license_key must not be written into a script."
  }

  assert {
    condition     = strcontains(local.stop_script, "ARG_DEACTIVATE='true'")
    error_message = "A key given to the module must be deactivated on stop."
  }
}

run "license_key_file_and_custom_container" {
  command = plan

  variables {
    agent_id         = "test-agent"
    license_key_file = "/run/secrets/grip.key"
    container_name   = "my-browserbox"
    port             = 9090
    docker_host      = "unix:///tmp/docker.sock"
  }

  assert {
    condition     = length(coder_env.license_key) == 0 && strcontains(local.stop_script, "ARG_DEACTIVATE='true'")
    error_message = "license_key_file must not create an env and must deactivate on stop."
  }

  assert {
    condition = alltrue([
      strcontains(local.start_script, "ARG_LICENSE_KEY_FILE='/run/secrets/grip.key'"),
      strcontains(local.start_script, "ARG_CONTAINER_NAME='my-browserbox'"),
      strcontains(local.start_script, "ARG_PORT='9090'"),
      strcontains(local.start_script, "ARG_DOCKER_HOST='unix:///tmp/docker.sock'"),
    ])
    error_message = "Custom settings must reach the start script."
  }
}

run "rejects_both_license_inputs" {
  command = plan

  variables {
    agent_id         = "test-agent"
    license_key      = "TEST-KEY"
    license_key_file = "/run/secrets/grip.key"
  }

  expect_failures = [var.license_key_file]
}

run "rejects_license_key_with_shell_characters" {
  command = plan

  variables {
    agent_id    = "test-agent"
    license_key = "bad'key"
  }

  expect_failures = [var.license_key]
}

run "rejects_relative_license_key_file" {
  command = plan

  variables {
    agent_id         = "test-agent"
    license_key_file = "grip.key"
  }

  expect_failures = [var.license_key_file]
}

run "rejects_port_without_room_for_the_engine_port" {
  command = plan

  variables {
    agent_id = "test-agent"
    port     = 65535
  }

  expect_failures = [var.port]
}

run "rejects_container_name_with_shell_characters" {
  command = plan

  variables {
    agent_id       = "test-agent"
    container_name = "a'b"
  }

  expect_failures = [var.container_name]
}

run "rejects_bad_checksum" {
  command = plan

  variables {
    agent_id        = "test-agent"
    download_sha256 = "abc"
  }

  expect_failures = [var.download_sha256]
}

run "rejects_zero_connect_timeout" {
  command = plan

  variables {
    agent_id        = "test-agent"
    connect_timeout = 0
  }

  expect_failures = [var.connect_timeout]
}
