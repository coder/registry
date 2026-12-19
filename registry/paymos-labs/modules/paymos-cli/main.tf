terraform {
  required_version = ">= 1.0"

  required_providers {
    coder = {
      source  = "coder/coder"
      version = ">= 2.13"
    }
  }
}

variable "agent_id" {
  description = "The ID of a Coder agent."
  type        = string

  validation {
    condition     = length(trimspace(var.agent_id)) > 0 && !can(regex("[\\r\\n]", var.agent_id))
    error_message = "agent_id must be a non-empty single-line string."
  }
}

variable "paymos_cli_version" {
  description = "Pinned semantic version of Paymos CLI (Paymos-labs/paymos-cli) to install (e.g. '1.0.0' or 'v1.0.0'). Built-in SHA-256 digests are included for v1.0.0; newer versions require sha256_linux_amd64 and/or sha256_linux_arm64."
  type        = string
  default     = "1.0.0"

  validation {
    condition     = can(regex("^v?[0-9]+\\.[0-9]+\\.[0-9]+$", var.paymos_cli_version)) && !can(regex("[\\r\\n]", var.paymos_cli_version))
    error_message = "paymos_cli_version must be an explicit semantic version such as '1.0.0' or 'v1.0.0' (floating tags like 'latest' are rejected)."
  }
}

variable "install_dir" {
  description = "Directory where the 'paymos' executable symlink is installed. Defaults to '$HOME/.local/bin' so installation runs without sudo."
  type        = string
  default     = "$HOME/.local/bin"

  validation {
    condition = (
      can(regex("^(\\$HOME/|~/|/)([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+/?$", var.install_dir)) &&
      !can(regex("(^|/)\\.\\.?(/|$)", var.install_dir)) &&
      !can(regex("[\\r\\n]", var.install_dir))
    )
    error_message = "install_dir must be a safe path starting with '/', '~/', or '$HOME/' containing only [A-Za-z0-9._/-] and no '.' or '..' segments."
  }
}

variable "base_url" {
  description = "HTTPS Paymos Merchant API base URL exported as PAYMOS_BASE_URL for companion Paymos SDKs and workspace scripts when configure_base_url_env is true. Defaults to the single canonical host 'https://api.paymos.io' shared by Production and Sandbox (paymos-cli itself is strictly host-pinned to https://api.paymos.io)."
  type        = string
  default     = "https://api.paymos.io"

  validation {
    condition = (
      can(regex("^https://[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$", var.base_url)) &&
      !can(regex("(^|/)\\.\\.?(/|$)", var.base_url)) &&
      !can(regex("^https://.*//", var.base_url)) &&
      !can(regex("[\\r\\n]", var.base_url))
    )
    error_message = "base_url must be a valid HTTPS URL without credentials, query parameters, fragments, whitespace, consecutive slashes, or '.'/'..' segments."
  }
}

variable "configure_base_url_env" {
  description = "Whether to export PAYMOS_BASE_URL into the Coder workspace via coder_env."
  type        = bool
  default     = true
}

variable "download_base_url" {
  description = "HTTPS base URL for Paymos CLI release tarballs and SHA256SUMS.txt. Override to point at an internal HTTPS artifact mirror in restricted environments."
  type        = string
  default     = "https://github.com/Paymos-labs/paymos-cli/releases/download"

  validation {
    condition = (
      can(regex("^https://[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$", var.download_base_url)) &&
      !can(regex("(^|/)\\.\\.?(/|$)", var.download_base_url)) &&
      !can(regex("^https://.*//", var.download_base_url)) &&
      !can(regex("[\\r\\n]", var.download_base_url))
    )
    error_message = "download_base_url must be a valid HTTPS URL without credentials, query parameters, fragments, whitespace, consecutive slashes, or '.'/'..' segments."
  }
}

variable "install_paymos" {
  description = "Whether to download and install paymos-cli on workspace start. Set to false when the workspace image already provides the 'paymos' binary."
  type        = bool
  default     = true
}

variable "paymos_bin" {
  description = "Optional path to a pre-installed 'paymos' executable baked into the workspace image. Used when install_paymos is false."
  type        = string
  default     = ""

  validation {
    condition = (
      var.paymos_bin == "" || (
        can(regex("^(\\$HOME/|~/|/)([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+$", var.paymos_bin)) &&
        !can(regex("(^|/)\\.\\.?(/|$)", var.paymos_bin)) &&
        !can(regex("[\\r\\n]", var.paymos_bin))
      )
    )
    error_message = "paymos_bin must be empty or a safe executable path starting with '/', '~/', or '$HOME/' with no '.' or '..' segments."
  }
}

variable "sha256_linux_amd64" {
  description = "Optional 64-character lowercase hex SHA-256 digest override for paymos-cli_<version>_linux_amd64.tar.gz. Defaults to the built-in pinned digest for v1.0.0; required for non-default versions on amd64 workspaces."
  type        = string
  default     = ""

  validation {
    condition     = var.sha256_linux_amd64 == "" || (can(regex("^[0-9a-f]{64}$", var.sha256_linux_amd64)) && !can(regex("[\\r\\n]", var.sha256_linux_amd64)))
    error_message = "sha256_linux_amd64 must be empty or a 64-character lowercase hexadecimal SHA-256 digest."
  }
}

