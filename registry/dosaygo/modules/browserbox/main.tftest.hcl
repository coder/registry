mock_provider "coder" {}

run "defaults" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = var.image == "ghcr.io/browserbox/browserbox:21.1.9@sha256:8289b0fd747e4108b55c324d6d6c0d35a1743a83926688e4f2040ad7a11dac92"
    error_message = "Default image must pin BrowserBox 21.1.9 by OCI digest."
  }

  assert {
    condition     = coder_app.browserbox[0].url == "http://localhost:8080"
    error_message = "Default coder_app URL must target localhost:8080."
  }

  assert {
    condition     = coder_app.browserbox[0].slug == "browserbox" && coder_app.browserbox[0].display_name == "BrowserBox" && coder_app.browserbox[0].icon == "/icon/browserbox.svg"
    error_message = "coder_app metadata must match BrowserBox defaults."
  }

  assert {
    condition     = coder_app.browserbox[0].subdomain && coder_app.browserbox[0].share == "owner"
    error_message = "coder_app must default to subdomain=true and share=owner."
  }

  assert {
    condition     = local.module_directory == "$HOME/.coder-modules/dosaygo/browserbox"
    error_message = "module_directory must follow the standard per-module root."
  }

  assert {
    condition     = length(coder_env.license_key) == 0 && length(coder_env.login_token) == 0
    error_message = "Empty license_key and login_token must not create coder_env resources."
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_PULL_IMAGE='true'") && strcontains(local.start_script, "ARG_ACCEPT_AGREEMENT='false'")
    error_message = "Default install and start scripts must carry pull_image=true and accept_agreement=false."
  }
}

run "custom_configuration_and_service_hosts" {
  command = plan

  variables {
    agent_id         = "test-agent"
    accept_agreement = true
    license_key_file = "/run/secrets/browserbox.key"
    pull_image       = false
    port             = 9090
    tls_mode         = "provided"
    sudoless         = false
    add_sys_nice     = true
    docker_host      = "unix:///var/run/docker.sock"
    subdomain        = false
    share            = "authenticated"
    order            = 4
    group            = "Browsers"
    service_hosts = {
      main     = "browser.example.com"
      audio    = "audio.example.com"
      docs     = "docs.example.com"
      devtools = "devtools.example.com"
    }
  }

  assert {
    condition     = length(coder_app.browserbox) == 0
    error_message = "With service_hosts set, no coder_app is created (BrowserBox would answer 421 to Coder's hostname)."
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_PULL_IMAGE='false'") && strcontains(local.install_script, base64encode("unix:///var/run/docker.sock"))
    error_message = "install_script must honor pull_image=false and docker_host."
  }

  assert {
    condition = (
      strcontains(local.start_script, "ARG_ACCEPT_AGREEMENT='true'") &&
      strcontains(local.start_script, "ARG_TLS_MODE='provided'") &&
      strcontains(local.start_script, "ARG_SUDOLESS='false'") &&
      strcontains(local.start_script, "ARG_ADD_SYS_NICE='true'") &&
      strcontains(local.start_script, base64encode("/run/secrets/browserbox.key")) &&
      strcontains(local.start_script, base64encode(jsonencode({
        main     = "browser.example.com"
        audio    = "audio.example.com"
        docs     = "docs.example.com"
        devtools = "devtools.example.com"
      })))
    )
    error_message = "start_script must encode custom service_hosts, license_key_file, and runtime flags."
  }
}

run "sensitive_env_injection_without_script_leak" {
  command = apply

  variables {
    agent_id         = "test-agent"
    accept_agreement = true
    license_key      = "AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-1111-2222"
    login_token      = "0123456789abcdef0123456789abcdef"
  }

  assert {
    condition     = length(output.scripts) == 2
    error_message = "Module must expose both install and start coder_utils sync scripts."
  }

  assert {
    condition     = length(coder_env.license_key) == 1 && coder_env.license_key[0].name == "BROWSERBOX_LICENSE_KEY"
    error_message = "license_key must be injected via coder_env BROWSERBOX_LICENSE_KEY."
  }

  assert {
    condition     = length(coder_env.login_token) == 1 && coder_env.login_token[0].name == "BROWSERBOX_LOGIN_TOKEN"
    error_message = "login_token must be injected via coder_env BROWSERBOX_LOGIN_TOKEN."
  }

  assert {
    condition     = !strcontains(local.start_script, "AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-1111-2222") && !strcontains(local.start_script, "0123456789abcdef0123456789abcdef")
    error_message = "Sensitive license_key and login_token values must never be embedded in materialized scripts."
  }
}

run "rejects_reserved_port_5888" {
  command = plan

  variables {
    agent_id = "test-agent"
    port     = 5888
  }

  expect_failures = [var.port]
}

run "rejects_reserved_port_8888" {
  command = plan

  variables {
    agent_id = "test-agent"
    port     = 8888
  }

  expect_failures = [var.port]
}

run "rejects_out_of_range_port" {
  command = plan

  variables {
    agent_id = "test-agent"
    port     = 70000
  }

  expect_failures = [var.port]
}

