---
display_name: Shell Utils
description: Building block that provides reusable POSIX shell functions to module scripts
icon: ../../../../.icons/coder.svg
verified: false
tags: [internal, library]
---

# Shell Utils

> [!CAUTION]
> We do not recommend using this module directly. It is intended primarily for internal use by Coder modules that need shared shell helpers.

The Shell Utils module exposes a library of POSIX `sh` functions as a Terraform output so that modules can share common script logic instead of copying it. It creates no resources; pass `library` into your module's script and load it with `eval`.

```tf
module "shell_utils" {
  source  = "registry.coder.com/coder/shell-utils/coder"
  version = "1.0.0"
}
```

## Loading the library

Base64-encode the library when rendering your script so its contents are not affected by quoting or `templatefile` interpolation:

```tf
resource "coder_script" "example" {
  agent_id     = var.agent_id
  display_name = "Example"
  run_on_start = true
  script = templatefile("${path.module}/run.sh", {
    SHELL_UTILS_B64 = base64encode(module.shell_utils.library)
  })
}
```

```sh
#!/usr/bin/env sh
eval "$(echo -n '${SHELL_UTILS_B64}' | base64 -d)"

arch=$(detect_arch) || exit 1
retry_with_backoff -n 3 -- download "https://example.com/tool-linux-$arch" /tmp/tool
```

The functions are written for POSIX `sh` and are tested in `sh` (dash), BusyBox `sh`, `bash`, and `bash` with `set -euo pipefail`. Functions that only compute a value print it to stdout and report errors on stderr, so they are safe to call inside `$(...)`. Most run in a subshell and cannot change the caller's variables or working directory. Defining a function with the same name after loading the library replaces the library's version, including for library functions that call it.

## Functions

### Core

- `command_exists <command>`: returns 0 when the command is available, otherwise 1.
- `log_info <message...>`: prints to stdout. `log_warn` and `log_error` print `WARNING:` and `ERROR:` prefixed messages to stderr.
- `die <message...>`: prints an error and exits the script with status 1.
- `has_root_access`: returns 0 when running as root or when passwordless sudo is available.
- `as_root <command> [args...]`: runs the command as root, directly or with `sudo -n`, and fails without running it when neither is possible.

### Platform

- `detect_arch [go|node|uname]`: prints `amd64`/`arm64` (default), `x64`/`arm64` (Node.js and VS Code assets) or `x86_64`/`aarch64`. Accepts the macOS `arm64` name as well as Linux `aarch64`.
- `detect_os`: prints `linux`, `darwin` or `windows`.
- `is_alpine`: returns 0 on Alpine Linux.
- `detect_pkg_manager`: prints the first of `apt-get`, `dnf`, `yum`, `zypper`, `apk`, `pacman` and `brew` that is available.
- `pkg_install <package...>`: installs packages non-interactively with the detected package manager, using `as_root`. A failed `apt-get update` is only a warning.

### Downloads

- `download <url> [dest]`: downloads with curl, wget or BusyBox wget, to stdout or atomically to `dest`. HTTP errors fail the download and never leave a partial file.
- `verify_sha256 <file> <expected_sha256>`: checks a file's digest with `sha256sum` or `shasum`.
- `github_latest_release <owner/repo> [--strip-v]`: prints the latest release tag. Honors `GITHUB_API_URL`.
- `run_remote_installer [-i interpreter] <url> [args...]`: downloads an installer script to a temporary file, checks its syntax, and runs it with stdin closed. Prefix the call with variables to pass them to the installer, e.g. `VERSION=1.2.3 run_remote_installer -i bash https://example.com/install.sh`.

### Paths

- `expand_home <path>`: expands a leading `~`, `$HOME` or `${HOME}` that reached the script unexpanded.
- `link_to_script_bin <name> <target>`: symlinks a binary into `$CODER_SCRIPT_BIN_DIR` so later scripts find it on `PATH`. Replaces stale symlinks but never regular files.
- `add_path_to_shell_profiles <dir> [--prepend]`: adds a directory to `PATH` in the existing bash, zsh, POSIX and fish profiles, once.

### Waiting

- `wait_for <timeout_seconds> <interval_seconds> [--] <command> [args...]`: runs the command until it succeeds or the timeout passes.
- `wait_for_file <path> <timeout_seconds>`: waits for a file to exist.
- `wait_for_http <url> <timeout_seconds> [pid]`: waits for a successful HTTP response, and gives up early when the given process exits.

### JSON

- `strip_jsonc <file>`: prints a JSONC file (comments, trailing commas) as plain JSON for `jq`.
- `json_merge_file <file> <json>`: deep-merges a JSON object into a file, creating it if needed. Uses `jq`, falling back to `python3`.

### VS Code

- `install_vscode_extensions [-d extensions_dir] <cli> <extension...>`: installs extensions with a VS Code-compatible CLI, retrying installs that are rate limited (HTTP 429), and returns 1 if any failed.
- `vscode_recommendations <file>`: prints the recommended extensions from `.vscode/extensions.json` or a `.code-workspace` file. Requires `jq`.

### Node.js

- `ensure_node <version> <install_root>`: installs the official Node.js build for the current OS and architecture under `install_root`, verified against `SHASUMS256.txt`, and prints its `bin` directory. Reuses an existing copy. Honors `NODE_DIST_URL`.

### Retries

- `retry_with_backoff [-n attempts] [-d delay] [-m max_delay] [-r pattern] [--] <command> [args...]`: retries a failing command with exponential backoff (defaults: 3 attempts, 1 second, capped at 60 seconds). With `-r`, only failures whose output matches the case-insensitive extended regular expression are retried.

```sh
# Wait for Docker to become ready.
retry_with_backoff -n 10 -d 2 -- docker ps

# Retry only when the server rate limits the request.
retry_with_backoff -n 5 -d 5 -r '\b429\b|too many requests' -- curl -fsS https://example.com
```
