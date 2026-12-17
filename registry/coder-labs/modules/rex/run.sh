#!/usr/bin/env bash

set -euo pipefail

VERSION="${VERSION}"
CHANNEL="${CHANNEL}"
PINNED_CHANNEL="${PINNED_CHANNEL}"
PINNED_COMMIT="${PINNED_COMMIT}"
PINNED_SHA256="${PINNED_SHA256}"
DOWNLOAD_URL="${DOWNLOAD_URL}"
DOWNLOAD_SHA256="${DOWNLOAD_SHA256}"
SETUP_SKILL="${SETUP_SKILL}"
SKILL_AGENTS="${SKILL_AGENTS}"
RESTORE="${RESTORE}"
WORKSPACE_HOST="${WORKSPACE_HOST}"
PAIR_PHONE="${PAIR_PHONE}"

RELEASES_URL="https://blob.superlogical.com/api/releases/rex"
DOWNLOADS_URL="https://blob.superlogical.com/download/rex"
INSTALL_DIR="$${HOME}/.local/share/coder-rex"
BIN_DIR="$${HOME}/.local/bin"
REX_BIN="$${BIN_DIR}/rex"

fetch() {
  if command -v curl > /dev/null 2>&1; then
    curl -fsSL "$1" -o "$2"
  elif command -v wget > /dev/null 2>&1; then
    wget -q "$1" -O "$2"
  else
    echo "ERROR: curl or wget is required to install Rex." >&2
    exit 1
  fi
}

sha256() {
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    shasum -a 256 "$1" | cut -d' ' -f1
  fi
}

installed_version() {
  # Debian and Fedora ship an unrelated "rex" (a Perl deployment tool), so check that this is Superlogical Rex.
  "$1" version 2> /dev/null | awk 'NR == 1 && $1 == "rex" { print $2 }' || true
}

case "$(uname -m)" in
  x86_64 | amd64) ARCH="amd64" ;;
  aarch64 | arm64) ARCH="arm64" ;;
  *)
    echo "ERROR: Rex supports x86_64 and arm64, not $(uname -m)." >&2
    exit 1
    ;;
esac
if compgen -G "/lib/ld-musl-*.so.1" > /dev/null; then
  ARCH="$${ARCH}-musl"
fi

for tool in tar gzip; do
  if ! command -v "$${tool}" > /dev/null 2>&1; then
    echo "ERROR: $${tool} is required to install Rex." >&2
    exit 1
  fi
done

URL=""
WANT_SHA256=""
WANT_VERSION=""
if [ -n "$${DOWNLOAD_URL}" ]; then
  URL="$${DOWNLOAD_URL}"
  WANT_SHA256="$${DOWNLOAD_SHA256}"
  if [ "$${VERSION}" != "latest" ]; then
    WANT_VERSION="$${VERSION}"
  fi
