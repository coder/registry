#!/usr/bin/env sh

# ensure_node <version> <install_root>
#
# Makes Node.js <version> (e.g. 22.11.0) available under install_root without
# touching any system installation, and prints its bin directory so the
# caller can add it to PATH:
#
#   node_bin=$(ensure_node 22.11.0 "$HOME/.coder-modules/coder/example/node") || exit 1
#   PATH="$node_bin:$PATH"
#
# Downloads the official linux or darwin tarball for the current architecture,
# verifies it against the published SHASUMS256.txt, and reuses an existing
# copy on later runs. Uses $NODE_DIST_URL as the mirror when set, otherwise
# https://nodejs.org/dist.
ensure_node() (
  if [ "$#" -ne 2 ] || [ -z "$1" ] || [ -z "$2" ]; then
    log_error "usage: ensure_node <version> <install_root>"
    return 2
  fi
  version="${1#v}"
  root="$2"
  os=$(detect_os) || return 1
  case "$os" in
    linux | darwin) ;;
    *)
      log_error "ensure_node supports linux and darwin, not $os"
      return 1
      ;;
  esac
  arch=$(detect_arch node) || return 1
  name="node-v$version-$os-$arch"

  if [ -x "$root/$name/bin/node" ]; then
    printf '%s\n' "$root/$name/bin"
    return 0
  fi
  if ! command_exists tar; then
    log_error "ensure_node requires tar"
    return 1
  fi

  base="${NODE_DIST_URL:-https://nodejs.org/dist}/v$version"
  tmp=$(mktemp -d) || return 1
  trap 'rm -rf "$tmp"' EXIT

  if ! download "$base/$name.tar.gz" "$tmp/$name.tar.gz"; then
    log_error "could not download $base/$name.tar.gz"
    return 1
  fi
  if ! download "$base/SHASUMS256.txt" "$tmp/SHASUMS256.txt"; then
    log_error "could not download $base/SHASUMS256.txt"
    return 1
  fi
  expected=$(awk -v archive="$name.tar.gz" '$2 == archive { print $1 }' "$tmp/SHASUMS256.txt")
  if [ -z "$expected" ]; then
    log_error "no checksum published for $name.tar.gz"
    return 1
  fi
  verify_sha256 "$tmp/$name.tar.gz" "$expected" || return 1
  tar -xzf "$tmp/$name.tar.gz" -C "$tmp" || return 1

  mkdir -p "$root"
  rm -rf "${root:?}/$name"
  mv "$tmp/$name" "$root/$name"
  printf '%s\n' "$root/$name/bin"
)