variable "sha256_linux_arm64" {
  description = "Optional 64-character lowercase hex SHA-256 digest override for paymos-cli_<version>_linux_arm64.tar.gz. Defaults to the built-in pinned digest for v1.0.0; required for non-default versions on arm64 workspaces."
  type        = string
  default     = ""

  validation {
    condition     = var.sha256_linux_arm64 == "" || (can(regex("^[0-9a-f]{64}$", var.sha256_linux_arm64)) && !can(regex("[\\r\\n]", var.sha256_linux_arm64)))
    error_message = "sha256_linux_arm64 must be empty or a 64-character lowercase hexadecimal SHA-256 digest."
  }
}

variable "configure_shell_path" {
  description = "Whether to idempotently add install_dir (or paymos_bin's directory) to writable shell startup profiles so 'paymos' is on PATH."
  type        = bool
  default     = true
}

variable "start_blocks_login" {
  description = "Whether workspace login waits until the Paymos CLI installation script completes."
  type        = bool
  default     = false
}

variable "icon" {
  description = "Icon displayed in the Coder UI for the Paymos CLI install script. Defaults to Coder's built-in '/icon/terminal.svg'."
  type        = string
  default     = "/icon/terminal.svg"

  validation {
    condition = (
      (
        can(regex("^/([A-Za-z0-9._-]+/)*[A-Za-z0-9._-]+$", var.icon)) ||
        can(regex("^https://[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*(:[0-9]{1,5})?(/[A-Za-z0-9._~/-]*)?$", var.icon))
      ) &&
      !can(regex("(^|/)\\.\\.?(/|$)", var.icon)) &&
      !can(regex("^https://.*//", var.icon)) &&
      !can(regex("[\\r\\n]", var.icon))
    )
    error_message = "icon must be a relative Coder icon path (e.g. '/icon/terminal.svg') or a valid HTTPS URL without '.'/'..' segments or consecutive slashes."
  }
}

locals {
  version_raw       = trimprefix(var.paymos_cli_version, "v")
  version_tag       = "v${local.version_raw}"
  install_dir       = trimsuffix(var.install_dir, "/")
  base_url          = trimsuffix(var.base_url, "/")
  download_base_url = trimsuffix(var.download_base_url, "/")
  sync_name         = "paymos-labs-paymos-cli-install"

  # Verified SHA-256 digests from Paymos-labs/paymos-cli official release SHA256SUMS.txt.
  pinned_sha256 = {
    "1.0.0" = {
      linux_amd64 = "1884d2839e55fa5ca98319ebc7335200bb54670014ac850d32a086328f92323e"
      linux_arm64 = "b4f6819ef548f2664a3a5b6a626920ab4fa223be0cb3afdc5fb63a039c22594f"
    }
  }

  expected_sha256_linux_amd64 = var.sha256_linux_amd64 != "" ? var.sha256_linux_amd64 : try(local.pinned_sha256[local.version_raw].linux_amd64, "")
  expected_sha256_linux_arm64 = var.sha256_linux_arm64 != "" ? var.sha256_linux_arm64 : try(local.pinned_sha256[local.version_raw].linux_arm64, "")

  # Direct coder_script (rather than coder-utils) keeps the installer pure POSIX sh
  # (compatible with Debian, Alpine, and NixOS without bash) and ensures coder exp sync
  # completes only after fail-closed SHA-256 and version verification succeed.
  install_script = templatefile("${path.module}/run.sh", {
    VERSION_RAW               = local.version_raw
    VERSION_TAG               = local.version_tag
    INSTALL_DIR               = local.install_dir
    DOWNLOAD_BASE_URL         = local.download_base_url
    INSTALL_PAYMOS            = tostring(var.install_paymos)
    PAYMOS_BIN                = var.paymos_bin
    PINNED_SHA256_LINUX_AMD64 = local.expected_sha256_linux_amd64
    PINNED_SHA256_LINUX_ARM64 = local.expected_sha256_linux_arm64
    CONFIGURE_SHELL_PATH      = tostring(var.configure_shell_path)
    SYNC_NAME                 = local.sync_name
  })
}

resource "coder_script" "paymos_cli" {
  agent_id           = var.agent_id
  display_name       = "Paymos CLI"
  icon               = var.icon
  script             = local.install_script
  run_on_start       = true
  start_blocks_login = var.start_blocks_login
}

resource "coder_env" "paymos_base_url" {
  count    = var.configure_base_url_env ? 1 : 0
  agent_id = var.agent_id
  name     = "PAYMOS_BASE_URL"
  value    = local.base_url
}

output "paymos_cli_version" {
  description = "Normalized release tag of Paymos CLI configured by this module (e.g. 'v1.0.0')."
  value       = local.version_tag
}

output "executable_path" {
  description = "Configured path (or command name when resolved from PATH in bring-your-own binary mode) to the 'paymos' CLI executable in the workspace."
  value       = !var.install_paymos ? (var.paymos_bin != "" ? var.paymos_bin : "paymos") : "${local.install_dir}/paymos"
}

output "base_url" {
  description = "Canonical HTTPS Paymos Merchant API base URL configured for the workspace."
  value       = local.base_url
}

output "scripts" {
  description = "Ordered list of coder exp sync names that complete only after checksum-verified Paymos CLI setup succeeds."
  value       = [local.sync_name]
}
