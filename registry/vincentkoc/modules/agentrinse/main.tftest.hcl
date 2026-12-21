mock_provider "coder" {}

variables {
  agent_id = "test-agent"
}

run "default_release" {
  command = plan

  assert {
    condition     = strcontains(local.install_script, "version='1.4.0'")
    error_message = "The install script must pin the default release."
  }
}

run "custom_release" {
  command = plan

  variables {
    agentrinse_version = "1.3.0"
  }

  assert {
    condition     = strcontains(local.install_script, "version='1.3.0'")
    error_message = "The installer must use the requested release."
  }
}

run "reject_dist_tag" {
  command = plan

  variables {
    agentrinse_version = "latest"
  }

  expect_failures = [var.agentrinse_version]
}

run "reject_noncanonical_release" {
  command = plan

  variables {
    agentrinse_version = "01.4.0"
  }

  expect_failures = [var.agentrinse_version]
}
