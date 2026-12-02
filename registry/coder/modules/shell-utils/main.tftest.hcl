run "library_defines_every_function" {
  command = plan

  assert {
    condition = alltrue([
      for name in [
        "command_exists", "log_info", "log_warn", "log_error", "die", "has_root_access", "as_root",
        "detect_arch", "detect_os", "is_alpine", "detect_pkg_manager", "pkg_install",
        "download", "verify_sha256", "github_latest_release", "run_remote_installer",
        "expand_home", "link_to_script_bin", "add_path_to_shell_profiles",
        "wait_for", "wait_for_file", "wait_for_http",
        "strip_jsonc", "json_merge_file",
        "install_vscode_extensions", "vscode_recommendations",
        "ensure_node", "retry_with_backoff",
      ] : can(regex("(?m)^${name}\\(\\) [({]$", output.library))
    ])
    error_message = "library should define every documented function"
  }

  assert {
    condition     = !strcontains(output.library, "$$${")
    error_message = "library is loaded verbatim, so it must not use Terraform's double-dollar escape"
  }
}
