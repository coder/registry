#!/usr/bin/env bash

set -euo pipefail

# Auto-detect which shell scripts to validate based on changed files from paths-filter
# Uses paths-filter outputs from GitHub Actions:
#   ALL_CHANGED_FILES - all files changed in the PR (for logging)
#   SHARED_CHANGED - boolean indicating if shared infrastructure changed
#   SHELL_CHANGED_FILES - only .sh files (for processing)
# Validates all shell scripts if shared infrastructure changes
#
# This script validates all shell scripts across the repository

# ShellCheck adds warnings in new releases, so the version is pinned to keep
# the standard the same for every PR. To upgrade, change the version and the
# checksums (GitHub lists each asset's sha256 digest on the release page),
# then fix any new warnings.
SHELLCHECK_VERSION="v0.11.0"
SHELLCHECK_DIR="node_modules/.cache/shellcheck-${SHELLCHECK_VERSION}"
SHELLCHECK="${SHELLCHECK_DIR}/shellcheck"

install_shellcheck() {
  if [[ -x "$SHELLCHECK" ]]; then
    return 0
  fi

  local platform checksum
  platform="$(uname -s | tr '[:upper:]' '[:lower:]').$(uname -m)"
  case "$platform" in
    linux.x86_64) checksum="8c3be12b05d5c177a04c29e3c78ce89ac86f1595681cab149b65b97c4e227198" ;;
    linux.aarch64) checksum="12b331c1d2db6b9eb13cfca64306b1b157a86eb69db83023e261eaa7e7c14588" ;;
    darwin.x86_64) checksum="3c89db4edcab7cf1c27bff178882e0f6f27f7afdf54e859fa041fca10febe4c6" ;;
    darwin.arm64) platform="darwin.aarch64" checksum="56affdd8de5527894dca6dc3d7e0a99a873b0f004d7aabc30ae407d3f48b0a79" ;;
    *)
      echo "No pinned ShellCheck for $platform" >&2
      return 1
      ;;
  esac

  local archive="shellcheck-${SHELLCHECK_VERSION}.${platform}.tar.xz"
  local tmp
  tmp="$(mktemp -d)"
  echo "==> Installing ShellCheck ${SHELLCHECK_VERSION}"
  curl -fsSL -o "$tmp/$archive" "https://github.com/koalaman/shellcheck/releases/download/${SHELLCHECK_VERSION}/${archive}"
  if command -v sha256sum > /dev/null; then
    echo "$checksum  $tmp/$archive" | sha256sum -c - > /dev/null
  else
    echo "$checksum  $tmp/$archive" | shasum -a 256 -c - > /dev/null
  fi
  tar -xJf "$tmp/$archive" -C "$tmp"
  mkdir -p "$SHELLCHECK_DIR"
  mv "$tmp/shellcheck-${SHELLCHECK_VERSION}/shellcheck" "$SHELLCHECK"
  rm -rf "$tmp"
}

validate_shell_script() {
  local file="$1"
  echo "Validating $file"

  # Run shellcheck with warning severity level
  # Using gcc format for better IDE/editor integration
  if ! "$SHELLCHECK" --severity=warning --format=gcc "$file"; then
    return 1
  fi
  return 0
}

main() {
  echo "==> Detecting changed files..."

  if [[ -n "${ALL_CHANGED_FILES:-}" ]]; then
    echo "Changed files in PR:"
    echo "$ALL_CHANGED_FILES" | tr ' ' '\n' | sed 's/^/  - /'
    echo ""
  fi

  # Determine which files to check
  local files_to_check=()

  if [[ "${SHARED_CHANGED:-false}" == "true" ]]; then
    echo "==> Shared infrastructure changed"
    echo "==> Validating all shell scripts for safety"

    # Find all .sh files in the repository, excluding node_modules, .git, and .terraform
    mapfile -t files_to_check < <(find . -type f -name "*.sh" ! -path "*/node_modules/*" ! -path "*/.git/*" ! -path "*/.terraform/*" | sort)
  elif [[ -z "${SHELL_CHANGED_FILES:-}" ]]; then
    echo "✓ No shell script files changed, skipping validation"
    exit 0
  else
    # Process only changed shell scripts
    CHANGED_FILES=$(echo "$SHELL_CHANGED_FILES" | tr ' ' '\n')

    while IFS= read -r file; do
      if [[ -f "$file" && "$file" == *.sh ]]; then
        files_to_check+=("$file")
      fi
    done <<< "$CHANGED_FILES"
  fi

  if [[ ${#files_to_check[@]} -eq 0 ]]; then
    echo "✓ No shell scripts to validate"
    exit 0
  fi

  install_shellcheck
  echo "==> Validating ${#files_to_check[@]} shell script(s) with ShellCheck ${SHELLCHECK_VERSION}:"
  for file in "${files_to_check[@]}"; do
    echo "  - $file"
  done
  echo ""

  # Validate each file
  local status=0
  local failed_files=()

  for file in "${files_to_check[@]}"; do
    if ! validate_shell_script "$file"; then
      status=1
      failed_files+=("$file")
    fi
  done

  # Report results
  if [[ $status -eq 0 ]]; then
    echo ""
    echo "✓ All shell scripts passed validation"
  else
    echo ""
    echo "❌ ShellCheck validation failed for ${#failed_files[@]} file(s):"
    for file in "${failed_files[@]}"; do
      echo "  - $file"
    done
  fi

  exit $status
}

main
