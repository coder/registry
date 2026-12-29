# Offline test for the devbox-linux Coder template.
#
# Both providers are mocked, so this needs no Coder deployment, no PoolFuse
# credential, no cloud account and no network: `command = plan` never runs the
# SSH provisioner, and `mock_provider` never calls an API. It pins the wiring that
# makes the template safe: the lease is created in the customer's own cloud
# account, with the template's TTL and max_usd defaults, and the agent install
# script is attached to the leased machine.

mock_provider "coder" {
  mock_data "coder_workspace" {
    defaults = {
      id          = "11111111-1111-4111-8111-111111111111"
      name        = "devbox-test"
      start_count = 1
    }
  }

  mock_data "coder_workspace_owner" {
    defaults = {
      id              = "22222222-2222-4222-8222-222222222222"
      name            = "developer"
      email           = "developer@example.com"
      ssh_public_key  = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOfflineFixtureKeyForTerraformTests offline@test"
      ssh_private_key = "-----BEGIN OPENSSH PRIVATE KEY-----\noffline-fixture\n-----END OPENSSH PRIVATE KEY-----"
    }
  }

  mock_data "coder_parameter" {
    defaults = { value = "cpx22" }
  }
}

mock_provider "poolfuse" {
  mock_resource "poolfuse_byok_lease" {
    defaults = {
      id           = "lease-coder-0001"
      provider_key = "hetzner"
      state        = "running"
      server_id    = "server-coder-0001"
      ipv4         = "203.0.113.20"
      ipv6         = "2001:db8::20"
      expires_at   = "2027-01-01T08:00:00Z"
      plan_slug    = "cpx22"
      image_slug   = "ubuntu-24.04"
      hourly_usd   = "0.0120"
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
    condition     = poolfuse_byok_lease.workspace.name == "devbox-test"
    error_message = "The lease hostname must follow the workspace name."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.ssh_keys[0] == data.coder_workspace_owner.me.ssh_public_key
    error_message = "The workspace owner's key must be the only key installed on the lease."
  }

  assert {
    condition     = strcontains(poolfuse_byok_lease.workspace.user_data, "ssh_authorized_keys")
    error_message = "Cloud-init must install the workspace user's authorized key."
  }
}

run "normalises_the_workspace_name" {
  command = plan

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "devbox-test"
    error_message = "A plain workspace name must pass through unchanged."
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
      name = "devbox.staging"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "devbox-staging"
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
      name = "a"
    }
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.name == "ws-a"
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

run "uses_sensible_lease_defaults" {
  command = plan

  assert {
    condition     = poolfuse_byok_lease.workspace.ttl == "8h"
    error_message = "The default lease lifetime must be 8h."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.max_usd == "2.00"
    error_message = "The default compute ceiling must be 2.00 USD."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.server_type == "cpx22"
    error_message = "The default plan must come from the plan parameter."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.image == "ubuntu-24.04" && poolfuse_byok_lease.workspace.location == "fsn1"
    error_message = "The default image and location must be the template defaults."
  }
}

run "installs_the_agent_and_the_devbox_tooling" {
  command = plan

  assert {
    condition     = length(coder_agent.main) == 1
    error_message = "Exactly one agent must start for a running workspace."
  }

  assert {
    condition     = strcontains(coder_agent.main[0].startup_script, "devbox")
    error_message = "The devbox template must install devbox."
  }

  assert {
    condition     = strcontains(coder_agent.main[0].startup_script, "code-server")
    error_message = "The devbox template must install code-server."
  }

  assert {
    condition     = length(terraform_data.agent) == 1
    error_message = "The agent installer must run once per started workspace."
  }

  assert {
    condition     = coder_app.code_server[0].url == "http://localhost:13337"
    error_message = "The code-server app must point at the port the startup script uses."
  }
}

run "honours_an_explicit_connection" {
  command = plan

  variables {
    poolfuse_credential_id = "bbbbbbbb-2222-4222-8222-222222222222"
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.credential_id == "bbbbbbbb-2222-4222-8222-222222222222"
    error_message = "An explicit credential_id must be used as given."
  }

}

run "operator_policy_overrides" {
  command = plan

  variables {
    lease_ttl     = "2h"
    lease_max_usd = "0.50"
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.ttl == "2h"
    error_message = "An operator TTL must reach the lease."
  }

  assert {
    condition     = poolfuse_byok_lease.workspace.max_usd == "0.50"
    error_message = "An operator ceiling must reach the lease."
  }
}
