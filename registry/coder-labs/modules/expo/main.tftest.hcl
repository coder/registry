run "defaults" {
  command = plan

  variables {
    agent_id = "test-agent"
  }

  assert {
    condition     = coder_app.metro.url == "http://localhost:8081"
    error_message = "the Metro app should point at the default Metro port"
  }

  assert {
    condition     = coder_app.metro.hidden == true
    error_message = "Metro answers browsers with its raw manifest, so its app should be hidden"
  }

  assert {
    condition     = coder_app.connect.command == "$HOME/.coder-modules/coder-labs/expo/bin/coder-expo connect"
    error_message = "the Expo button should open a terminal that runs coder-expo connect"
  }

  assert {
    condition     = coder_app.metro.subdomain == true
    error_message = "Metro serves from the root path, so the app must use a subdomain"
  }

  assert {
    condition     = coder_app.metro.share == "owner"
    error_message = "the Metro app should be private by default"
  }

  assert {
    condition     = length(coder_app.metro.healthcheck) == 0
    error_message = "no healthcheck without start_metro, so a stopped Metro does not mark the workspace unhealthy"
  }

  assert {
    condition     = length(coder_app.metro.icon) <= 256
    error_message = "Coder stores app icons in a varchar(256) column, so longer icons fail the workspace build"
  }

  assert {
    condition     = length(coder_env.expo_token) == 0
    error_message = "EXPO_TOKEN should not be set without expo_token"
  }

  assert {
    condition     = length(coder_script.stop_simulators) == 0
    error_message = "without simulators there are no sessions to stop when the workspace stops"
  }

  assert {
    condition     = local.module_dir_name == ".coder-modules/coder-labs/expo"
    error_message = "module data should live under .coder-modules/coder-labs/expo"
  }

  assert {
    condition     = strcontains(local.helper_script, "CONNECTION='coder'") && strcontains(local.helper_script, "METRO_PORT='8081'")
    error_message = "the helper should default to the coder connection on port 8081"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_AGENT_SKILLS='eas-simulator'")
    error_message = "the eas-simulator skill should be installed by default"
  }
}

run "metro_options" {
  command = plan

  variables {
    agent_id         = "test-agent"
    workdir          = "/home/coder/app/"
    metro_port       = 19000
    metro_connection = "tunnel"
    share            = "public"
    start_metro      = true
    agent_skills     = ["eas-simulator", "expo-dev-client"]
  }

  assert {
    condition     = coder_app.metro.url == "http://localhost:19000"
    error_message = "the Metro app should follow metro_port"
  }

  assert {
    condition     = coder_app.metro.share == "public"
    error_message = "the Metro app should use the share level"
  }

  assert {
    condition     = one([for hc in coder_app.metro.healthcheck : hc.url]) == "http://localhost:19000/status"
    error_message = "start_metro should add a healthcheck on Metro's status endpoint"
  }

  assert {
    condition     = local.workdir == "/home/coder/app"
    error_message = "the trailing slash should be trimmed from workdir"
  }

  assert {
    condition     = strcontains(local.helper_script, "CONNECTION='tunnel'") && strcontains(local.helper_script, base64encode("/home/coder/app"))
    error_message = "the helper should receive the connection and workdir"
  }

  assert {
    condition     = strcontains(local.install_script, "ARG_AGENT_SKILLS='eas-simulator expo-dev-client'")
    error_message = "every requested skill should reach the install script"
  }
}

run "simulator_buttons" {
  command = plan

  variables {
    agent_id   = "test-agent"
    workdir    = "/home/coder/app"
    simulators = ["ios", "android"]
  }

  assert {
    condition     = coder_app.simulator["ios"].url == "http://127.0.0.1:19080/?platform=ios" && coder_app.simulator["android"].url == "http://127.0.0.1:19080/?platform=android"
    error_message = "each simulator app should open the launcher for its platform"
  }

  assert {
    condition     = coder_app.simulator["ios"].share == "owner" && coder_app.simulator["android"].share == "owner"
    error_message = "the simulator preview controls the device, so its apps must stay private"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_SIMULATORS='ios android'") && strcontains(local.start_script, "ARG_START_METRO='false'")
    error_message = "the start script should start the launcher without Metro"
  }

  assert {
    condition     = !strcontains(local.install_script, "ARG_LAUNCHER_SCRIPT=''")
    error_message = "the launcher should be installed when simulators are set"
  }

  assert {
    condition     = strcontains(local.start_script, "ARG_SIMULATOR_UNVIEWED='2'")
    error_message = "the launcher should stop sessions no page has shown for 2 minutes by default"
  }

  assert {
    condition     = coder_script.stop_simulators[0].run_on_stop && strcontains(coder_script.stop_simulators[0].script, "ARG_SIMULATORS='ios android'")
    error_message = "the workspace should stop its simulator sessions when it stops"
  }
}

run "rejects_short_unviewed_timeout" {
  command = plan

  variables {
    agent_id                           = "test-agent"
    workdir                            = "/home/coder/app"
    simulators                         = ["ios"]
    simulator_unviewed_timeout_minutes = 1
  }

  expect_failures = [var.simulator_unviewed_timeout_minutes]
}

run "simulators_require_workdir" {
  command = plan

  variables {
    agent_id   = "test-agent"
    simulators = ["ios"]
  }

  expect_failures = [coder_app.simulator]
}

run "rejects_unknown_simulator" {
  command = plan

  variables {
    agent_id   = "test-agent"
    workdir    = "/home/coder/app"
    simulators = ["windows"]
  }

  expect_failures = [var.simulators]
}

run "expo_token_stays_out_of_scripts" {
  command = plan

  variables {
    agent_id   = "test-agent"
    expo_token = "expo-test-token-123"
  }

  assert {
    condition     = coder_env.expo_token[0].name == "EXPO_TOKEN"
    error_message = "expo_token should be exported as EXPO_TOKEN"
  }

  assert {
    condition     = !strcontains(local.install_script, "expo-test-token-123") && !strcontains(local.install_script, base64encode("expo-test-token-123"))
    error_message = "expo_token must not be rendered into the install script"
  }
}

run "custom_icon" {
  command = plan

  variables {
    agent_id = "test-agent"
    icon     = "/icon/apple.svg"
  }

  assert {
    condition     = coder_app.metro.icon == "/icon/apple.svg"
    error_message = "icon should override the default"
  }
}

run "rejects_unknown_connection" {
  command = plan

  variables {
    agent_id         = "test-agent"
    metro_connection = "lan"
  }

  expect_failures = [var.metro_connection]
}

run "rejects_unsafe_skill_names" {
  command = plan

  variables {
    agent_id     = "test-agent"
    agent_skills = ["../etc"]
  }

  expect_failures = [var.agent_skills]
}
