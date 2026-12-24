mock_provider "coder" {
  mock_data "coder_workspace" {
    defaults = {
      id          = "0a1b2c3d-4e5f-4000-8000-000000000001"
      name        = "my-workspace"
      start_count = 1
      transition  = "start"
    }
  }
  mock_data "coder_workspace_owner" {
    defaults = {
      id   = "00000000-0000-4000-8000-000000000002"
      name = "tester"
    }
  }
}

override_data {
  target = data.coder_parameter.size
  values = { value = "4gb" }
}

variables {
  pcplace_token = "pcp_test"
}

run "started_workspace" {
  command = plan

  assert {
    condition     = local.pc_name == "coder-0a1b2c3d4e5f"
    error_message = "The PC's name must be coder- plus the first 12 hex characters of the workspace id."
  }
  assert {
    condition     = length(terraform_data.agent) == 1
    error_message = "A started workspace must run the agent."
  }
  assert {
    condition     = coder_app.desktop[0].url == "https://coder-0a1b2c3d4e5f.on.pc.place"
    error_message = "The Desktop button must open this workspace's PC."
  }
}

run "stopped_workspace_keeps_its_pc" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      id          = "0a1b2c3d-4e5f-4000-8000-000000000001"
      name        = "my-workspace"
      start_count = 0
      transition  = "stop"
    }
  }

  assert {
    condition     = length(terraform_data.agent) == 0 && length(coder_app.desktop) == 0
    error_message = "A stopped workspace must not run the agent."
  }
  assert {
    condition     = terraform_data.pc.input.pc_name == "coder-0a1b2c3d4e5f"
    error_message = "A stopped workspace must keep its PC."
  }
}

run "another_size_is_applied_at_the_next_start" {
  command = plan

  override_data {
    target = data.coder_parameter.size
    values = { value = "8gb" }
  }

  assert {
    condition     = contains(terraform_data.agent[0].triggers_replace, "8gb")
    error_message = "A new size must run the start script again."
  }
  assert {
    condition     = !can(terraform_data.pc.input.size)
    error_message = "The size must not be part of the PC resource, or changing it could replace the PC."
  }
}

run "image_name_cannot_break_the_request" {
  command = plan

  variables {
    pc_image = "x\",\"size\":\"32gb"
  }

  expect_failures = [var.pc_image]
}
