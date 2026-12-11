mock_provider "coder" {
  mock_data "coder_workspace" {
    defaults = {
      id          = "0a1b2c3d-4e5f-4000-8000-000000000001"
      name        = "My-Workspace"
      start_count = 1
      transition  = "start"
    }
  }
  mock_data "coder_workspace_owner" {
    defaults = {
      id   = "00000000-0000-4000-8000-000000000002"
      name = "Tester"
    }
  }
}

override_data {
  target = data.coder_parameter.region
  values = { value = "fra" }
}

override_data {
  target = data.coder_parameter.size
  values = { value = "2x8" }
}

variables {
  boxd_api_key = "test-key"
}

run "defaults" {
  command = plan

  assert {
    condition     = local.machine_name == "coder-0a1b2c3d4e5f"
    error_message = "The machine name must be the prefix plus the first 12 hex characters of the workspace id."
  }
  assert {
    condition     = var.isolated == true
    error_message = "Machines must be isolated by default."
  }
  assert {
    condition     = local.vcpu == "2" && local.memory == "8G"
    error_message = "2x8 must map to 2 vCPU and 8G."
  }
  assert {
    condition     = local.labels["coder-workspace-id"] == "0a1b2c3d-4e5f-4000-8000-000000000001"
    error_message = "Every machine must carry its workspace id as a label: the scripts find machines by it."
  }
  assert {
    condition     = local.labels["coder-owner"] == "tester" && local.labels["coder-workspace"] == "my-workspace"
    error_message = "Owner and workspace labels must be lowercase."
  }
  assert {
    condition     = length(terraform_data.agent) == 1
    error_message = "A started workspace must run the agent."
  }
  assert {
    condition     = var.idle_hibernate_timeout == 3600
    error_message = "Machines must hibernate on their own after an hour without traffic by default."
  }
}

run "stopped_workspace_keeps_machine" {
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
    condition     = length(terraform_data.agent) == 0
    error_message = "A stopped workspace must not run the agent."
  }
  assert {
    condition     = terraform_data.machine.input.workspace_id == "0a1b2c3d-4e5f-4000-8000-000000000001"
    error_message = "A stopped workspace must keep its machine."
  }
}

run "size_and_extra_labels" {
  command = plan

  variables {
    machine_name_prefix = "dev-"
    machine_labels      = { team = "platform" }
  }

  override_data {
    target = data.coder_parameter.size
    values = { value = "8x32" }
  }

  assert {
    condition     = local.vcpu == "8" && local.memory == "32G"
    error_message = "8x32 must map to 8 vCPU and 32G."
  }
  assert {
    condition     = startswith(local.machine_name, "dev-")
    error_message = "The name prefix must be used."
  }
  assert {
    condition     = local.labels["team"] == "platform" && local.labels["coder-workspace-id"] != ""
    error_message = "Extra labels must be merged with the template's own labels."
  }
}

run "rejects_bad_prefix" {
  command = plan

  variables {
    machine_name_prefix = "Bad_Prefix"
  }

  expect_failures = [var.machine_name_prefix]
}

run "rejects_bad_labels" {
  command = plan

  variables {
    machine_labels = { "Team" = "a,b" }
  }

  expect_failures = [var.machine_labels]
}

run "rejects_negative_hibernate_timeout" {
  command = plan

  variables {
    idle_hibernate_timeout = -1
  }

  expect_failures = [var.idle_hibernate_timeout]
}
