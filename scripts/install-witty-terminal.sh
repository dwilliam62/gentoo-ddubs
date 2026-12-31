#!/usr/bin/env bash
# ==============================================================================
# Script: install-witty-terminal.sh
# Description: Installs, updates, checks status, or removes Witty terminal
#              (GPU-accelerated terminal emulator) from upstream GitHub releases
#              on Gentoo Linux into /usr/local.
# Usage:
#   bash install-witty-terminal.sh [options]
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

readonly WITTY_GITHUB_RELEASE_API="https://api.github.com/repos/witty-terminal/witty/releases/latest"
readonly WITTY_REPO_URL="https://github.com/witty-terminal/witty"
readonly MANIFEST_FILE="/usr/local/share/witty/.install-manifest"

print_usage() {
  cat <<'EOF'
Usage: install-witty-terminal.sh [OPTIONS]

Options:
  -h, --help       Show this help message and exit
  -i, --install    Install the latest version of Witty terminal
  -u, --update     Update Witty terminal to current/latest version
  -r, --remove     Remove/uninstall Witty terminal from /usr/local
  -s, --status     Show status (installed yes/no and current version installed)
  -d, --dry-run    Simulate actions without making filesystem changes
  -f, --force      Force installation/reinstallation even if version is current

Default:
  When invoked with no arguments, displays current status followed by usage.

Examples:
  install-witty-terminal.sh --status
  install-witty-terminal.sh -i
  install-witty-terminal.sh -u
  install-witty-terminal.sh -r
EOF
}

detect_arch_target() {
  local raw_arch
  raw_arch="$(uname -m 2>/dev/null || echo "x86_64")"

  case "$raw_arch" in
    amd64 | x86_64)
      printf "x86_64"
      ;;
    arm64 | aarch64)
      printf "aarch64"
      ;;
    *)
      printf "%s" "$raw_arch"
      ;;
  esac
}

is_witty_installed() {
  have witty || [ -x /usr/local/bin/witty ]
}

get_installed_witty_version() {
  local bin="witty"
  if ! have witty && [ -x /usr/local/bin/witty ]; then
    bin="/usr/local/bin/witty"
  fi
  if have "$bin" || [ -x "$bin" ]; then
    "$bin" --version 2>/dev/null | sed -nE 's/^[Ww]itty[[:space:]]+v?([0-9]+(\.[0-9]+)+).*/\1/p' | head -n1
  fi
}

witty_version_needs_update() {
  local cur="$1"
  local latest="$2"

  [ -z "$cur" ] && return 0
  [ -z "$latest" ] && return 1

  if [ "$cur" = "$latest" ]; then
    return 1
  fi

  # Returns 0 (true) if cur < latest (i.e. does not satisfy version_ge cur latest)
  if version_ge "$cur" "$latest"; then
    return 1
  fi
  return 0
}

