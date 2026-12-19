mock_provider "coder" {}

variables {
  agent_id = "test-agent-id"
}

run "defaults_are_canonical" {
  command = plan

  assert {
    condition     = output.paymos_cli_version == "v1.0.0"
    error_message = "paymos_cli_version output should default to v1.0.0"
  }

  assert {
    condition     = output.executable_path == "$HOME/.local/bin/paymos"
    error_message = "executable_path output should default to $HOME/.local/bin/paymos"
  }

  assert {
    condition     = output.base_url == "https://api.paymos.io"
    error_message = "base_url output should default to https://api.paymos.io"
  }

  assert {
    condition     = output.scripts == ["paymos-labs-paymos-cli-install"]
    error_message = "scripts output should expose the fail-closed sync name"
  }

  assert {
    condition     = resource.coder_script.paymos_cli.display_name == "Paymos CLI"
    error_message = "coder_script display_name should be 'Paymos CLI'"
  }

  assert {
    condition     = resource.coder_script.paymos_cli.icon == "/icon/terminal.svg"
    error_message = "coder_script icon should default to built-in /icon/terminal.svg"
  }

  assert {
    condition     = resource.coder_script.paymos_cli.run_on_start == true
    error_message = "coder_script should run on start"
  }

  assert {
    condition     = resource.coder_script.paymos_cli.start_blocks_login == false
    error_message = "start_blocks_login should default to false"
  }

  assert {
    condition     = length(resource.coder_env.paymos_base_url) == 1
    error_message = "PAYMOS_BASE_URL coder_env should be created by default"
  }

  assert {
    condition     = resource.coder_env.paymos_base_url[0].name == "PAYMOS_BASE_URL"
    error_message = "coder_env name should be PAYMOS_BASE_URL"
  }

  assert {
    condition     = resource.coder_env.paymos_base_url[0].value == "https://api.paymos.io"
    error_message = "PAYMOS_BASE_URL should default to https://api.paymos.io"
  }

  assert {
    condition     = can(regex("VERSION_RAW='1\\.0\\.0'", resource.coder_script.paymos_cli.script))
    error_message = "rendered script should pin VERSION_RAW='1.0.0'"
  }

  assert {
    condition     = can(regex("VERSION_TAG='v1\\.0\\.0'", resource.coder_script.paymos_cli.script))
    error_message = "rendered script should pin VERSION_TAG='v1.0.0'"
  }

  assert {
    condition     = can(regex("PINNED_SHA256_LINUX_AMD64='1884d2839e55fa5ca98319ebc7335200bb54670014ac850d32a086328f92323e'", resource.coder_script.paymos_cli.script))
    error_message = "rendered script should embed verified v1.0.0 linux_amd64 SHA-256 digest"
  }

  assert {
    condition     = can(regex("PINNED_SHA256_LINUX_ARM64='b4f6819ef548f2664a3a5b6a626920ab4fa223be0cb3afdc5fb63a039c22594f'", resource.coder_script.paymos_cli.script))
    error_message = "rendered script should embed verified v1.0.0 linux_arm64 SHA-256 digest"
  }

  assert {
    condition     = can(regex("^#!/usr/bin/env sh\\n", resource.coder_script.paymos_cli.script))
    error_message = "rendered script should start with POSIX #!/usr/bin/env sh shebang"
  }

  assert {
    condition     = !can(regex("\\bsudo\\b", resource.coder_script.paymos_cli.script))
    error_message = "installer script must never invoke sudo"
  }
}

run "version_with_v_prefix_normalized" {
  command = plan

  variables {
    paymos_cli_version = "v1.0.0"
  }

  assert {
    condition     = output.paymos_cli_version == "v1.0.0"
    error_message = "v1.0.0 should remain v1.0.0"
  }

  assert {
    condition     = can(regex("VERSION_RAW='1\\.0\\.0'", resource.coder_script.paymos_cli.script))
    error_message = "v1.0.0 should strip v into VERSION_RAW"
  }

  assert {
    condition     = can(regex("PINNED_SHA256_LINUX_AMD64='1884d2839e55fa5ca98319ebc7335200bb54670014ac850d32a086328f92323e'", resource.coder_script.paymos_cli.script))
    error_message = "v1.0.0 should still resolve built-in v1.0.0 pinned digest"
  }
}

run "disable_base_url_env" {
  command = plan

  variables {
    configure_base_url_env = false
  }

  assert {
    condition     = length(resource.coder_env.paymos_base_url) == 0
    error_message = "PAYMOS_BASE_URL coder_env should not be created when configure_base_url_env is false"
  }
}

run "custom_mirror_and_sha256_overrides" {
  command = plan

  variables {
    paymos_cli_version = "1.2.3"
    download_base_url  = "https://artifacts.internal.example.com/paymos/releases/"
    sha256_linux_amd64 = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    sha256_linux_arm64 = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
    install_dir        = "/opt/paymos/bin/"
    base_url           = "https://api.paymos.io/"
  }

  assert {
    condition     = output.paymos_cli_version == "v1.2.3"
    error_message = "custom version should normalize to v1.2.3"
  }

  assert {
    condition     = output.executable_path == "/opt/paymos/bin/paymos"
    error_message = "trailing slash should be trimmed from install_dir"
  }

  assert {
    condition     = output.base_url == "https://api.paymos.io"
    error_message = "trailing slash should be trimmed from base_url"
  }

  assert {
    condition     = can(regex("DOWNLOAD_BASE_URL='https://artifacts\\.internal\\.example\\.com/paymos/releases'", resource.coder_script.paymos_cli.script))
    error_message = "trailing slash should be trimmed from download_base_url"
  }

  assert {
    condition     = can(regex("PINNED_SHA256_LINUX_AMD64='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'", resource.coder_script.paymos_cli.script))
    error_message = "custom amd64 digest override should be passed to installer"
  }

  assert {
    condition     = can(regex("PINNED_SHA256_LINUX_ARM64='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb'", resource.coder_script.paymos_cli.script))
    error_message = "custom arm64 digest override should be passed to installer"
  }
}

