#!/usr/bin/env sh

# expand_home <path>
#
# Prints path with a leading ~ or literal $HOME replaced by the value of $HOME.
# Handles values that reach a script unexpanded, e.g. from Terraform variables.
expand_home() {
  case "$1" in
    \~ | '$HOME' | '${HOME}') printf '%s\n' "$HOME" ;;
    \~/*) printf '%s/%s\n' "$HOME" "${1#\~/}" ;;
    '$HOME/'*) printf '%s/%s\n' "$HOME" "${1#'$HOME/'}" ;;
    '${HOME}/'*) printf '%s/%s\n' "$HOME" "${1#'${HOME}/'}" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# link_to_script_bin <name> <target>
#
# Symlinks target into $CODER_SCRIPT_BIN_DIR as name so later coder_script
# runs can find it on PATH. Does nothing when CODER_SCRIPT_BIN_DIR is unset.
# Replaces an existing symlink, including a dangling one, but never replaces
# a regular file.
link_to_script_bin() (
  if [ "$#" -ne 2 ]; then
    log_error "usage: link_to_script_bin <name> <target>"
    return 2
  fi
  bin_dir="${CODER_SCRIPT_BIN_DIR:-}"
  if [ -z "$bin_dir" ]; then
    return 0
  fi
  link="$bin_dir/$1"
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    log_warn "$link exists and is not a symlink, leaving it unchanged"
    return 0
  fi
  mkdir -p "$bin_dir"
  ln -sfn "$2" "$link"
)

# add_path_to_shell_profiles <dir> [--prepend]
#
# Adds dir to PATH in every existing shell profile (~/.profile, ~/.bash_profile,
# ~/.bashrc, ~/.zprofile, ~/.zshrc and fish's config.fish) that does not
# already mention it. Appends to PATH unless --prepend is given. Profiles that
# do not exist are not created.
add_path_to_shell_profiles() (
  if [ "$#" -lt 1 ] || [ -z "$1" ]; then
    log_error "usage: add_path_to_shell_profiles <dir> [--prepend]"
    return 2
  fi
  dir="$1"
  prepend=false
  if [ "${2:-}" = "--prepend" ]; then
    prepend=true
  fi

  for profile in "$HOME/.profile" "$HOME/.bash_profile" "$HOME/.bashrc" "$HOME/.zprofile" "$HOME/.zshrc"; do
    if [ -f "$profile" ] && ! grep -qF -- "$dir" "$profile"; then
      if [ "$prepend" = true ]; then
        printf 'export PATH="%s:$PATH"\n' "$dir" >> "$profile"
      else
        printf 'export PATH="$PATH:%s"\n' "$dir" >> "$profile"
      fi
      log_info "Added $dir to PATH in $profile"
    fi
  done

  fish_config="$HOME/.config/fish/config.fish"
  if [ -f "$fish_config" ] && ! grep -qF -- "$dir" "$fish_config"; then
    if [ "$prepend" = true ]; then
      printf 'fish_add_path %s\n' "$dir" >> "$fish_config"
    else
      printf 'fish_add_path --append %s\n' "$dir" >> "$fish_config"
    fi
    log_info "Added $dir to PATH in $fish_config"
  fi
)
