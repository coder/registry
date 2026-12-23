#!/usr/bin/env bash

set -eo pipefail

error() {
  printf "💀 ERROR: %s\n" "$@"
  exit 1
}

# Function to check if KasmVNC is already installed. kasmvncpasswd is the only
# KasmVNC command that every package installs under the same name.
check_installed() {
  if command -v kasmvncpasswd &> /dev/null; then
    echo "KasmVNC is already installed."
    return 0 # Don't exit, just indicate it's installed
  else
    return 1 # Indicates not installed
  fi
}

# The deb and apk packages install the server as kasmvncserver, while the rpm
# packages and the Alpine tarball install it as vncserver.
kasm_server_command() {
  if command -v kasmvncserver &> /dev/null; then
    echo kasmvncserver
  else
    echo vncserver
  fi
}

# Function to download a file using wget, curl, or busybox as a fallback
download_file() {
  local url="$1"
  local output="$2"
  local download_tool

  if command -v curl &> /dev/null; then
    # shellcheck disable=SC2034
    download_tool=(curl -fsSL)
  elif command -v wget &> /dev/null; then
    # shellcheck disable=SC2034
    download_tool=(wget -q -O-)
  elif command -v busybox &> /dev/null; then
    # shellcheck disable=SC2034
    download_tool=(busybox wget -O-)
  else
    echo "ERROR: No download tool available (curl, wget, or busybox required)"
    exit 1
  fi

  # shellcheck disable=SC2288
  "$${download_tool[@]}" "$url" > "$output" || {
    echo "ERROR: Failed to download $url"
    exit 1
  }
}

# Function to install kasmvncserver for debian-based distros
install_deb() {
  local url=$1
  local kasmdeb="/tmp/kasmvncserver.deb"

  download_file "$url" "$kasmdeb"

  CACHE_DIR="/var/lib/apt/lists/partial"
  # Check if the directory exists and was modified in the last 60 minutes
  if [[ ! -d "$CACHE_DIR" ]] || ! find "$CACHE_DIR" -mmin -60 -print -quit &> /dev/null; then
    echo "Stale package cache, updating..."
    # Update package cache with a 300-second timeout for dpkg lock
    sudo apt-get -o DPkg::Lock::Timeout=300 -qq update
  fi

  echo "Installing required Perl DateTime module..."
  DEBIAN_FRONTEND=noninteractive sudo apt-get -o DPkg::Lock::Timeout=300 install --yes -qq --no-install-recommends --no-install-suggests libdatetime-perl

  DEBIAN_FRONTEND=noninteractive sudo apt-get -o DPkg::Lock::Timeout=300 install --yes -qq --no-install-recommends --no-install-suggests "$kasmdeb"
  rm "$kasmdeb"
}

# Function to install kasmvncserver for rpm-based distros
install_rpm() {
  local url=$1
  local kasmrpm="/tmp/kasmvncserver.rpm"
  local package_manager

  if command -v dnf &> /dev/null; then
    # dnf5 (Fedora 41+) dropped localinstall; install accepts a local path on
    # both dnf4 and dnf5.
    # shellcheck disable=SC2034
    package_manager=(dnf install -y)
  elif command -v zypper &> /dev/null; then
    # shellcheck disable=SC2034
    package_manager=(zypper install -y)
  elif command -v yum &> /dev/null; then
    # shellcheck disable=SC2034
    package_manager=(yum localinstall -y)
  elif command -v rpm &> /dev/null; then
    # Do we need to manually handle missing dependencies?
    # shellcheck disable=SC2034
    package_manager=(rpm -i)
  else
    echo "ERROR: No supported package manager available (dnf, zypper, yum, or rpm required)"
    exit 1
  fi

  download_file "$url" "$kasmrpm"

  # shellcheck disable=SC2288
  sudo "$${package_manager[@]}" "$kasmrpm" || {
    echo "ERROR: Failed to install $kasmrpm"
    exit 1
  }

  rm "$kasmrpm"
}

# Function to install kasmvncserver for Alpine Linux from a tarball
install_alpine() {
  local url=$1
  local kasmtgz="/tmp/kasmvncserver.tgz"

  download_file "$url" "$kasmtgz"

  tar -xzf "$kasmtgz" -C /usr/local/bin/
  rm "$kasmtgz"
}

# Function to install kasmvncserver for Alpine Linux from an apk package
install_apk() {
  local url=$1
  local kasmapk="/tmp/kasmvncserver.apk"

  download_file "$url" "$kasmapk"

  # The package is signed with the KasmVNC key, which is not in Alpine's trust
  # store, so a local install needs --allow-untrusted.
  sudo apk add --allow-untrusted "$kasmapk"
  rm "$kasmapk"
}