run "bring_your_own_binary_mode" {
  command = plan

  variables {
    install_paymos = false
    paymos_bin     = "/opt/paymos/bin/paymos"
  }

  assert {
    condition     = output.executable_path == "/opt/paymos/bin/paymos"
    error_message = "executable_path should return paymos_bin when install_paymos is false"
  }

  assert {
    condition     = can(regex("INSTALL_PAYMOS='false'", resource.coder_script.paymos_cli.script))
    error_message = "INSTALL_PAYMOS='false' should be rendered into installer"
  }

  assert {
    condition     = can(regex("ARG_PAYMOS_BIN='/opt/paymos/bin/paymos'", resource.coder_script.paymos_cli.script))
    error_message = "ARG_PAYMOS_BIN should be rendered into installer"
  }
}

run "bring_your_own_binary_on_path_mode" {
  command = plan

  variables {
    install_paymos = false
  }

  assert {
    condition     = output.executable_path == "paymos"
    error_message = "executable_path should return 'paymos' when install_paymos is false and paymos_bin is empty"
  }
}

run "rejects_floating_latest_version" {
  command = plan

  variables {
    paymos_cli_version = "latest"
  }

  expect_failures = [var.paymos_cli_version]
}

run "rejects_shell_injection_in_version" {
  command = plan

  variables {
    paymos_cli_version = "1.0.0;id"
  }

  expect_failures = [var.paymos_cli_version]
}

run "rejects_shell_injection_in_install_dir" {
  command = plan

  variables {
    install_dir = "$HOME/.local/bin';id;'"
  }

  expect_failures = [var.install_dir]
}

run "rejects_path_traversal_in_install_dir" {
  command = plan

  variables {
    install_dir = "/usr/local/../bin"
  }

  expect_failures = [var.install_dir]
}

run "rejects_dot_segment_in_install_dir" {
  command = plan

  variables {
    install_dir = "/usr/local/./bin"
  }

  expect_failures = [var.install_dir]
}

run "rejects_relative_install_dir" {
  command = plan

  variables {
    install_dir = "local/bin"
  }

  expect_failures = [var.install_dir]
}

run "rejects_http_base_url" {
  command = plan

  variables {
    base_url = "http://api.paymos.io"
  }

  expect_failures = [var.base_url]
}

run "rejects_userinfo_in_base_url" {
  command = plan

  variables {
    base_url = "https://user:pass@api.paymos.io"
  }

  expect_failures = [var.base_url]
}

run "rejects_double_slash_in_base_url" {
  command = plan

  variables {
    base_url = "https://api.paymos.io//v1"
  }

  expect_failures = [var.base_url]
}

run "rejects_http_download_base_url" {
  command = plan

  variables {
    download_base_url = "http://artifacts.internal.example.com/paymos"
  }

  expect_failures = [var.download_base_url]
}

run "rejects_double_slash_in_download_base_url" {
  command = plan

  variables {
    download_base_url = "https://artifacts.internal.example.com//paymos"
  }

  expect_failures = [var.download_base_url]
}

run "rejects_invalid_https_icon_hostname" {
  command = plan

  variables {
    icon = "https://bad host/icon.svg"
  }

  expect_failures = [var.icon]
}

run "rejects_invalid_sha256_amd64" {
  command = plan

  variables {
    sha256_linux_amd64 = "not-a-valid-sha256"
  }

  expect_failures = [var.sha256_linux_amd64]
}

run "rejects_uppercase_sha256_arm64" {
  command = plan

  variables {
    sha256_linux_arm64 = "B4F6819EF548F2664A3A5B6A626920AB4FA223BE0CB3AFDC5FB63A039C22594F"
  }

  expect_failures = [var.sha256_linux_arm64]
}

run "rejects_unsafe_paymos_bin" {
  command = plan

  variables {
    install_paymos = false
    paymos_bin     = "/opt/paymos/$(id)/paymos"
  }

  expect_failures = [var.paymos_bin]
}

run "rejects_dot_segment_in_paymos_bin" {
  command = plan

  variables {
    install_paymos = false
    paymos_bin     = "/opt/paymos/./paymos"
  }

  expect_failures = [var.paymos_bin]
}

run "rejects_empty_agent_id" {
  command = plan

  variables {
    agent_id = "   "
  }

  expect_failures = [var.agent_id]
}

run "apply_produces_clean_state_without_secrets" {
  command = apply

  assert {
    condition     = output.paymos_cli_version == "v1.0.0"
    error_message = "apply output paymos_cli_version should be v1.0.0"
  }

  assert {
    condition     = !can(regex("(?i)(PAYMOS_API_KEY|PAYMOS_API_SECRET|PAYMOS_WEBHOOK_SECRET|pk_live_|sk_live_|whsec_)", resource.coder_script.paymos_cli.script))
    error_message = "rendered install script must never contain Paymos credential material"
  }
}