run "rejects_invalid_license_key_format" {
  command = plan

  variables {
    agent_id    = "test-agent"
    license_key = "not-a-valid-key"
  }

  expect_failures = [var.license_key]
}

run "rejects_both_license_key_and_file" {
  command = plan

  variables {
    agent_id         = "test-agent"
    license_key      = "AAAA-BBBB-CCCC-DDDD-EEEE-FFFF-1111-2222"
    license_key_file = "/run/secrets/browserbox.key"
  }

  expect_failures = [var.license_key_file]
}

run "rejects_invalid_login_token" {
  command = plan

  variables {
    agent_id    = "test-agent"
    login_token = "too-short"
  }

  expect_failures = [var.login_token]
}

run "rejects_duplicate_service_hosts" {
  command = plan

  variables {
    agent_id = "test-agent"
    service_hosts = {
      main     = "browser.example.com"
      audio    = "browser.example.com"
      docs     = "docs.example.com"
      devtools = "devtools.example.com"
    }
  }

  expect_failures = [var.service_hosts]
}

run "rejects_invalid_share" {
  command = plan

  variables {
    agent_id = "test-agent"
    share    = "everyone"
  }

  expect_failures = [var.share]
}

run "rejects_invalid_tls_mode" {
  command = plan

  variables {
    agent_id = "test-agent"
    tls_mode = "insecure"
  }

  expect_failures = [var.tls_mode]
}

run "coder_app_custom_settings_without_service_hosts" {
  command = plan

  variables {
    agent_id  = "test-agent"
    port      = 9090
    subdomain = false
    share     = "authenticated"
    order     = 4
    group     = "Browsers"
  }

  assert {
    condition     = coder_app.browserbox[0].url == "http://localhost:9090" && !coder_app.browserbox[0].subdomain && coder_app.browserbox[0].share == "authenticated" && coder_app.browserbox[0].order == 4 && coder_app.browserbox[0].group == "Browsers"
    error_message = "coder_app must reflect custom port, subdomain, share, order and group."
  }
}

run "stop_script_stops_before_removing" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = coder_script.stop.run_on_stop && strcontains(local.stop_script, "docker stop --time 300")
    error_message = "A run_on_stop script must stop the container with a long timeout."
  }
}

run "icon_variable_overrides_default" {
  command = plan

  variables {
    agent_id         = "agent-123"
    accept_agreement = true
    icon             = "https://icons.example.com/bb.svg"
  }

  assert {
    condition     = coder_app.browserbox[0].icon == "https://icons.example.com/bb.svg"
    error_message = "icon variable must set the coder_app icon."
  }
}

run "empty_icon_rejected" {
  command = plan

  variables {
    agent_id         = "agent-123"
    accept_agreement = true
    icon             = " "
  }

  expect_failures = [var.icon]
}

run "login_at_root_puts_token_in_app_url" {
  command = plan

  variables {
    agent_id         = "agent-1"
    accept_agreement = true
    license_key_file = "/run/secrets/browserbox-license.key"
    login_token      = "0123456789abcdef0123456789abcdef"
  }

  assert {
    condition     = coder_app.browserbox[0].url == "http://localhost:8080/?token=0123456789abcdef0123456789abcdef"
    error_message = "With login_token set, the app URL must be /?token=<login_token> by default."
  }
}

run "login_at_root_off_keeps_plain_app_url" {
  command = plan

  variables {
    agent_id         = "agent-1"
    accept_agreement = true
    license_key_file = "/run/secrets/browserbox-license.key"
    login_token      = "0123456789abcdef0123456789abcdef"
    login_at_root    = false
  }

  assert {
    condition     = coder_app.browserbox[0].url == "http://localhost:8080"
    error_message = "login_at_root = false must keep the plain app URL."
  }
}

run "no_login_token_keeps_plain_app_url" {
  command = plan

  variables {
    agent_id         = "agent-1"
    accept_agreement = true
    license_key_file = "/run/secrets/browserbox-license.key"
  }

  assert {
    condition     = coder_app.browserbox[0].url == "http://localhost:8080"
    error_message = "Without login_token the app URL must stay plain."
  }
}

run "policy_unset_has_no_mount" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_POLICY_B64=''")
    error_message = "start script must carry no policy by default"
  }
}

run "policy_set_is_mounted_read_only" {
  command = plan

  variables {
    agent_id = "test-agent"
    policy   = "{\"featureControls\":{\"copy\":\"deny\"}}"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_POLICY_B64='${base64encode("{\"featureControls\":{\"copy\":\"deny\"}}")}'")
    error_message = "start script must carry the policy, base64-encoded"
  }

  assert {
    condition     = strcontains(local.start_script, "/etc/browserbox/policy.json:ro")
    error_message = "start script must mount the policy read-only as the global policy"
  }
}

run "rejects_policy_that_is_not_json" {
  command = plan

  variables {
    agent_id = "test-agent"
    policy   = "copy=deny"
  }

  expect_failures = [var.policy]
}