fetch_latest_release_info() {
  local arch_target="$1"
  local release_json=""
  local tag=""
  local tarball_url=""
  local tarball_name=""

  release_json="$(curl -fsSL --connect-timeout 10 -m 20 "$WITTY_GITHUB_RELEASE_API" 2>/dev/null)" || true

  if [ -n "$release_json" ]; then
    if have jq; then
      tag="$(printf '%s' "$release_json" | jq -r '.tag_name // empty' 2>/dev/null)"
      tarball_url="$(printf '%s' "$release_json" | jq -r --arg a "witty-linux-${arch_target}.tar.gz" '[.assets[] | select(.name == $a) | .browser_download_url] | first // empty' 2>/dev/null)"
      tarball_name="$(printf '%s' "$release_json" | jq -r --arg a "witty-linux-${arch_target}.tar.gz" '[.assets[] | select(.name == $a) | .name] | first // empty' 2>/dev/null)"
    elif have python3; then
      local parsed=""
      parsed="$(python3 -c '
import json, sys
arch = sys.argv[1]
target_name = f"witty-linux-{arch}.tar.gz"
try:
    data = json.load(sys.stdin)
    tag = data.get("tag_name", "")
    t_name, t_url = "", ""
    for asset in data.get("assets", []):
        if asset.get("name") == target_name:
            t_name = asset.get("name", "")
            t_url = asset.get("browser_download_url", "")
            break
    print(f"{tag}\t{t_name}\t{t_url}")
except Exception:
    pass
' "$arch_target" <<<"$release_json" 2>/dev/null)" || true
      if [ -n "$parsed" ]; then
        IFS=$'\t' read -r tag tarball_name tarball_url <<<"$parsed"
      fi
    fi

    if [ -z "$tag" ]; then
      tag="$(printf '%s' "$release_json" | sed -nE 's/.*"tag_name":[[:space:]]*"([^"]+)".*/\1/p' | head -n1)"
    fi
  fi

  # Fallback if API was unavailable or rate-limited: resolve from GitHub web redirect
  if [ -z "$tag" ]; then
    local eff_url=""
    eff_url="$(curl -fsSLI --connect-timeout 10 -m 20 -o /dev/null -w "%{url_effective}" "${WITTY_REPO_URL}/releases/latest" 2>/dev/null)" || true
    if [ -n "$eff_url" ] && [ "$eff_url" != "${WITTY_REPO_URL}/releases/latest" ]; then
      tag="$(basename "$eff_url")"
    fi
  fi

  tag="${tag#v}"

  if [ -z "$tarball_url" ] && [ -n "$tag" ]; then
    tarball_name="witty-linux-${arch_target}.tar.gz"
    tarball_url="${WITTY_REPO_URL}/releases/download/${tag}/${tarball_name}"
  elif [ -z "$tarball_url" ]; then
    tarball_name="witty-linux-${arch_target}.tar.gz"
    tarball_url="${WITTY_REPO_URL}/releases/latest/download/${tarball_name}"
  fi

  printf '%s\t%s\t%s\n' "$tag" "$tarball_name" "$tarball_url"
}

check_runtime_dependencies() {
  local missing=()
  local libs=(
    "libgio-2.0.so.0:dev-libs/glib"
    "libwayland-client.so.0:dev-libs/wayland"
    "libX11.so.6:x11-libs/libX11"
    "libGL.so.1:media-libs/libglvnd"
    "libEGL.so.1:media-libs/libglvnd"
  )

  local ld_cache=""
  ld_cache="$(/sbin/ldconfig -p 2>/dev/null || true)"

  for entry in "${libs[@]}"; do
    local lib_name="${entry%%:*}"
    local gentoo_pkg="${entry##*:}"
    if [[ "$ld_cache" != *"$lib_name"* ]]; then
      missing+=("$gentoo_pkg ($lib_name)")
    fi
  done

  if [ "${#missing[@]}" -gt 0 ]; then
    log_warn "Some recommended runtime libraries may be missing:"
    for m in "${missing[@]}"; do
      printf '    %s %s\n' "$ICON_WARN" "$m" >&2
    done
    log_warn "If Witty fails to start, emerge missing dependencies: emerge -av dev-libs/glib dev-libs/wayland media-libs/libglvnd x11-libs/libX11"
  fi
}

show_status() {
  step "Witty Terminal Installation Status"

  local arch_target
  arch_target="$(detect_arch_target)"

  local installed="no"
  local installed_ver="none"
  local bin_path="not found in PATH"

  if is_witty_installed; then
    installed="yes"
    bin_path="$(command -v witty 2>/dev/null || echo "/usr/local/bin/witty")"
    installed_ver="$(get_installed_witty_version)"
    [ -n "$installed_ver" ] || installed_ver="unknown"
  fi

  if [ "$installed" = "yes" ]; then
    printf '  %s Installed:        %syes%s\n' "$ICON_OK" "$C_GREEN" "$C_RESET"
    printf '  %s Binary:           %s%s%s\n' "$ICON_OK" "$C_GREEN" "$bin_path" "$C_RESET"
    printf '  %s Current version:  %s%s%s\n' "$ICON_OK" "$C_GREEN" "$installed_ver" "$C_RESET"
  else
    printf '  %s Installed:        %sno%s\n' "$ICON_INFO" "$C_YELLOW" "$C_RESET"
  fi

  printf '  %s Architecture:     %s%s%s\n' "$ICON_INFO" "$C_CYAN" "$arch_target" "$C_RESET"

  log_info "Checking latest release info from GitHub..."
  local release_info latest_ver
  release_info="$(fetch_latest_release_info "$arch_target")"
  IFS=$'\t' read -r latest_ver _ _ <<<"$release_info"

  if [ -n "$latest_ver" ]; then
    printf '  %s Latest upstream:  %s%s%s\n' "$ICON_INFO" "$C_CYAN" "$latest_ver" "$C_RESET"
    if [ "$installed" = "yes" ] && [ "$installed_ver" != "unknown" ]; then
      if witty_version_needs_update "$installed_ver" "$latest_ver"; then
        printf '  %s Update status:    %supdate available (%s -> %s)%s\n' "$ICON_WARN" "$C_YELLOW" "$installed_ver" "$latest_ver" "$C_RESET"
      else
        printf '  %s Update status:    %sup to date (%s)%s\n' "$ICON_OK" "$C_GREEN" "$installed_ver" "$C_RESET"
      fi
    fi
  else
    log_warn "Could not determine latest upstream release from GitHub."
  fi
}

remove_witty() {
  local dry_run="${1:-0}"

  if ! is_witty_installed && [ ! -f "$MANIFEST_FILE" ]; then
    log_info "Witty terminal is not installed in /usr/local."
    return 0
  fi

  step "Removing Witty terminal from /usr/local..."

  if [ "$dry_run" -eq 1 ]; then
    log_info "[DRY-RUN] Would remove Witty terminal files and directories from /usr/local"
    return 0
  fi

  # If install manifest exists, remove tracked files first
  if [ -f "$MANIFEST_FILE" ]; then
    log_info "Removing files recorded in install manifest (${MANIFEST_FILE})..."
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if [ -f "$f" ] || [ -L "$f" ]; then
        rm -f "$f" 2>/dev/null || true
      fi
    done <"$MANIFEST_FILE"
    rm -f "$MANIFEST_FILE" 2>/dev/null || true
  fi

  # Comprehensive removal of standard Witty paths
  local files_to_remove=(
    /usr/local/bin/witty
    /usr/local/share/applications/com.witty_terminal.witty.desktop
    /usr/local/share/metainfo/com.witty_terminal.witty.metainfo.xml
    /usr/local/share/pkgconfig/libwitty-vt.pc
    /usr/local/share/bash-completion/completions/witty.bash
    /usr/local/share/fish/vendor_completions.d/witty.fish
    /usr/local/share/fish/vendor_conf.d/witty-shell-integration.fish
    /usr/local/share/zsh/site-functions/_witty
    /usr/local/share/man/man1/witty.1
    /usr/local/share/man/man5/witty.5
    /usr/local/share/terminfo/w/witty
    /usr/local/share/terminfo/x/xterm-witty
    /usr/local/share/kio/servicemenus/com.witty_terminal.witty.desktop
    /usr/local/share/nautilus-python/extensions/witty.py
    /usr/local/share/bat/syntaxes/witty.sublime-syntax
    /usr/local/lib/systemd/user/witty-server.service
    /usr/local/lib/systemd/user/witty-server.socket
  )

  for f in "${files_to_remove[@]}"; do
    if [ -e "$f" ] || [ -L "$f" ]; then
      rm -f "$f" 2>/dev/null || true
    fi
  done

  # Remove icons matching com.witty_terminal.witty.*
  # shellcheck disable=SC2046
  find /usr/local/share/icons/hicolor -type f -name "com.witty_terminal.witty.*" -delete 2>/dev/null || true

  # Remove shared libraries from /usr/local/lib and /usr/local/lib64
  for dir in /usr/local/lib /usr/local/lib64; do
    if [ -d "$dir" ]; then
      find "$dir" -maxdepth 1 \( -name "libwitty-vt.so*" \) -delete 2>/dev/null || true
    fi
  done

  # Remove locale files
  find /usr/local/share/locale -type f -name "com.witty_terminal.witty.mo" -delete 2>/dev/null || true

  # Remove editor syntax / plugin integration
  for vim_dir in /usr/local/share/vim/vimfiles /usr/local/share/nvim/site; do
    if [ -d "$vim_dir" ]; then
      find "$vim_dir" -type f -name "witty.vim" -delete 2>/dev/null || true
    fi
  done

  # Remove Witty data and header directories
  if [ -d /usr/local/include/witty ]; then
    rm -rf /usr/local/include/witty 2>/dev/null || true
  fi
  if [ -d /usr/local/share/witty ]; then
    rm -rf /usr/local/share/witty 2>/dev/null || true
  fi

  # Refresh Gentoo environment and caches
  if have env-update; then
    env-update 2>/dev/null || true
  fi
  if have ldconfig; then
    ldconfig 2>/dev/null || true
  fi
  if have update-desktop-database; then
    update-desktop-database /usr/local/share/applications 2>/dev/null || true
  fi
  if have gtk-update-icon-cache; then
    gtk-update-icon-cache -q /usr/local/share/icons/hicolor 2>/dev/null || true
  fi

  if [ ! -f /usr/local/bin/witty ]; then
    log_ok "Witty terminal has been completely removed from /usr/local."
  else
    die "Failed to remove /usr/local/bin/witty."
  fi
}

do_install() {
  local dry_run="${1:-0}"
  local force="${2:-0}"

  require_cmd curl tar

  local arch_target
  arch_target="$(detect_arch_target)"
  case "$arch_target" in
    x86_64 | aarch64) ;;
    *)
      die "Unsupported architecture for prebuilt Witty binary: ${arch_target}"
      ;;
  esac

  check_runtime_dependencies

  step "Step 1: Querying latest Witty release..."
  local release_info latest_ver tarball_name tarball_url
  release_info="$(fetch_latest_release_info "$arch_target")"
  IFS=$'\t' read -r latest_ver tarball_name tarball_url <<<"$release_info"

  if [ -z "$tarball_url" ]; then
    die "Could not determine download URL for Witty terminal release."
  fi

  log_info "Target release: ${latest_ver:-latest} (${tarball_name}) for ${arch_target}"

  local installed_ver
  installed_ver="$(get_installed_witty_version)"
  if [ -n "$installed_ver" ] && [ -n "$latest_ver" ]; then
    if ! witty_version_needs_update "$installed_ver" "$latest_ver" && [ "$force" -ne 1 ]; then
      log_ok "Witty terminal is already up to date: ${installed_ver} (latest: ${latest_ver})"
      return 0
    fi
    log_info "Upgrading Witty terminal from ${installed_ver} to ${latest_ver}..."
  fi

  if [ "$dry_run" -eq 1 ]; then
    log_info "[DRY-RUN] Target release: ${latest_ver:-latest} (${tarball_name})"
    log_info "[DRY-RUN] Download URL: ${tarball_url}"
    log_info "[DRY-RUN] Would install Witty binary, libraries, and assets to /usr/local"
    return 0
  fi

  local tmp_dir
  tmp_dir="$(mktemp -d)"
  cleanup_tmp() {
    rm -rf "$tmp_dir"
  }
  trap cleanup_tmp EXIT

  step "Step 2: Downloading Witty release archive..."
  log_info "Downloading ${tarball_url}..."
  if ! curl -fsSL "$tarball_url" -o "$tmp_dir/$tarball_name"; then
    die "Failed to download Witty release archive from ${tarball_url}"
  fi

  step "Step 3: Extracting archive..."
  mkdir -p "$tmp_dir/extracted"
  if ! tar -xzf "$tmp_dir/$tarball_name" -C "$tmp_dir/extracted"; then
    die "Failed to extract Witty release archive."
  fi

  local witty_root
  witty_root="$(find "$tmp_dir/extracted" -maxdepth 2 -type f -name "witty" -perm -111 -exec dirname {} + 2>/dev/null | head -n1)"
  if [ -n "$witty_root" ]; then
    witty_root="$(dirname "$witty_root")"
  fi
  if [ -z "$witty_root" ] || [ ! -d "$witty_root" ]; then
    witty_root="$tmp_dir/extracted/witty"
  fi

  if [ ! -f "$witty_root/bin/witty" ]; then
    die "Extracted archive does not contain 'bin/witty'."
  fi

  step "Step 4: Installing to /usr/local and generating manifest..."
  local manifest_tmp
  manifest_tmp="$(mktemp)"

  install -d -m 0755 /usr/local/bin
  install -m 0755 "$witty_root/bin/witty" /usr/local/bin/witty
  printf '/usr/local/bin/witty\n' >>"$manifest_tmp"

  if [ -d "$witty_root/lib" ]; then
    install -d -m 0755 /usr/local/lib
    (cd "$witty_root/lib" && find . -type f -o -type l) | while IFS= read -r rel; do
      printf '/usr/local/lib/%s\n' "${rel#./}" >>"$manifest_tmp"
    done
    cp -a "$witty_root/lib/." /usr/local/lib/

    # For Gentoo amd64 compatibility, symlink shared library to lib64 if distinct
    if [ "$arch_target" = "x86_64" ] && [ -d /usr/local/lib64 ] && [ ! /usr/local/lib -ef /usr/local/lib64 ]; then
      for so in /usr/local/lib/libwitty-vt.so*; do
        if [ -e "$so" ] || [ -L "$so" ]; then
          ln -sf "$so" "/usr/local/lib64/$(basename "$so")"
          printf '/usr/local/lib64/%s\n' "$(basename "$so")" >>"$manifest_tmp"
        fi
      done
    fi
  fi

  if [ -d "$witty_root/include" ]; then
    install -d -m 0755 /usr/local/include
    (cd "$witty_root/include" && find . -type f -o -type l) | while IFS= read -r rel; do
      printf '/usr/local/include/%s\n' "${rel#./}" >>"$manifest_tmp"
    done
    cp -a "$witty_root/include/." /usr/local/include/
  fi

  if [ -d "$witty_root/share" ]; then
    install -d -m 0755 /usr/local/share
    (cd "$witty_root/share" && find . -type f -o -type l) | while IFS= read -r rel; do
      printf '/usr/local/share/%s\n' "${rel#./}" >>"$manifest_tmp"
    done
    cp -a "$witty_root/share/." /usr/local/share/
  fi

  # Write install manifest for clean removal
  mkdir -p "$(dirname "$MANIFEST_FILE")"
  sort -u "$manifest_tmp" >"$MANIFEST_FILE"
  rm -f "$manifest_tmp"

  step "Step 5: Updating Gentoo environment and caches..."
  if have env-update; then
    env-update 2>/dev/null || true
  fi
  if have ldconfig; then
    ldconfig 2>/dev/null || true
  fi
  if have update-desktop-database; then
    update-desktop-database /usr/local/share/applications 2>/dev/null || true
  fi
  if have gtk-update-icon-cache; then
    gtk-update-icon-cache -q /usr/local/share/icons/hicolor 2>/dev/null || true
  fi

  cleanup_tmp
  trap - EXIT

  step "Step 6: Verifying installation..."
  if have witty || [ -x /usr/local/bin/witty ]; then
    installed_ver="$(get_installed_witty_version)"
    log_ok "Witty terminal installed successfully: version ${installed_ver:-installed}"
    say "Run 'witty' to start the terminal."
  else
    die "Witty was installed to /usr/local/bin/witty but is not executable or not found on PATH."
  fi
}

main() {
  local action=""
  local dry_run=0
  local force=0

  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        print_usage
        exit 0
        ;;
      -i | --install)
        action="install"
        shift
        ;;
      -u | --update)
        action="update"
        shift
        ;;
      -r | --remove | --uninstall)
        action="remove"
        shift
        ;;
      -s | --status)
        action="status"
        shift
        ;;
      -d | --dry-run)
        dry_run=1
        shift
        ;;
      -f | --force)
        force=1
        shift
        ;;
      *)
        log_err "Unknown argument: $1"
        printf '\n' >&2
        print_usage >&2
        exit 2
        ;;
    esac
  done

  case "$action" in
    status)
      show_status
      ;;
    remove)
      if [ "$dry_run" -eq 0 ]; then
        need_root "$@"
      fi
      remove_witty "$dry_run"
      ;;
    install | update)
      if [ "$dry_run" -eq 0 ]; then
        need_root "$@"
      fi
      do_install "$dry_run" "$force"
      ;;
    "")
      show_status
      printf '\n'
      print_usage
      ;;
  esac
}

main "$@"
