#!/bin/bash

# Detect if the script is being sourced
(return 0 2>/dev/null) && sourced=1 || sourced=0

# Only set exit-on-error if NOT sourced (to prevent closing user's shell)
if [ "$sourced" -eq 0 ]; then
  set -e
fi

# Color codes for output
green='\033[0;32m'
yellow='\033[1;33m'
red='\033[0;31m'
bold='\033[1m'
reset='\033[0m'

# Helper functions for colored output
info() {
  printf "%b%s%b\n" "${green}${bold}" "$1" "${reset}"
}

warn() {
  printf "%b%s%b\n" "${yellow}${bold}" "$1" "${reset}"
}

die() {
  printf "%bError:%b %s\n" "${red}${bold}" "${reset}" "$1" >&2
  if [ "$sourced" -eq 1 ]; then
    return 1
  else
    exit 1
  fi
}

# Check if sudo is available and if user can use it
check_sudo() {
  if ! command -v sudo &> /dev/null; then
    die "sudo is not installed. Please install it first or run as root."
  fi
  
  # Check if user can use sudo (non-interactive check)
  if ! sudo -n true 2>/dev/null; then
    warn "This script requires sudo privileges. You may be prompted for your password."
    # Try to get sudo access
    sudo -v || die "Failed to obtain sudo privileges."
  fi
}

# Install function (from install.sh)
install_packages() {
  info "Installing required packages..."
  check_sudo
  
  # Install system packages
  sudo -E apt update
  sudo -E apt install git curl zip vim bfs fd ripgrep stow -y
  
  # Install fzf
  if [ -d "$HOME/.fzf" ]; then
    info "fzf already installed, skipping..."
  else
    info "Installing fzf..."
    git clone --depth 1 https://github.com/junegunn/fzf.git ~/.fzf
    ~/.fzf/install --all --no-update-rc
  fi

  # Install Starship
  if ! command -v starship &> /dev/null; then
    info "Installing Starship..."
    check_sudo
    curl -sS https://starship.rs/install.sh | sh -s -- -y
  else
    info "Starship already installed."
  fi
  
  info "Installation complete!"
  warn "Note: You may need to configure fonts for your terminal."
  warn "See: https://github.com/romkatv/powerlevel10k?tab=readme-ov-file#meslo-nerd-font-patched-for-powerlevel10k"
}


# Uninstall function (from uninstall.sh)
uninstall_packages() {
  info "Uninstalling packages & configuration..."
 
  # Remove fzf package and configuration
  info "Removing fzf..."
  if [ -d "$HOME/.fzf" ]; then
    rm -rf "$HOME/.fzf"
    info "Removed ~/.fzf directory"
  fi
  # Also try to remove apt package if it exists
  check_sudo
  sudo apt remove fzf -y

  # Remove stow package
  info "Removing stow package..."
  check_sudo
  sudo apt remove stow -y
  
  info "Uninstall complete!"
}