# Compare X.Y.Z version strings: version_ge <want> <have> is true when
# <have> is at least <want>. Every KasmVNC release tag is X.Y.Z (v1.0.0 ..
# v1.5.2), so plain arithmetic on the fields is sufficient, and unlike
# `sort -V` or `dpkg --compare-versions` it also works where only busybox
# is available.
version_ge() {
  local want="$1" have="$2"
  local have_major have_minor have_patch want_major want_minor want_patch

  if [[ ! "$have" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    error "Unsupported kasm_version '$have': expected X.Y.Z, e.g. 1.5.2"
  fi

  IFS=. read -r have_major have_minor have_patch <<< "$have"
  IFS=. read -r want_major want_minor want_patch <<< "$want"

  # 10# keeps a field such as 08 from being read as an octal literal.
  ((10#$have_major > 10#$want_major || (\
  10#$have_major == 10#$want_major && 10#$have_minor > 10#$want_minor) || (\
  10#$have_major == 10#$want_major && 10#$have_minor == 10#$want_minor && \
  10#$have_patch >= 10#$want_patch)))
}

# Detect system information
if [[ ! -f /etc/os-release ]]; then
  echo "ERROR: Cannot detect OS: /etc/os-release not found"
  exit 1
fi

# shellcheck disable=SC1091
source /etc/os-release

set -u

distro="$ID"
distro_version="$VERSION_ID"
codename="$${VERSION_CODENAME:-}"
arch="$(uname -m)"
fedora_codename=""

# openSUSE Leap reports ID=opensuse-leap (Tumbleweed: opensuse-tumbleweed),
# while KasmVNC publishes assets as opensuse_<version>.
case "$ID" in
  opensuse*)
    distro="opensuse"
    ;;
  *)
    :
    ;;
esac

# KasmVNC publishes no packages for RHEL or its rebuilds, and its install docs
# point RHEL-compatible systems at the Oracle Linux package. RHEL reports
# ID_LIKE="fedora", so it needs its own check.
if [[ "$ID" == "ol" || "$ID" == "rhel" || " $${ID_LIKE:-} " == *" rhel "* ]]; then
  distro="oracle"
  distro_version="$${distro_version%%.*}"
elif [[ "$ID" == "fedora" ]]; then
  # Only KasmVNC <= 1.4.0 used the Fedora release name (fedora_forty), so read
  # it from "Fedora release 40 (Forty)" and keep VERSION_ID numeric.
  fedora_codename="$(grep -oP '\(\K[\w ]+' /etc/fedora-release 2> /dev/null | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
fi

echo "Detected Distribution: $distro"
echo "Detected Version: $distro_version"
echo "Detected Codename: $codename"
echo "Detected Architecture: $arch"

# Map arch to package arch
case "$arch" in
  x86_64)
    if [[ "$distro" =~ ^(ubuntu|debian|kali)$ ]]; then
      arch="amd64"
    fi
    ;;
  aarch64)
    if [[ "$distro" =~ ^(ubuntu|debian|kali)$ ]]; then
      arch="arm64"
    fi
    ;;
  arm64)
    : # This is effectively a noop
    ;;
  *)
    echo "ERROR: Unsupported architecture: $arch"
    exit 1
    ;;
esac

# Check if KasmVNC is installed, and install if not
if ! check_installed; then
  # Check for NOPASSWD sudo (required)
  if ! command -v sudo &> /dev/null || ! sudo -n true 2> /dev/null; then
    echo "ERROR: sudo NOPASSWD access required!"
    exit 1
  fi

  base_url="https://github.com/kasmtech/KasmVNC/releases/download/v${KASM_VERSION}"

  echo "Installing KASM version: ${KASM_VERSION}"
  case $distro in
    ubuntu | debian | kali)
      # KasmVNC 1.5.1 added the distro name to deb asset names, e.g.
      # kasmvncserver_ubuntu_noble_1.5.1_amd64.deb. Kali's codename already
      # contains the distro name, giving kali_kali-rolling.
      distro_prefix=""
      if version_ge "1.5.1" "${KASM_VERSION}"; then
        distro_prefix="$${distro}_"
      fi
      bin_name="kasmvncserver_$${distro_prefix}$${codename}_${KASM_VERSION}_$${arch}.deb"
      install_deb "$base_url/$bin_name"
      ;;
    oracle | fedora | opensuse)
      # Always <distro>_<major version>, e.g. oracle_8, opensuse_15.
      package_version="$${distro_version%%.*}"
      # KasmVNC <= 1.4.0 named Fedora assets after the release name
      # (fedora_forty) and only switched to the major version (fedora_42)
      # in 1.5.0.
      if [[ "$distro" == "fedora" ]] && ! version_ge "1.5.0" "${KASM_VERSION}"; then
        [[ -n "$fedora_codename" ]] \
          || error "Could not read the Fedora release name from /etc/fedora-release"
        package_version="$fedora_codename"
      fi
      bin_name="kasmvncserver_$${distro}_$${package_version}_${KASM_VERSION}_$${arch}.rpm"
      install_rpm "$base_url/$bin_name"
      ;;
    alpine)
      # 3.21.0 -> 321: KasmVNC names Alpine assets after <major><minor>.
      alpine_version="$(echo "$distro_version" | cut -d. -f1,2 | tr -d .)"
      if version_ge "1.4.0" "${KASM_VERSION}"; then
        # 1.4.0 replaced the tarball with an apk package.
        bin_name="kasmvncserver_alpine_$${alpine_version}_${KASM_VERSION}_$${arch}.apk"
        install_apk "$base_url/$bin_name"
      else
        bin_name="kasmvnc.alpine_$${alpine_version}_$${arch}.tgz"
        install_alpine "$base_url/$bin_name"
      fi
      ;;
    *)
      echo "Unsupported distribution: $distro"
      exit 1
      ;;
  esac
