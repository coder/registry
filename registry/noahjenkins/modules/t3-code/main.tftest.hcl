run "defaults" {
  command = plan

  variables {
    agent_id = "foo"
  }

  assert {
    condition     = coder_app.t3_code[0].url == "http://localhost:3774/" && coder_app.t3_code[0].subdomain && coder_app.t3_code[0].share == "owner"
    error_message = "The dashboard app must open the launcher as an owner-only subdomain app."
  }

  assert {
    condition     = coder_app.t3_code_server[0].slug == "t3-code-server" && coder_app.t3_code_server[0].hidden && coder_app.t3_code_server[0].share == "owner"
    error_message = "T3 Code must be a hidden, owner-only app whose slug the launcher derives from the dashboard app's slug."
  }

  assert {
    condition     = coder_app.t3_code_server[0].url == "http://localhost:3773/" && coder_app.t3_code_server[0].subdomain
    error_message = "The T3 Code app must proxy to T3 Code on a subdomain."
  }

  assert {
    condition     = length(coder_app.pair) == 1 && length(coder_app.connect) == 0
    error_message = "Only the pairing app is enabled by default."
  }

  assert {
    condition     = length(coder_env.tailscale_auth_key) == 0 && length(coder_env.t3code_home) == 0
    error_message = "No environment variables are set by default."
  }

  assert {
    condition     = strcontains(local.start_script, "LAUNCHER_SLUG='t3-code'") && strcontains(local.start_script, "SERVER_SLUG='t3-code-server'")
    error_message = "The launcher must know both app slugs."
  }
}

run "custom_slug_and_ports" {
  command = plan

  variables {
    agent_id      = "foo"
    slug          = "t3"
    port          = 4000
    launcher_port = 4001
  }

  assert {
    condition     = coder_app.t3_code_server[0].slug == "t3-server" && coder_app.t3_code_server[0].url == "http://localhost:4000/"
    error_message = "The T3 Code app must follow the slug and port."
  }

  assert {
    condition     = coder_app.t3_code[0].url == "http://localhost:4001/" && one([for h in coder_app.t3_code[0].healthcheck : h.url]) == "http://localhost:4001/healthz"
    error_message = "The dashboard app and its health check must use the launcher port."
  }
}

run "web_app_disabled" {
  command = plan

  variables {
    agent_id = "foo"
    web_app  = false
  }

  assert {
    condition     = length(coder_app.t3_code) == 0 && length(coder_app.t3_code_server) == 0
    error_message = "web_app = false must not create the dashboard apps."
  }
}

run "tailscale" {
  command = plan

  variables {
    agent_id           = "foo"
    tailscale_auth_key = "tskey-auth-example"
  }

  assert {
    condition     = length(coder_env.tailscale_auth_key) == 1 && coder_env.tailscale_auth_key[0].name == "CODER_T3_TAILSCALE_AUTH_KEY"
    error_message = "The auth key must reach the workspace through the environment."
  }

  assert {
    condition     = !strcontains(local.start_script, "tskey-auth-example") && !strcontains(local.install_script, "tskey-auth-example")
    error_message = "The auth key must not be rendered into a script."
  }

  assert {
    condition     = strcontains(local.start_script, "TAILSCALE='true'") && strcontains(local.pair_script, "TAILSCALE='true'")
    error_message = "Tailscale must be enabled in the start and pairing scripts."
  }
}

run "data_dir" {
  command = plan

  variables {
    agent_id = "foo"
    data_dir = "~/t3-data"
  }

  assert {
    condition     = coder_env.t3code_home[0].name == "T3CODE_HOME" && coder_env.t3code_home[0].value == "~/t3-data"
    error_message = "data_dir must set T3CODE_HOME."
  }
}

run "connect_app" {
  command = plan

  variables {
    agent_id    = "foo"
    connect_app = true
    pair_app    = false
  }

  assert {
    condition     = length(coder_app.connect) == 1 && length(coder_app.pair) == 0
    error_message = "connect_app and pair_app must toggle their apps."
  }
}

run "invalid_version" {
  command = plan

  variables {
    agent_id   = "foo"
    t3_version = "v0.1.16"
  }

  expect_failures = [var.t3_version]
}

run "invalid_slug" {
  command = plan

  variables {
    agent_id = "foo"
    slug     = "t3--code"
  }

  expect_failures = [var.slug]
}

run "relative_data_dir" {
  command = plan

  variables {
    agent_id = "foo"
    data_dir = "t3-data"
  }

  expect_failures = [var.data_dir]
}

run "invalid_download_url" {
  command = plan

  variables {
    agent_id        = "foo"
    t3_download_url = "github.com/pingdotgg/t3code/releases/download"
  }

  expect_failures = [var.t3_download_url]
}
