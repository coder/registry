mock_provider "coder" {
  mock_data "coder_workspace" {
    defaults = {
      id          = "0b6b6a5e-0000-4000-8000-000000000001"
      name        = "test"
      start_count = 1
      transition  = "start"
      access_url  = "https://coder.example.com"
    }
  }
  mock_data "coder_provisioner" {
    defaults = {
      arch = "amd64"
    }
  }
}

variables {
  image = "registry.example.org/workspace@sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
}

override_data {
  target = data.coder_parameter.network_isolation
  values = { value = "isolated" }
}

run "isolated_allows_only_coder" {
  command = plan

  assert {
    condition     = data.coder_parameter.network_isolation.form_type == "radio" && alltrue([for option in data.coder_parameter.network_isolation.option : length(option.icon) > 0])
    error_message = "Use radio options with icons because the dropdown only displays text."
  }
  assert {
    condition     = local.policy.rules[0].tlsPassthrough.hostnames == tolist(["coder.example.com"])
    error_message = "Fully isolated must allow no hosts besides Coder."
  }
  assert {
    condition     = local.template.snapshotConfig.goldenSnapshotConfig.mode == "GOLDEN_SNAPSHOT_MODE_DISABLED" && local.template.snapshotConfig.preferredFidelity == "SNAPSHOT_FIDELITY_VOLUMES" && local.template.containers[0].volumeMounts[0].mountPath == "/home/coder"
    error_message = "Cold starts must preserve the home volume without cloning agent memory."
  }
  assert {
    condition     = local.actor == "ws-0b6b6a5e-0000-4000-8000-000000000001" && length(terraform_data.running) == 1
    error_message = "The running actor must follow the stable workspace ID."
  }
}

run "github_profile" {
  command = plan

  override_data {
    target = data.coder_parameter.network_isolation
    values = { value = "github" }
  }

  assert {
    condition     = contains(local.policy.rules[0].tlsPassthrough.hostnames, "github.com") && !contains(local.policy.rules[0].tlsPassthrough.hostnames, "registry.npmjs.org")
    error_message = "GitHub only must allow GitHub and not npm."
  }
}

run "development_profile" {
  command = plan

  override_data {
    target = data.coder_parameter.network_isolation
    values = { value = "development" }
  }

  assert {
    condition     = contains(local.policy.rules[0].tlsPassthrough.hostnames, "registry.npmjs.org") && contains(local.policy.rules[0].tlsPassthrough.hostnames, "pypi.org")
    error_message = "GitHub and package registries must allow npm and PyPI."
  }
}

run "stopped_workspace_has_no_token" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      id          = "0b6b6a5e-0000-4000-8000-000000000001"
      start_count = 0
      transition  = "stop"
      access_url  = "https://coder.example.com"
    }
  }

  assert {
    condition     = length(terraform_data.running) == 0 && !contains([for e in local.template.containers[0].env : e.name], "CODER_AGENT_TOKEN")
    error_message = "A stopped workspace must have no active template or agent token."
  }
}

run "custom_hosts_and_ports" {
  command = plan

  override_data {
    target = data.coder_parameter.network_isolation
    values = { value = "custom" }
  }
  override_data {
    target = data.coder_parameter.custom_hosts
    values = { value = "[\"*.Example.com\", \" github.com \", \"github.com\"]" }
  }
  override_data {
    target = data.coder_parameter.custom_ports
    values = { value = "[\"443\", \"80\"]" }
  }

  assert {
    condition     = local.policy.rules[0].tlsPassthrough.hostnames == tolist(["coder.example.com", "*.example.com", "github.com"])
    error_message = "Custom hosts must be trimmed, lower case, and unique."
  }
  assert {
    condition     = local.policy.rules[1].http.ports.numbers == [80] && local.policy.rules[1].http.hostnames == local.custom_hosts
    error_message = "Custom must use the chosen ports."
  }
  assert {
    condition     = length(data.coder_parameter.custom_problems) == 0
    error_message = "Valid Custom fields must not show the problems field."
  }
}

run "custom_rejects_bad_hosts" {
  command = plan

  override_data {
    target = data.coder_parameter.network_isolation
    values = { value = "custom" }
  }
  override_data {
    target = data.coder_parameter.custom_hosts
    values = { value = "[\"10.0.0.1\", \"*.com\", \"api.svc\", \"metadata.internal\", \"kubernetes.default\", \"my-service.my-cluster\", \"ok.example.com\"]" }
  }
  override_data {
    target = data.coder_parameter.custom_ports
    values = { value = "[\"443\"]" }
  }

  assert {
    condition     = local.custom_bad == ["10.0.0.1", "*.com", "api.svc", "metadata.internal", "kubernetes.default", "my-service.my-cluster"]
    error_message = "Custom must reject IP addresses, top-level wildcards, and cluster names."
  }

  expect_failures = [terraform_data.custom_check]
}

run "custom_needs_a_port" {
  command = plan

  override_data {
    target = data.coder_parameter.network_isolation
    values = { value = "custom" }
  }
  override_data {
    target = data.coder_parameter.custom_hosts
    values = { value = "[\"github.com\"]" }
  }
  override_data {
    target = data.coder_parameter.custom_ports
    values = { value = "[]" }
  }

  assert {
    condition     = local.custom_problems == 1
    error_message = "Custom with no port must count one problem."
  }

  expect_failures = [terraform_data.custom_check]
}

run "presets_have_prebuilds" {
  variables { prebuild_instances = 1 }
  command = plan

  assert {
    condition     = length(data.coder_workspace_preset.profile) == 3 && !contains(keys(data.coder_workspace_preset.profile), "custom")
    error_message = "Every fixed profile, and not Custom, must be a preset."
  }
  assert {
    condition     = one(data.coder_workspace_preset.profile["isolated"].prebuilds).instances == 1
    error_message = "Presets must honor the requested prebuild count."
  }
}

run "prebuilds_off" {
  command = plan

  variables {
    prebuild_instances = 0
  }

  assert {
    condition     = length(data.coder_workspace_preset.profile["isolated"].prebuilds) == 0
    error_message = "prebuild_instances = 0 must turn prebuilds off."
  }
}

run "rejects_fractional_prebuilds" {
  command = plan

  variables {
    prebuild_instances = 1.5
  }

  expect_failures = [var.prebuild_instances]
}

run "rejects_empty_atespace" {
  command = plan

  variables {
    atespace = " "
  }

  expect_failures = [var.atespace]
}