else
  echo "KasmVNC already installed. Skipping installation."
fi

if command -v sudo &> /dev/null && sudo -n true 2> /dev/null; then
  kasm_config_file="/etc/kasmvnc/kasmvnc.yaml"
  SUDO=sudo
else
  kasm_config_file="$HOME/.vnc/kasmvnc.yaml"
  SUDO=""

  echo "WARNING: Sudo access not available, using user config dir!"

  if [[ -f "$kasm_config_file" ]]; then
    echo "WARNING: Custom user KasmVNC config exists, not overwriting!"
    echo "WARNING: Ensure that you manually configure the appropriate settings."
    kasm_config_file="/dev/stderr"
  else
    echo "WARNING: This may prevent custom user KasmVNC settings from applying!"
    mkdir -p "$HOME/.vnc"
  fi
fi

echo "Writing KasmVNC config to $kasm_config_file"
$SUDO tee "$kasm_config_file" > /dev/null << EOF
network:
  protocol: http
  interface: 127.0.0.1
  websocket_port: ${PORT}
  ssl:
    require_ssl: false
    pem_certificate:
    pem_key:
  udp:
    public_ip: 127.0.0.1
EOF

# This password is not used since we start the server without auth.
# The server is protected via the Coder session token / tunnel
# and does not listen publicly
echo -e "password\npassword\n" | kasmvncpasswd -wo -u "$USER"

get_http_dir() {
  # determine the served file path
  # Start with the default
  httpd_directory="/usr/share/kasmvnc/www"

  # Check the system configuration path
  if [[ -e /etc/kasmvnc/kasmvnc.yaml ]]; then
    d=$(grep -E '^\s*httpd_directory:.*$' "/etc/kasmvnc/kasmvnc.yaml" | awk '{print $$2}')
    if [[ -n "$d" && -d "$d" ]]; then
      httpd_directory=$d
    fi
  fi

  # Check the home directory for overriding values
  if [[ -e "$HOME/.vnc/kasmvnc.yaml" ]]; then
    d=$(grep -E '^\s*httpd_directory:.*$' "$HOME/.vnc/kasmvnc.yaml" | awk '{print $$2}')
    if [[ -n "$d" && -d "$d" ]]; then
      httpd_directory=$d
    fi
  fi
  echo $httpd_directory
}

fix_server_index_file() {
  local fname=$${FUNCNAME[0]} # gets current function name
  if [[ $# -ne 1 ]]; then
    error "$fname requires exactly 1 parameter:\n\tpath to KasmVNC httpd_directory"
  fi
  local httpdir="$1"
  if [[ ! -d "$httpdir" ]]; then
    error "$fname: $httpdir is not a directory"
  fi
  pushd "$httpdir" > /dev/null

  cat << 'EOH' > /tmp/path_vnc.html
${PATH_VNC_HTML}
EOH
  $SUDO mv /tmp/path_vnc.html .
  # check for the switcheroo
  if [[ -f "index.html" && -L "vnc.html" ]]; then
    $SUDO mv $httpdir/index.html $httpdir/vnc.html
  fi
  $SUDO ln -s -f path_vnc.html index.html
  popd > /dev/null
}

patch_kasm_http_files() {
  homedir=$(get_http_dir)
  fix_server_index_file "$homedir"
}

if [[ "${SUBDOMAIN}" == "false" ]]; then
  echo "🩹 Patching up webserver files to support path-sharing..."
  patch_kasm_http_files
fi

VNC_LOG="/tmp/kasmvncserver.log"
# Start the server
printf "🚀 Starting KasmVNC server...\n"

set +e
"$(kasm_server_command)" -select-de "${DESKTOP_ENVIRONMENT}" -disableBasicAuth > "$VNC_LOG" 2>&1
RETVAL=$?
set -e

if [[ $RETVAL -ne 0 ]]; then
  echo "ERROR: Failed to start KasmVNC server. Return code: $RETVAL"
  if [[ -f "$VNC_LOG" ]]; then
    echo "Full logs:"
    cat "$VNC_LOG"
  else
    echo "ERROR: Log file not found: $VNC_LOG"
  fi
  exit 1
fi

printf "🚀 KasmVNC server started successfully!\n"
