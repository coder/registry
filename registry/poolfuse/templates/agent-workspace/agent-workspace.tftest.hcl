# Offline test for the agent-workspace Coder template.
#
# Both providers are mocked, so this needs no Coder deployment, no PoolFuse
# credential, no cloud account and no network: `command = plan` never runs the
# SSH provisioner, and `mock_provider` never calls an API. It pins the shorter
# agent-session TTL, the larger default plan, and the tmux/Node setup that keeps
# agent runs alive across terminal drops.

mock_provider "coder" {
  mock_data "coder_workspace" {
    defaults = {
      id          = "33333333-3333-4333-8333-333333333333"
      name        = "agent_test"
      start_count = 1
    }
  }

  mock_data "coder_workspace_owner" {
    defaults = {
      id              = "44444444-4444-4444-8444-444444444444"
      name            = "developer"
      email           = "developer@example.com"
      ssh_public_key  = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOfflineFixtureKeyForTerraformTests offline@test"
      ssh_private_key = "-----BEGIN OPENSSH PRIVATE KEY-----\noffline-fixture\n-----END OPENSSH PRIVATE KEY-----"
    }
  }

  mock_data "coder_parameter" {
    defaults = { value = "cpx31" }
  }
}

mock_provider "poolfuse" {
  mock_resource "poolfuse_byok_lease" {
    defaults = {
      id           = "lease-coder-0002"
      provider_key = "hetzner"
      state        = "running"
      server_id    = "server-coder-0002"
      ipv4         = "203.0.113.21"
      ipv6         = "2001:db8::21"
      expires_at   = "2027-01-01T04:00:00Z"
      plan_slug    = "cpx31"
      image_slug   = "ubuntu-24.04"
      hourly_usd   = "0.0240"
      reserved_usd = "0.0960"
    }
  }
}

run "creates_the_lease_in_the_customers_cloud_account" {
  command = plan

  assert {
    condition     = poolfuse_byok_lease.workspace.cloud == "hetzner"
    error_message = "With no credential_id the template must select the account's only validated Hetzner connection."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.ssh_keys[0] == data.coder_workspace_owner.me.ssh_public_key
    error_message = "The workspace owner's key must be the only key installed on the lease."
  }
}

run "uses_an_agent_session_lifetime" {
  command = plan

  assert {
    condition     = poolfuse_byok_lease.workspace.ttl == "4h"
    error_message = "Agent workspaces are short-lived: the default lease lifetime must be 4h."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.max_usd == "3.00"
    error_message = "The default compute ceiling must be 3.00 USD."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.server_type == "cpx31"
    error_message = "The default plan must be the memory-heavier cpx31."
  }
}

run "normalises_the_workspace_name" {
  command = plan

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "agent-test"
    error_message = "Underscores in a Coder workspace name must become hyphens for the lease hostname."
  }
}

# The lease hostname accepts 3–63 lowercase letters, digits or hyphens with an
# alphanumeric first and last character. Coder workspace names are often
# unsuitable as-is: dotted or underscored names are common, and short or padded
# ones exist. Each run below overrides only the workspace name, so a failure
# names the input that broke the normalisation.
run "normalises_a_dotted_workspace_name" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "agent.runner"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "agent-runner"
    error_message = "A dot in a Coder workspace name must become a hyphen for the lease hostname."
  }
}

run "normalises_an_underscore_padded_workspace_name" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "_x_"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "ws-x"
    error_message = "Underscores must become hyphens, the hyphens at either end must be trimmed, and a name shorter than three characters must be padded with ws-."
  }
}

run "pads_a_one_character_workspace_name" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "q"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "ws-q"
    error_message = "A one-character workspace name must be padded with ws- to reach the three-character hostname minimum."
  }
}

run "names_a_workspace_with_no_usable_characters" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "___"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "workspace"
    error_message = "A workspace name with no letters or digits must fall back to a valid hostname, not ws-."
  }
}

run "caps_a_long_workspace_name_without_a_trailing_hyphen" {
  command = plan

  override_data {
    target = data.coder_workspace.me
    values = {
      name = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-bbbbbbb"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    error_message = "A name cut at 63 characters must not end in the hyphen the cut leaves behind."
  }
}

run "installs_the_agent_and_the_agent_tooling" {
  command = plan

  assert {
    condition     = length(coder_agent.main) == 1
    error_message = "Exactly one agent must start for a running workspace."
  }

  assert {
    condition     = strcontains(coder_agent.main[0].startup_script, "tmux")
    error_message = "The agent template must keep a long-lived tmux session."
  }

  assert {
    condition     = strcontains(coder_agent.main[0].startup_script, "nodejs")
    error_message = "The agent template must install a Node runtime."
  }

  assert {
    condition     = length(terraform_data.agent) == 1
    error_message = "The agent installer must run once per started workspace."
  }
}

run "operator_policy_overrides" {
  command = plan

  variables {
    lease_ttl     = "1h30m"
    lease_max_usd = "1.25"
    poolfuse_plan = "cpx41"
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.ttl == "1h30m"
    error_message = "An operator TTL must reach the lease unchanged."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.max_usd == "1.25"
    error_message = "An operator ceiling must reach the lease."
  }
}
