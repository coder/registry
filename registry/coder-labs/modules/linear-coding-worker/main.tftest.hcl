run "defaults" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition = module.coder_utils.scripts == [
      "coder-labs-linear-coding-worker-install_script",
      "coder-labs-linear-coding-worker-start_script",
    ]
    error_message = "The module must install the worker, then start it."
  }

  assert {
    condition     = strcontains(local.install_script, "CHANNEL='prod'")
    error_message = "The prod channel must be the default."
  }

  assert {
    condition     = strcontains(local.install_script, base64encode(jsonencode(["~/"])))
    error_message = "The home directory must be the default folder."
  }
}

run "rejects_unknown_channel" {
  command = plan

  variables {
    agent_id = "test-agent"
    channel  = "nightly"
  }

  expect_failures = [var.channel]
}

run "rejects_relative_folder" {
  command = plan

  variables {
    agent_id = "test-agent"
    folders  = ["projects"]
  }

  expect_failures = [var.folders]
}

run "uses_release_mirror" {
  command = plan

  variables {
    agent_id     = "test-agent"
    releases_url = "https://mirror.example.com/linear/"
  }

  assert {
    condition     = strcontains(local.install_script, "RELEASES_URL='https://mirror.example.com/linear'")
    error_message = "The install script must use the configured mirror without a trailing slash."
  }
}

run "adds_login_app" {
  command = plan

  variables {
    agent_id = "test-agent"
    order    = 3
  }

  assert {
    condition     = coder_app.login.slug == "linear" && coder_app.login.order == 3
    error_message = "The module must add the Linear login app."
  }
}

run "can_skip_install" {
  command = plan

  variables {
    agent_id = "test-agent"
    install  = false
  }

  assert {
    condition     = strcontains(local.install_script, "INSTALL='false'")
    error_message = "install = false should reach the install script."
  }
}
