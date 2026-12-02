#!/usr/bin/env sh

# detect_arch [go|node|uname]
#
# Prints the CPU architecture in the naming style used by release assets:
#   go     amd64 | arm64     (default; Go, HashiCorp, most GitHub releases)
#   node   x64 | arm64       (Node.js, VS Code)
#   uname  x86_64 | aarch64
# Accepts both Linux (aarch64) and macOS (arm64) names for 64-bit ARM. Returns
# 1 for an unsupported architecture and 2 for an unknown style.
detect_arch() (
  style="${1:-go}"
  machine=$(uname -m)
  case "$machine" in
    x86_64 | amd64)
      go=amd64
      node=x64
      raw=x86_64
      ;;
    aarch64 | arm64)
      go=arm64
      node=arm64
      raw=aarch64
      ;;
    *)
      log_error "unsupported architecture: $machine"
      return 1
      ;;
  esac
  case "$style" in
    go) printf '%s\n' "$go" ;;
    node) printf '%s\n' "$node" ;;
    uname) printf '%s\n' "$raw" ;;
    *)
      log_error "detect_arch: unknown style '$style' (expected go, node or uname)"
      return 2
      ;;
  esac
)

# detect_os
#
# Prints linux, darwin or windows (Git Bash, MSYS2, Cygwin). Returns 1 for any
# other operating system.
detect_os() (
  kernel=$(uname -s)
  case "$kernel" in
    Linux) echo linux ;;
    Darwin) echo darwin ;;
    MINGW* | MSYS* | CYGWIN*) echo windows ;;
    *)
      log_error "unsupported operating system: $kernel"
      return 1
      ;;
  esac
)

# is_alpine
#
# Returns 0 when running on Alpine Linux.
is_alpine() {
  [ -f /etc/alpine-release ] || grep -qs '^ID=alpine' /etc/os-release
}

# detect_pkg_manager
#
# Prints the first available system package manager out of apt-get, dnf, yum,
# zypper, apk, pacman and brew. Returns 1 when none is found.
detect_pkg_manager() (
  for manager in apt-get dnf yum zypper apk pacman brew; do
    if command_exists "$manager"; then
      printf '%s\n' "$manager"
      return 0
    fi
  done
  return 1
)

# pkg_install <package...>
#
# Installs packages non-interactively with the detected package manager,
# using as_root for everything except Homebrew. A failed apt-get update is
# ignored so a stale mirror does not block the install. Package names are
# passed through unchanged, so callers must handle names that differ between
# distributions.
pkg_install() (
  if [ "$#" -eq 0 ]; then
    log_error "usage: pkg_install <package...>"
    return 2
  fi
  if ! manager=$(detect_pkg_manager); then
    log_error "no supported package manager found to install: $*"
    return 1
  fi
  case "$manager" in
    apt-get)
      as_root apt-get update -qq || log_warn "apt-get update failed, continuing with existing package lists"
      as_root env DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "$@"
      ;;
    dnf) as_root dnf install -y -q "$@" ;;
    yum) as_root yum install -y -q "$@" ;;
    zypper) as_root zypper --non-interactive install "$@" ;;
    apk) as_root apk add --no-cache "$@" ;;
    pacman) as_root pacman -Sy --noconfirm "$@" ;;
    brew) brew install "$@" ;;
  esac
)
