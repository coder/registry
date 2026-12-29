#!/usr/bin/env sh

# download <url> [dest]
#
# Downloads url with curl, falling back to wget and then busybox wget. Without
# dest, the body is written to stdout. With dest, the file is written to a
# temporary path next to dest and moved into place only on success, so a
# failed download never leaves a partial file behind. HTTP errors fail the
# download. Wrap the call in retry_with_backoff to retry transient failures.
download() (
  if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    log_error "usage: download <url> [dest]"
    return 2
  fi
  url="$1"
  dest="${2:-}"
  target="-"
  if [ -n "$dest" ]; then
    target="$dest.download.$$"
    trap 'rm -f "$target"' EXIT
  fi

  if command_exists curl; then
    curl --fail --silent --show-error --location --output "$target" "$url" || return 1
  elif command_exists wget; then
    wget -q -O "$target" "$url" || return 1
  elif command_exists busybox; then
    busybox wget -q -O "$target" "$url" || return 1
  else
    log_error "download requires curl, wget or busybox"
    return 1
  fi

  if [ -n "$dest" ]; then
    mv -f "$target" "$dest"
  fi
)

# verify_sha256 <file> <expected_sha256>
#
# Returns 0 when file's SHA-256 digest matches expected (case-insensitive),
# 1 on a mismatch and 2 when neither sha256sum nor shasum is available.
verify_sha256() (
  if [ "$#" -ne 2 ]; then
    log_error "usage: verify_sha256 <file> <expected_sha256>"
    return 2
  fi
  file="$1"
  expected=$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')
  if [ ! -f "$file" ]; then
    log_error "verify_sha256: no such file: $file"
    return 1
  fi
  if command_exists sha256sum; then
    actual=$(sha256sum < "$file")
  elif command_exists shasum; then
    actual=$(shasum -a 256 < "$file")
  else
    log_error "verify_sha256 requires sha256sum or shasum"
    return 2
  fi
  actual="${actual%% *}"
  if [ "$actual" != "$expected" ]; then
    log_error "checksum mismatch for $file: expected $expected, got $actual"
    return 1
  fi
)

# github_latest_release <owner/repo> [--strip-v]
#
# Prints the tag of the latest GitHub release, e.g. v1.2.3, or 1.2.3 with
# --strip-v. Uses $GITHUB_API_URL when set (GitHub Enterprise), otherwise
# https://api.github.com. Returns 1 when the release cannot be resolved.
github_latest_release() (
  if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    log_error "usage: github_latest_release <owner/repo> [--strip-v]"
    return 2
  fi
  repo="$1"
  api="${GITHUB_API_URL:-https://api.github.com}"
  if ! response=$(download "$api/repos/$repo/releases/latest"); then
    log_error "could not fetch the latest release of $repo"
    return 1
  fi
  tag=$(
    sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' << EOF
$response
EOF
  )
  tag="${tag%%
*}"
  if [ -z "$tag" ]; then
    log_error "latest release of $repo has no tag_name"
    return 1
  fi
  if [ "${2:-}" = "--strip-v" ]; then
    tag="${tag#v}"
  fi
  printf '%s\n' "$tag"
)

# run_remote_installer [-i interpreter] <url> [installer-args...]
#
# Downloads an installer script to a temporary file, checks its syntax with
# `<interpreter> -n`, then runs it with stdin closed. The interpreter defaults
# to sh. A failed or truncated download is never executed. Pass environment
# variables to the installer as a prefix, e.g.
# `VERSION=1.2.3 run_remote_installer -i bash https://example.com/install.sh`.
run_remote_installer() (
  interpreter="sh"
  if [ "${1:-}" = "-i" ]; then
    if [ "$#" -lt 2 ]; then
      log_error "run_remote_installer: -i requires an interpreter"
      return 2
    fi
    interpreter="$2"
    shift 2
  fi
  if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    log_error "usage: run_remote_installer [-i interpreter] <url> [installer-args...]"
    return 2
  fi
  url="$1"
  shift

  installer=$(mktemp) || return 1
  trap 'rm -f "$installer"' EXIT

  if ! download "$url" "$installer"; then
    log_error "installer could not be downloaded from $url"
    return 1
  fi
  if ! "$interpreter" -n "$installer"; then
    log_error "installer downloaded from $url is not a valid $interpreter script"
    return 1
  fi
  "$interpreter" "$installer" "$@" < /dev/null
)
