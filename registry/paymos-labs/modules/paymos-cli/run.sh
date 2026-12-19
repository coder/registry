#!/usr/bin/env sh
set -eu

VERSION_RAW='${VERSION_RAW}'
VERSION_TAG='${VERSION_TAG}'
ARG_INSTALL_DIR='${INSTALL_DIR}'
DOWNLOAD_BASE_URL='${DOWNLOAD_BASE_URL}'
INSTALL_PAYMOS='${INSTALL_PAYMOS}'
ARG_PAYMOS_BIN='${PAYMOS_BIN}'
PINNED_SHA256_LINUX_AMD64='${PINNED_SHA256_LINUX_AMD64}'
PINNED_SHA256_LINUX_ARM64='${PINNED_SHA256_LINUX_ARM64}'
CONFIGURE_SHELL_PATH='${CONFIGURE_SHELL_PATH}'
SYNC_NAME='${SYNC_NAME}'

if [ -z "$${HOME:-}" ] || [ ! -d "$HOME" ]; then
  printf 'paymos-cli: ERROR: HOME directory is unset or does not exist\n' >&2
  exit 1
fi

MODULE_DIR="$HOME/.coder-modules/paymos-labs/paymos-cli"
LOG_DIR="$MODULE_DIR/logs"
LOG_FILE="$LOG_DIR/install.log"
RELEASES_DIR="$MODULE_DIR/releases"
RELEASE_DIR="$RELEASES_DIR/paymos-cli-$VERSION_RAW"
TMP_DIR=""
STAGE_DIR=""
TMP_LINK=""

mkdir -p "$LOG_DIR" "$RELEASES_DIR"

say() {
  printf 'paymos-cli: %s\n' "$1"
  printf 'paymos-cli: %s\n' "$1" >> "$LOG_FILE"
}

die() {
  printf 'paymos-cli: ERROR: %s\n' "$1" >&2
  printf 'paymos-cli: ERROR: %s\n' "$1" >> "$LOG_FILE"
  exit 1
}