elif [ "$${VERSION}" = "latest" ]; then
  RELEASE_JSON="$(mktemp)"
  fetch "$${RELEASES_URL}/$${CHANNEL}" "$${RELEASE_JSON}"
  WANT_VERSION="$(grep -o '"version":"[^"]*"' "$${RELEASE_JSON}" | head -n1 | cut -d'"' -f4)"
  # The release JSON lists one object per artifact. Pick the Linux tarball for this architecture.
  ARTIFACT="$(tr '{' '\n' < "$${RELEASE_JSON}" | grep "\"filename\":\"rex-linux-$${ARCH}.tar.gz\"" | head -n1)"
  rm -f "$${RELEASE_JSON}"
  if [ -z "$${ARTIFACT}" ]; then
    echo "ERROR: no rex-linux-$${ARCH}.tar.gz in the $${CHANNEL} release." >&2
    exit 1
  fi
  URL="$(printf '%s' "$${ARTIFACT}" | grep -o '"downloadUrl":"[^"]*"' | cut -d'"' -f4)"
  WANT_SHA256="$(printf '%s' "$${ARTIFACT}" | grep -o '"sha256":"[^"]*"' | cut -d'"' -f4)"
else
  WANT_VERSION="$${VERSION}"
  URL="$${DOWNLOADS_URL}/$${PINNED_CHANNEL}/$${PINNED_COMMIT}/rex-linux-$${ARCH}.tar.gz"
  for pair in $${PINNED_SHA256}; do
    if [ "$${pair%%=*}" = "$${ARCH}" ]; then
      WANT_SHA256="$${pair#*=}"
    fi
  done
fi

CURRENT=""
if [ -x "$${REX_BIN}" ]; then
  CURRENT="$(installed_version "$${REX_BIN}")"
fi

if [ -n "$${CURRENT}" ] && [ -n "$${WANT_VERSION}" ] && [ "$${CURRENT}" = "$${WANT_VERSION}" ]; then
  echo "Rex $${CURRENT} is already installed at $${REX_BIN}."
else
  echo "Installing Rex $${WANT_VERSION:-from $${URL}} ($${ARCH})..."
  mkdir -p "$${INSTALL_DIR}" "$${BIN_DIR}"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$${TMP}"' EXIT
  fetch "$${URL}" "$${TMP}/rex.tar.gz"
  if [ -n "$${WANT_SHA256}" ]; then
    GOT_SHA256="$(sha256 "$${TMP}/rex.tar.gz")"
    if [ "$${GOT_SHA256}" != "$${WANT_SHA256}" ]; then
      echo "ERROR: checksum mismatch for $${URL}: got $${GOT_SHA256}, want $${WANT_SHA256}." >&2
      exit 1
    fi
    echo "Checksum verified."
  else
    echo "WARNING: no checksum given for $${URL}, so the archive is not verified."
  fi
  tar -xzf "$${TMP}/rex.tar.gz" -C "$${TMP}"
  install -m 0755 "$${TMP}/rex" "$${INSTALL_DIR}/rex"
  ln -sf "$${INSTALL_DIR}/rex" "$${REX_BIN}"
fi

# CODER_SCRIPT_BIN_DIR is on the PATH of every Coder SSH session, so `ssh <workspace>.coder rex ...`
# from Rex for Mac finds this rex before any other rex on the system.
if [ -n "$${CODER_SCRIPT_BIN_DIR:-}" ]; then
  ln -sf "$${REX_BIN}" "$${CODER_SCRIPT_BIN_DIR}/rex"
fi
export PATH="$${BIN_DIR}:$${PATH}"

rex version | head -n1

START_ARGS=()
if [ "$${RESTORE}" != "true" ]; then
  START_ARGS+=(--restore=false)
fi
STATE_DIR="$${XDG_STATE_HOME:-$${HOME}/.local/state}/rex"
if [ "$${RESTORE}" = "true" ] && ! rex --autostart=false server status > /dev/null 2>&1 && [ -f "$${STATE_DIR}/machine-owner" ]; then
  # Rex keys saved sessions by /etc/machine-id, which can change when a workspace container is
  # recreated. A workspace's home volume belongs to that workspace, so take the saved sessions back
  # instead of starting empty under machines/<key>.
  rm -f "$${STATE_DIR}/machine-owner"
fi
# Containers have no systemd, and a server that a client starts exits after the last client leaves,
# so start a persistent server here.
rex server start $${START_ARGS[@]+"$${START_ARGS[@]}"}
rex server status

if [ "$${SETUP_SKILL}" = "true" ]; then
  SKILL_ARGS=()
  for agent in $${SKILL_AGENTS}; do
    SKILL_ARGS+=(--agent "$${agent}")
  done
  rex skill setup $${SKILL_ARGS[@]+"$${SKILL_ARGS[@]}"} || echo "WARNING: rex skill setup failed. Run it again by hand with: rex skill setup"
fi

echo "Rex server is running. In Rex for Mac, add the remote host ssh://$${WORKSPACE_HOST} (after coder config-ssh)."
if [ "$${PAIR_PHONE}" = "true" ]; then
  echo "To use Rex on iPhone or iPad, open the Pair phone app in this workspace and scan its code."
fi