# Stow function to link dotfiles
stow_dotfiles() {
  local repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  
  if ! command -v stow &> /dev/null; then
    die "stow is not installed. Run './dot_manager.sh install' first."
  fi
  
  info "Setting up dotfiles with stow..."
  
  # Check for existing dotfiles first (simple check for common files)
  local conflicts=()
  for file in "$repo_dir"/.*; do
    [ -f "$file" ] || continue
    local filename=$(basename "$file")
    # Skip excluded files
    grep -q "^$filename$" "$repo_dir/.stow-local-ignore" 2>/dev/null && continue
    
    local target="$HOME/$filename"
    if [ -e "$target" ] && [ ! -L "$target" ]; then
      conflicts+=("$filename")
    fi
  done
  
  if [ ${#conflicts[@]} -gt 0 ]; then
     warn "The following dotfiles already exist in your home directory:"
     for file in "${conflicts[@]}"; do
       echo "  - $file"
     done
     
     if [ -t 0 ] && [ -t 1 ]; then
        read -p "Do you want to backup and replace them? (y/N): " -n 1 -r
        echo ""
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
          warn "Skipping stow."
          return 1
        fi
     else
        warn "Non-interactive mode, skipping stow due to conflicts."
        return 1
     fi

     # Backup
     for file in "${conflicts[@]}"; do
       local target="$HOME/$file"
        local backup="$target.backup.$(date +%Y%m%d_%H%M%S)"
        info "Backing up $file to $backup"
        mv "$target" "$backup"
     done
  fi

  # Run stow in the repo directory
  cd "$repo_dir"
  info "Linking dotfiles..."
  stow . -t "$HOME" 2>/dev/null || {
     warn "Failed to stow, trying with --override..."
     stow . -t "$HOME" --override="*"
  }
  
  info "Dotfiles linked successfully!"
}

# Shell setup function
setup_shell() {
  info "Configuring shell to source .my_bashrc..."
  local target_rc="$HOME/.bashrc"
  local source_cmd="[ -f ~/.my_bashrc ] && source ~/.my_bashrc"
  
  if [ ! -f "$target_rc" ]; then
    info "$target_rc not found, creating it..."
    echo "$source_cmd" > "$target_rc"
    info "Created $target_rc"
  else
    if grep -Fq ".my_bashrc" "$target_rc"; then
      info ".my_bashrc is already sourced in $target_rc"
    else
      info "Appending source command to $target_rc..."
      # Ensure there is a newline before appending
      # Check if file ends with newline, if not append one
      [ -n "$(tail -c1 "$target_rc")" ] && echo "" >> "$target_rc"
      echo "$source_cmd" >> "$target_rc"
      info "Added source command to $target_rc"
    fi
  fi
}

# Proxy functions
set_proxy() {
  printf "Enter proxy URL (e.g., http://127.0.0.1:7890): "
  read -r proxy_url
  
  if [ -z "$proxy_url" ]; then
    warn "No proxy URL provided. Aborting."
    return 1
  fi
  
  export http_proxy="$proxy_url"
  export https_proxy="$proxy_url"
  export HTTP_PROXY="$proxy_url"
  export HTTPS_PROXY="$proxy_url"
  export ALL_PROXY="$proxy_url"
  
  info "Proxy set to: $proxy_url"
  
  # Only warn about persistence if NOT sourced
  if [ "$sourced" -eq 0 ]; then
    warn "Note: You ran this script as a subprocess."
    warn "To persist changes in your current shell, indicate source usage:"
    warn "  source ./dot_manager.sh set_proxy"
  fi
}

unset_proxy() {
  unset http_proxy
  unset https_proxy
  unset HTTP_PROXY
  unset HTTPS_PROXY
  unset ALL_PROXY
  
  info "Proxy settings cleared."
}

# Main function
main() {
  if [ $# -eq 0 ]; then
    echo "Usage: $0 [command]"
    echo ""
    echo "Commands:"
    echo "  install     - Install required packages (git, stow, fzf, etc.)"
    echo "  stow        - Link dotfiles using stow (checks for existing files)"
    echo "  uninstall   - Remove configuration and packages"
    echo "  setup_shell - Configure ~/.bashrc to source .my_bashrc"
    echo "  set_proxy   - Set http/https proxy environment variables"
    echo "  unset_proxy - Unset proxy environment variables"
    echo "  all         - Run install, setup, and stow in sequence"
    
    if [ "$sourced" -eq 1 ]; then
      return 1
    else
      exit 1
    fi
  fi
  
  case "$1" in
    install)
      install_packages
      ;;
    stow)
      stow_dotfiles
      ;;
    uninstall)
      uninstall_packages
      ;;
    set_proxy)
      set_proxy
      ;;
    unset_proxy)
      unset_proxy
      ;;
    setup_shell)
      setup_shell
      ;;
    all)
      install_packages
      stow_dotfiles
      setup_shell
      ;;
    *)
      die "Unknown command: $1. Use: install, stow, uninstall, set_proxy, unset_proxy, or all"
      ;;
  esac
}

main "$@"