cleanup() {
  _rc=$?
  if [ -n "$TMP_LINK" ] && [ -L "$TMP_LINK" ]; then
    rm -f "$TMP_LINK"
  fi
  if [ -n "$STAGE_DIR" ] && [ -d "$STAGE_DIR" ]; then
    rm -rf "$STAGE_DIR"
  fi
  if [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ]; then
    rm -rf "$TMP_DIR"
  fi
  if [ "$_rc" -ne 0 ]; then
    printf 'paymos-cli: sync_complete_skipped_after_failure (exit=%s)\n' "$_rc" >&2
    printf 'paymos-cli: sync_complete_skipped_after_failure (exit=%s)\n' "$_rc" >> "$LOG_FILE"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

expand_home() {
  _raw="$1"
  case "$_raw" in
    \~)
      printf '%s\n' "$HOME"
      ;;
    \~/*)
      printf '%s/%s\n' "$HOME" "$${_raw#??}"
      ;;
    '$HOME')
      printf '%s\n' "$HOME"
      ;;
    '$HOME/'*)
      printf '%s/%s\n' "$HOME" "$${_raw#\$HOME/}"
      ;;
    *)
      printf '%s\n' "$_raw"
      ;;
  esac
}

portable_path_expr() {
  _raw="$1"
  case "$_raw" in
    \~)
      printf '$HOME\n'
      ;;
    \~/*)
      printf '$HOME/%s\n' "$${_raw#??}"
      ;;
    '$HOME')
      printf '$HOME\n'
      ;;
    '$HOME/'*)
      printf '%s\n' "$_raw"
      ;;
    *)
      printf '%s\n' "$_raw"
      ;;
  esac
}

fetch_to_file() {
  _url="$1"
  _dest="$2"
  case "$_url" in
    https://*) ;;
    *) die "refusing non-HTTPS download URL: $_url" ;;
  esac

  if command -v curl > /dev/null 2>&1; then
    curl --fail --silent --show-error --location \
      --proto '=https' --proto-redir '=https' --tlsv1.2 \
      --retry 2 --connect-timeout 10 --max-time 120 \
      -o "$_dest" -- "$_url"
  elif command -v wget > /dev/null 2>&1; then
    if wget --help 2>&1 | grep -q -- '--https-only'; then
      wget -q --https-only --secure-protocol=TLSv1_2 --timeout=30 --tries=2 -O "$_dest" -- "$_url"
    else
      wget -q -T 30 -O "$_dest" "$_url"
    fi
  else
    die "neither curl nor wget is installed"
  fi
}

sha256_file() {
  _target="$1"
  if command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$_target" | awk '{ print $1 }'
  elif command -v shasum > /dev/null 2>&1; then
    shasum -a 256 "$_target" | awk '{ print $1 }'
  else
    die "neither sha256sum nor shasum is installed (checksum verification is required)"
  fi
}

version_matches() {
  _bin="$1"
  [ -f "$_bin" ] && [ -x "$_bin" ] || return 1
  if ! _out="$("$_bin" --version 2> /dev/null)"; then
    return 1
  fi
  [ "$_out" = "paymos $VERSION_RAW" ] || [ "$_out" = "paymos v$VERSION_RAW" ]
}

cached_release_valid() {
  _expected_artifact_sha="$1"
  [ -f "$RELEASE_DIR/paymos" ] && [ -x "$RELEASE_DIR/paymos" ] || return 1
  [ -f "$RELEASE_DIR/.artifact-sha256" ] && [ -f "$RELEASE_DIR/.binary-sha256" ] || return 1
  _cached_artifact_sha="$(cat "$RELEASE_DIR/.artifact-sha256")"
  [ "$_cached_artifact_sha" = "$_expected_artifact_sha" ] || return 1
  _cached_bin_sha="$(cat "$RELEASE_DIR/.binary-sha256")"
  _actual_bin_sha="$(sha256_file "$RELEASE_DIR/paymos")"
  [ "$_actual_bin_sha" = "$_cached_bin_sha" ] || return 1
  version_matches "$RELEASE_DIR/paymos"
}

add_path_to_profile() {
  _profile="$1"
  _path_expr="$2"
  _export_line="export PATH=\"$_path_expr:\$PATH\""
  _parent_dir="$(dirname "$_profile")"

  if [ -e "$_profile" ] || [ -L "$_profile" ]; then
    if [ ! -w "$_profile" ]; then
      say "skipping read-only shell profile: $_profile"
      return 0
    fi
  elif [ ! -w "$_parent_dir" ]; then
    say "skipping unwritable shell profile directory: $_parent_dir"
    return 0
  else
    if ! touch "$_profile" 2> /dev/null; then
      say "skipping unwritable shell profile: $_profile"
      return 0
    fi
  fi

  if ! grep -qFx -- "$_export_line" "$_profile"; then
    printf '\n# paymos-labs/paymos-cli\n%s\n' "$_export_line" >> "$_profile"
  fi
}

configure_shell_profiles() {
  _path_expr="$1"
  add_path_to_profile "$HOME/.profile" "$_path_expr"
  for _rc_file in \
    "$HOME/.bash_profile" \
    "$HOME/.bashrc" \
    "$HOME/.zprofile" \
    "$HOME/.zshrc"; do
    if [ -f "$_rc_file" ] || [ -L "$_rc_file" ]; then
      add_path_to_profile "$_rc_file" "$_path_expr"
    fi
  done

  _fish_cfg="$HOME/.config/fish/config.fish"
  if [ -f "$_fish_cfg" ] || [ -L "$_fish_cfg" ]; then
    if [ ! -w "$_fish_cfg" ]; then
      say "skipping read-only shell profile: $_fish_cfg"
    else
      _fish_line="fish_add_path \"$_path_expr\""
      if ! grep -qFx -- "$_fish_line" "$_fish_cfg"; then
        printf '\n# paymos-labs/paymos-cli\n%s\n' "$_fish_line" >> "$_fish_cfg"
      fi
    fi
  fi
}

if command -v coder > /dev/null 2>&1; then
  coder exp sync start "$SYNC_NAME" || true
fi

if [ "$INSTALL_PAYMOS" != "true" ]; then
  say "install_paymos=false; skipping download (bring-your-own binary mode)"
  if [ -n "$ARG_PAYMOS_BIN" ]; then
    RESOLVED_BIN="$(expand_home "$ARG_PAYMOS_BIN")"
    [ -f "$RESOLVED_BIN" ] && [ -x "$RESOLVED_BIN" ] || die "paymos_bin is missing or not an executable file: $RESOLVED_BIN"
    if ! BYO_VERSION="$("$RESOLVED_BIN" --version 2> /dev/null)"; then
      die "paymos_bin failed to execute '--version': $RESOLVED_BIN"
    fi
    case "$BYO_VERSION" in
      paymos\ *) ;;
      *) die "unexpected output from paymos_bin '--version': $BYO_VERSION" ;;
    esac
    if [ "$CONFIGURE_SHELL_PATH" = "true" ]; then
      _raw_byo_dir="$(dirname "$ARG_PAYMOS_BIN")"
      _byo_expr="$(portable_path_expr "$_raw_byo_dir")"
      configure_shell_profiles "$_byo_expr"
    fi
    say "using pre-installed binary $RESOLVED_BIN ($BYO_VERSION)"
  else
    INSTALL_DIR="$(expand_home "$ARG_INSTALL_DIR")"
    PATH="$INSTALL_DIR:$PATH"
    export PATH
    if ! RESOLVED_BIN="$(command -v paymos 2> /dev/null)"; then
      die "install_paymos=false but 'paymos' is not on PATH (bake paymos into the image or set paymos_bin)"
    fi
    [ -f "$RESOLVED_BIN" ] && [ -x "$RESOLVED_BIN" ] || die "pre-installed paymos is not an executable file: $RESOLVED_BIN"
    if ! BYO_VERSION="$("$RESOLVED_BIN" --version 2> /dev/null)"; then
      die "pre-installed paymos failed to execute '--version': $RESOLVED_BIN"
    fi
    case "$BYO_VERSION" in
      paymos\ *) ;;
      *) die "unexpected output from paymos '--version': $BYO_VERSION" ;;
    esac
    if [ "$CONFIGURE_SHELL_PATH" = "true" ] && [ "$RESOLVED_BIN" = "$INSTALL_DIR/paymos" ]; then
      PATH_EXPR="$(portable_path_expr "$ARG_INSTALL_DIR")"
      configure_shell_profiles "$PATH_EXPR"
    fi
    say "using pre-installed binary $RESOLVED_BIN ($BYO_VERSION)"
  fi

  if command -v coder > /dev/null 2>&1; then
    coder exp sync complete "$SYNC_NAME" || true
  fi
  exit 0
fi

OS_NAME="$(uname -s)"
case "$OS_NAME" in
  Linux) OS="linux" ;;
  *) die "Linux workspaces are required (detected: $OS_NAME)" ;;
esac

MACHINE_ARCH="$(uname -m)"
case "$MACHINE_ARCH" in
  x86_64 | amd64)
    ARCH="amd64"
    PINNED_SHA="$PINNED_SHA256_LINUX_AMD64"
    ;;
  aarch64 | arm64)
    ARCH="arm64"
    PINNED_SHA="$PINNED_SHA256_LINUX_ARM64"
    ;;
  *)
    die "unsupported workspace architecture: $MACHINE_ARCH (supported: amd64, arm64)"
    ;;
esac

[ -n "$PINNED_SHA" ] || die "no pinned SHA-256 digest configured for $VERSION_TAG ($OS/$ARCH); set sha256_linux_$ARCH"

for _cmd in tar awk mktemp; do
  command -v "$_cmd" > /dev/null 2>&1 || die "required command not found: $_cmd"
done

if ! command -v sha256sum > /dev/null 2>&1 && ! command -v shasum > /dev/null 2>&1; then
  die "neither sha256sum nor shasum is installed (checksum verification is required)"
fi

INSTALL_DIR="$(expand_home "$ARG_INSTALL_DIR")"
PAYMOS_BIN_LINK="$INSTALL_DIR/paymos"
ASSET="paymos-cli_$${VERSION_RAW}_$${OS}_$${ARCH}.tar.gz"
RELEASE_BASE_URL="$DOWNLOAD_BASE_URL/$VERSION_TAG"
SUMS_URL="$RELEASE_BASE_URL/SHA256SUMS.txt"
ASSET_URL="$RELEASE_BASE_URL/$ASSET"

mkdir -p "$INSTALL_DIR" || die "cannot create install directory: $INSTALL_DIR"
[ -w "$INSTALL_DIR" ] || die "install directory is not writable by current user: $INSTALL_DIR"
[ ! -d "$PAYMOS_BIN_LINK" ] || [ -L "$PAYMOS_BIN_LINK" ] || die "cannot install symlink: $PAYMOS_BIN_LINK is an existing directory"

say "resolving paymos-cli $VERSION_TAG ($OS/$ARCH)"

SKIP_DOWNLOAD=0
if cached_release_valid "$PINNED_SHA"; then
  say "already installed from verified cache (artifact=$ASSET digest=$PINNED_SHA)"
  SKIP_DOWNLOAD=1
elif [ -e "$RELEASE_DIR" ]; then
  say "cached install invalid or damaged; reinstalling"
fi

if [ "$SKIP_DOWNLOAD" -eq 0 ]; then
  TMP_DIR="$(mktemp -d)"

  say "fetching SHA256SUMS.txt from $SUMS_URL"
  fetch_to_file "$SUMS_URL" "$TMP_DIR/SHA256SUMS.txt"

  SUMS_SHA="$(awk -v asset="$ASSET" '{ sub(/\r$/, ""); name=$2; sub(/^\*/, "", name); if (name == asset) { print $1; exit } }' "$TMP_DIR/SHA256SUMS.txt")"
  case "$SUMS_SHA" in
    "" | *[!0-9a-f]*)
      die "SHA256SUMS.txt does not contain a valid SHA-256 entry for $ASSET"
      ;;
  esac
  SUMS_LEN="$${#SUMS_SHA}"
  if [ "$SUMS_LEN" != "64" ]; then
    die "SHA256SUMS.txt digest length invalid for $ASSET"
  fi

  if [ "$SUMS_SHA" != "$PINNED_SHA" ]; then
    die "SHA256SUMS.txt digest ($SUMS_SHA) does not match pinned digest ($PINNED_SHA) for $ASSET"
  fi
  EXPECTED_SHA="$PINNED_SHA"

  say "downloading $ASSET from $ASSET_URL"
  fetch_to_file "$ASSET_URL" "$TMP_DIR/$ASSET"

  ACTUAL_SHA="$(sha256_file "$TMP_DIR/$ASSET")"
  if [ "$ACTUAL_SHA" != "$EXPECTED_SHA" ]; then
    die "SHA-256 checksum mismatch for $ASSET: expected $EXPECTED_SHA, got $ACTUAL_SHA"
  fi
  say "verified SHA-256 ($ACTUAL_SHA)"

  TAR_LIST="$(tar -tzf "$TMP_DIR/$ASSET")"
  _has_paymos=0
  _paymos_entry=""
  while IFS= read -r _entry; do
    case "$_entry" in
      /* | .. | ../* | */.. | */../*)
        die "refusing unsafe path in release archive $ASSET: $_entry"
        ;;
      paymos | ./paymos)
        _has_paymos=1
        _paymos_entry="$_entry"
        ;;
    esac
  done << EOF
$TAR_LIST
EOF
  [ "$_has_paymos" -eq 1 ] || die "release archive $ASSET did not contain 'paymos'"

  mkdir -p "$TMP_DIR/extract"
  tar -xzf "$TMP_DIR/$ASSET" -C "$TMP_DIR/extract" "$_paymos_entry"

  CANDIDATE="$TMP_DIR/extract/$_paymos_entry"
  if [ ! -f "$CANDIDATE" ] || [ -L "$CANDIDATE" ] || [ ! -s "$CANDIDATE" ]; then
    die "release archive $ASSET did not contain a non-empty regular executable 'paymos'"
  fi

  STAGE_DIR="$(mktemp -d "$RELEASES_DIR/.stage.XXXXXX")"
  cp "$CANDIDATE" "$STAGE_DIR/paymos"
  chmod 0755 "$STAGE_DIR/paymos"

  if ! version_matches "$STAGE_DIR/paymos"; then
    GOT_VERSION="$("$STAGE_DIR/paymos" --version 2>&1 || true)"
    die "staged paymos version mismatch: expected 'paymos $VERSION_RAW', got '$GOT_VERSION'"
  fi

  BINARY_SHA="$(sha256_file "$STAGE_DIR/paymos")"
  printf '%s\n' "$EXPECTED_SHA" > "$STAGE_DIR/.artifact-sha256"
  printf '%s\n' "$BINARY_SHA" > "$STAGE_DIR/.binary-sha256"

  if [ -e "$RELEASE_DIR" ]; then
    rm -rf "$RELEASE_DIR.old"
    mv "$RELEASE_DIR" "$RELEASE_DIR.old"
  fi
  if ! mv "$STAGE_DIR" "$RELEASE_DIR"; then
    if [ -e "$RELEASE_DIR.old" ] && [ ! -e "$RELEASE_DIR" ]; then
      mv "$RELEASE_DIR.old" "$RELEASE_DIR" || true
    fi
    die "failed to promote staged release into $RELEASE_DIR"
  fi
  STAGE_DIR=""
  rm -rf "$RELEASE_DIR.old"
fi

TMP_LINK="$INSTALL_DIR/.paymos.tmp.$$"
rm -f "$TMP_LINK"
ln -s "$RELEASE_DIR/paymos" "$TMP_LINK"
mv -f "$TMP_LINK" "$PAYMOS_BIN_LINK"
TMP_LINK=""

[ -f "$PAYMOS_BIN_LINK" ] && [ -x "$PAYMOS_BIN_LINK" ] || die "installed paymos executable missing or not executable at $PAYMOS_BIN_LINK"
if ! version_matches "$PAYMOS_BIN_LINK"; then
  GOT_VERSION="$("$PAYMOS_BIN_LINK" --version 2>&1 || true)"
  die "installed paymos version mismatch: expected 'paymos $VERSION_RAW', got '$GOT_VERSION'"
fi

if [ "$CONFIGURE_SHELL_PATH" = "true" ]; then
  PATH_EXPR="$(portable_path_expr "$ARG_INSTALL_DIR")"
  configure_shell_profiles "$PATH_EXPR"
fi

FINAL_VERSION="$("$PAYMOS_BIN_LINK" --version)"
say "version_output=$FINAL_VERSION"
say "installed $PAYMOS_BIN_LINK"

if command -v coder > /dev/null 2>&1; then
  coder exp sync complete "$SYNC_NAME" || true
fi
