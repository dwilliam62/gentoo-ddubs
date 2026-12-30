#!/usr/bin/env bash
# ==============================================================================
# Script: set-default-filemgr.sh
# Description: Set or query the default file manager across XDG (MIME), Hyprland,
#              and xdg-desktop-portal.
# Supported managers: thunar, nautilus, files, dolphy (dolphin), luciole, yazi
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

# Determine target non-root user and home
TARGET_USER="${SUDO_USER:-${USER:-$(id -un)}}"
TARGET_HOME="$(getent passwd "$TARGET_USER" 2>/dev/null | cut -d: -f6 || true)"
if [ -z "$TARGET_HOME" ]; then
  TARGET_HOME="${HOME:-/home/$TARGET_USER}"
fi

run_as_target_user() {
  if [ "${EUID:-$(id -u)}" -eq 0 ] && [ -n "${SUDO_USER:-}" ]; then
    sudo -u "$TARGET_USER" "$@"
  else
    "$@"
  fi
}

chown_to_target_user() {
  local path="$1"
  if [ "${EUID:-$(id -u)}" -eq 0 ] && [ -n "${SUDO_USER:-}" ] && [ -e "$path" ]; then
    chown -R "${TARGET_USER}:$(id -gn "$TARGET_USER" 2>/dev/null || id -g "$TARGET_USER")" "$path"
  fi
}

print_usage() {
  cat <<'EOF'
Usage:
  set-default-filemgr.sh [OPTIONS] [FILE_MANAGER]

Options:
  -h, --help              Show this help text and exit.
  -l, --list              List current default settings and supported file managers.

Supported File Managers:
  thunar                  Thunar (XFCE file manager, xfce-base/thunar)
  nautilus                Nautilus (GNOME Files, gnome-base/nautilus)
  files                   Files (alias for GNOME Files / Nautilus)
  dolphy, dolphin         Dolphin (KDE Plasma file manager, kde-apps/dolphin)
  luciole                 Luciole (Wayland file manager, gui-apps/luciole)
  yazi                    Yazi (Terminal file manager, app-misc/yazi)

Behavior:
  - Validates that the selected file manager is installed before applying changes.
  - If not installed, prompts and installs the package using sudo emerge (or helper scripts).
  - Updates XDG default MIME handler (inode/directory & application/x-directory).
  - Updates ~/.config/hypr/UserConfigs/01-UserDefaults.conf ($files).
  - Configures ~/.config/xdg-desktop-portal/portals.conf:
      * luciole: sets org.freedesktop.impl.portal.FileChooser=luciole;gtk
      * others: ensures org.freedesktop.impl.portal.FileChooser=gtk

Examples:
  scripts/set-default-filemgr.sh --list
  scripts/set-default-filemgr.sh thunar
  scripts/set-default-filemgr.sh luciole
  scripts/set-default-filemgr.sh yazi
  scripts/set-default-filemgr.sh dolphy
EOF
}

# Resolve input string to canonical metadata
# Sets: CANONICAL_NAME, DISPLAY_NAME, BIN_NAME, PKG_ATOM, DESKTOP_FILE, HYPR_CMD
resolve_manager() {
  local input="$1"
  local norm
  norm="$(printf '%s' "$input" | tr '[:upper:]' '[:lower:]')"

  case "$norm" in
    thunar)
      CANONICAL_NAME="thunar"
      DISPLAY_NAME="Thunar"
      BIN_NAME="thunar"
      PKG_ATOM="xfce-base/thunar"
      DESKTOP_FILE="thunar.desktop"
      HYPR_CMD="thunar"
      ;;
    nautilus)
      CANONICAL_NAME="nautilus"
      DISPLAY_NAME="GNOME Files (Nautilus)"
      BIN_NAME="nautilus"
      PKG_ATOM="gnome-base/nautilus"
      DESKTOP_FILE="org.gnome.Nautilus.desktop"
      HYPR_CMD="nautilus"
      ;;
    files)
      CANONICAL_NAME="files"
      DISPLAY_NAME="Files (Nautilus)"
      BIN_NAME="nautilus"
      PKG_ATOM="gnome-base/nautilus"
      DESKTOP_FILE="org.gnome.Nautilus.desktop"
      HYPR_CMD="nautilus"
      ;;
    dolphy | dolphin)
      CANONICAL_NAME="dolphin"
      DISPLAY_NAME="Dolphin"
      BIN_NAME="dolphin"
      PKG_ATOM="kde-apps/dolphin"
      DESKTOP_FILE="org.kde.dolphin.desktop"
      HYPR_CMD="dolphin"
      ;;
    luciole)
      CANONICAL_NAME="luciole"
      DISPLAY_NAME="Luciole"
      BIN_NAME="luciole"
      PKG_ATOM="gui-apps/luciole"
      DESKTOP_FILE="org.luciole.Luciole.desktop"
      HYPR_CMD="luciole"
      ;;
    yazi)
      CANONICAL_NAME="yazi"
      DISPLAY_NAME="Yazi (Terminal File Manager)"
      BIN_NAME="yazi"
      PKG_ATOM="app-misc/yazi"
      DESKTOP_FILE="yazi.desktop"
      HYPR_CMD="kitty -e yazi"
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}

is_manager_installed() {
  local bin="$1"
  local pkg="$2"

  if have "$bin"; then
    return 0
  fi
  if pkg_installed "$pkg"; then
    return 0
  fi
  return 1
}

get_installed_version() {
  local bin="$1"
  local pkg="$2"

  if have "$bin"; then
    local v
    v="$("$bin" --version 2>/dev/null | head -n 1 || true)"
    if [ -n "$v" ]; then
      printf '%s\n' "$v"
      return 0
    fi
  fi

  if have qlist; then
    local qv
    qv="$(qlist -Iv "$pkg" 2>/dev/null | head -n 1 || true)"
    if [ -n "$qv" ]; then
      printf '%s\n' "$qv"
      return 0
    fi
  fi

  printf 'installed\n'
}

install_manager() {
  local canonical="$1"
  local pkg="$2"
  local bin="$3"

  step "Step 1: Installing ${pkg} for ${canonical}..."
  log_info "Package '${pkg}' is not currently installed. Proceeding with installation..."

  case "$canonical" in
    luciole)
      if [ -f "${SCRIPT_DIR}/install-luciole.sh" ]; then
        log_info "Using scripts/install-luciole.sh to install luciole..."
        sudo bash "${SCRIPT_DIR}/install-luciole.sh" -i
      else
        sudo emerge -av "$pkg"
      fi
      ;;
    yazi)
      if [ -f "${SCRIPT_DIR}/update-yazi.sh" ]; then
        log_info "Using scripts/update-yazi.sh to install yazi..."
        sudo bash "${SCRIPT_DIR}/update-yazi.sh" --install
      else
        sudo emerge -av "$pkg"
      fi
      ;;
    *)
      sudo emerge -av "$pkg"
      ;;
  esac

  if ! is_manager_installed "$bin" "$pkg"; then
    die "Installation completed but '${bin}' was not found. Cannot set as default."
  fi
  log_ok "Successfully verified '${bin}' is installed."
}

# Finds actual .desktop file if upstream uses an alternate name
find_desktop_file() {
  local requested="$1"
  local candidate

  for candidate in \
    "${TARGET_HOME}/.local/share/applications/${requested}" \
    "/usr/share/applications/${requested}" \
    "/usr/local/share/applications/${requested}"; do
    if [ -f "$candidate" ]; then
      printf '%s\n' "$requested"
      return 0
    fi
  done

  # Check known alternative filenames
  case "$requested" in
    org.gnome.Nautilus.desktop)
      if [ -f "/usr/share/applications/nautilus.desktop" ]; then
        printf 'nautilus.desktop\n'
        return 0
      fi
      ;;
    org.kde.dolphin.desktop)
      if [ -f "/usr/share/applications/dolphin.desktop" ]; then
        printf 'dolphin.desktop\n'
        return 0
      fi
      ;;
    org.luciole.Luciole.desktop)
      if [ -f "/usr/share/applications/luciole.desktop" ]; then
        printf 'luciole.desktop\n'
        return 0
      fi
      ;;
  esac

  printf '%s\n' "$requested"
}

ensure_yazi_desktop() {
  local user_apps="${TARGET_HOME}/.local/share/applications"
  local desktop="${user_apps}/yazi.desktop"

  if [ -f "/usr/share/applications/yazi.desktop" ] || [ -f "$desktop" ]; then
    return 0
  fi

  mkdir -p "$user_apps"
  cat <<'EOF' >"$desktop"
[Desktop Entry]
Type=Application
Name=Yazi
Comment=Blazing fast terminal file manager
Exec=kitty -e yazi %u
Icon=utilities-terminal
Terminal=false
MimeType=inode/directory;
Categories=System;FileTools;FileManager;
EOF
  chown_to_target_user "$desktop"
  log_ok "Created Yazi desktop entry at ${desktop}"
}

set_xdg_mime_default() {
  local desktop="$1"
  local mime_list="${TARGET_HOME}/.config/mimeapps.list"

  mkdir -p "$(dirname "$mime_list")"

  if have xdg-mime; then
    run_as_target_user xdg-mime default "$desktop" inode/directory 2>/dev/null || true
    run_as_target_user xdg-mime default "$desktop" application/x-directory 2>/dev/null || true
  fi

  # Explicitly ensure entries exist in ~/.config/mimeapps.list
  if [ ! -f "$mime_list" ]; then
    cat <<EOF >"$mime_list"
[Default Applications]
inode/directory=${desktop}
application/x-directory=${desktop}

[Added Associations]
inode/directory=${desktop};
application/x-directory=${desktop};
EOF
  else
    local tmp
    tmp="$(mktemp)"

    # Ensure [Default Applications] has the entries
    if grep -q '^\[Default Applications\]' "$mime_list"; then
      awk -v dt="$desktop" '
        BEGIN { in_def=0; done_inode=0; done_xdir=0 }
        /^\[Default Applications\]/ {
          in_def=1;
          print;
          next
        }
        /^\[/ && in_def {
          if (!done_inode) { print "inode/directory=" dt; done_inode=1 }
          if (!done_xdir) { print "application/x-directory=" dt; done_xdir=1 }
          in_def=0
        }
        in_def && /^inode\/directory=/ {
          print "inode/directory=" dt;
          done_inode=1;
          next
        }
        in_def && /^application\/x-directory=/ {
          print "application/x-directory=" dt;
          done_xdir=1;
          next
        }
        { print }
        END {
          if (in_def) {
            if (!done_inode) print "inode/directory=" dt
            if (!done_xdir) print "application/x-directory=" dt
          }
        }
      ' "$mime_list" >"$tmp"
    else
      cat "$mime_list" >"$tmp"
      printf '\n[Default Applications]\ninode/directory=%s\napplication/x-directory=%s\n' "$desktop" "$desktop" >>"$tmp"
    fi

    cat "$tmp" >"$mime_list"

    # Ensure [Added Associations] has the entries
    if grep -q '^\\[Added Associations\\]' "$mime_list"; then
      awk -v dt="$desktop" '
        BEGIN { in_add=0; done_inode=0; done_xdir=0 }
        /^\\[Added Associations\\]/ {
          in_add=1;
          print;
          next
        }
        /^\\[/ && in_add {
          if (!done_inode) { print "inode/directory=" dt ";"; done_inode=1 }
          if (!done_xdir) { print "application/x-directory=" dt ";"; done_xdir=1 }
          in_add=0
        }
        in_add && /^inode\\/directory=/ {
          if ($0 !~ dt) { sub(/=/, "=" dt ";") }
          print;
          done_inode=1;
          next
        }
        in_add && /^application\\/x-directory=/ {
          if ($0 !~ dt) { sub(/=/, "=" dt ";") }
          print;
          done_xdir=1;
          next
        }
        { print }
        END {
          if (in_add) {
            if (!done_inode) print "inode/directory=" dt ";"
            if (!done_xdir) print "application/x-directory=" dt ";"
          }
        }
      ' "$mime_list" >"$tmp"
      cat "$tmp" >"$mime_list"
    else
      printf '\n[Added Associations]\ninode/directory=%s;\napplication/x-directory=%s;\n' "$desktop" "$desktop" >>"$mime_list"
    fi

    rm -f "$tmp"
  fi

  chown_to_target_user "$mime_list"
  log_ok "Configured XDG default MIME handler -> ${desktop} in ${mime_list}"
}

set_hyprland_default() {
  local cmd="$1"
  local user_defaults="${TARGET_HOME}/.config/hypr/UserConfigs/01-UserDefaults.conf"

  if [ ! -f "$user_defaults" ]; then
    log_info "Hyprland config file not found: ${user_defaults} (skipping Hyprland update)"
    return 0
  fi

  local tmp
  tmp="$(mktemp)"

  # shellcheck disable=SC2016
  if grep -q '^[[:space:]]*\$files[[:space:]]*=' "$user_defaults"; then
    sed -E 's|^[[:space:]]*\$files[[:space:]]*=.*|$files = '"$cmd"' # File Manager|' "$user_defaults" >"$tmp"
  else
    cat "$user_defaults" >"$tmp"
    # shellcheck disable=SC2016
    printf '\n$files = %s # File Manager\n' "$cmd" >>"$tmp"
  fi

  cat "$tmp" >"$user_defaults"
  rm -f "$tmp"
  chown_to_target_user "$user_defaults"
  log_ok "Configured Hyprland default -> '\$files = ${cmd}' in ${user_defaults}"
}

set_portal_filechooser() {
  local manager="$1"
  local portal_conf="${TARGET_HOME}/.config/xdg-desktop-portal/portals.conf"
  local target_val="gtk"

  if [ "$manager" = "luciole" ]; then
    target_val="luciole;gtk"
  fi

  mkdir -p "$(dirname "$portal_conf")"

  if [ ! -f "$portal_conf" ]; then
    cat <<EOF >"$portal_conf"
[preferred]
default=gtk
org.freedesktop.impl.portal.FileChooser=${target_val}
EOF
  else
    local tmp
    tmp="$(mktemp)"

    if grep -q '^org\.freedesktop\.impl\.portal\.FileChooser=' "$portal_conf"; then
      sed -E "s|^org\.freedesktop\.impl\.portal\.FileChooser=.*|org.freedesktop.impl.portal.FileChooser=${target_val}|" "$portal_conf" >"$tmp"
    elif grep -q '^\[preferred\]' "$portal_conf"; then
      awk -v fc="org.freedesktop.impl.portal.FileChooser=${target_val}" '
        /^\[preferred\]/ { print; print fc; next }
        { print }
      ' "$portal_conf" >"$tmp"
    else
      printf '[preferred]\norg.freedesktop.impl.portal.FileChooser=%s\n\n' "$target_val" >"$tmp"
      cat "$portal_conf" >>"$tmp"
    fi

    cat "$tmp" >"$portal_conf"
    rm -f "$tmp"
  fi

  chown_to_target_user "$portal_conf"
  log_ok "Configured portal FileChooser -> ${target_val} in ${portal_conf}"
}

show_list() {
  step "Current Default File Manager Settings"

  # 1. XDG MIME
  local xdg_curr="unknown"
  local mime_list="${TARGET_HOME}/.config/mimeapps.list"
  if have xdg-mime; then
    xdg_curr="$(run_as_target_user xdg-mime query default inode/directory 2>/dev/null || true)"
  fi
  if [ -z "$xdg_curr" ] && [ -f "$mime_list" ]; then
    xdg_curr="$(awk -F= '/^inode\/directory=/ {print $2; exit}' "$mime_list" 2>/dev/null || true)"
  fi
  [ -n "$xdg_curr" ] || xdg_curr="not set"
  printf '  %s XDG MIME (inode/directory):    %s%s%s\n' "$ICON_INFO" "$C_CYAN" "$xdg_curr" "$C_RESET"

  # 2. Hyprland
  local hypr_curr="not configured"
  local user_defaults="${TARGET_HOME}/.config/hypr/UserConfigs/01-UserDefaults.conf"
  if [ -f "$user_defaults" ]; then
    # shellcheck disable=SC2016
    hypr_curr="$(grep '^[[:space:]]*\$files[[:space:]]*=' "$user_defaults" | head -n 1 | sed -E 's/^[[:space:]]*\$files[[:space:]]*=[[:space:]]*([^#]*).*/\1/' | xargs || true)"
    [ -n "$hypr_curr" ] || hypr_curr="not set"
  fi
  # shellcheck disable=SC2016
  printf '  %s Hyprland ($files):             %s%s%s\n' "$ICON_INFO" "$C_CYAN" "$hypr_curr" "$C_RESET"

  # 3. Portal FileChooser
  local portal_curr="default (gtk)"
  local portal_conf="${TARGET_HOME}/.config/xdg-desktop-portal/portals.conf"
  if [ -f "$portal_conf" ]; then
    local p_val
    p_val="$(awk -F= '/^org\.freedesktop\.impl\.portal\.FileChooser=/ {print $2; exit}' "$portal_conf" 2>/dev/null || true)"
    if [ -n "$p_val" ]; then
      portal_curr="$p_val"
    fi
  fi
  printf '  %s Portal FileChooser:             %s%s%s\n' "$ICON_INFO" "$C_CYAN" "$portal_curr" "$C_RESET"

  step "Supported File Managers"
  local m pkg bin dt icon status_str active_mark
  for m in thunar nautilus files dolphy luciole yazi; do
    resolve_manager "$m"
    pkg="$PKG_ATOM"
    bin="$BIN_NAME"
    dt="$DESKTOP_FILE"

    if is_manager_installed "$bin" "$pkg"; then
      icon="$ICON_OK"
      local ver
      ver="$(get_installed_version "$bin" "$pkg")"
      status_str="${C_GREEN}Installed${C_RESET} (${ver})"
    else
      icon="$ICON_WARN"
      status_str="${C_YELLOW}Not installed${C_RESET} (${pkg})"
    fi

    active_mark=""
    if [ "$xdg_curr" = "$dt" ] || [ "$xdg_curr" = "$bin.desktop" ] || [ "$hypr_curr" = "$bin" ] || [ "$hypr_curr" = "$HYPR_CMD" ]; then
      active_mark=" ${C_BOLD}${C_GREEN}[CURRENT DEFAULT]${C_RESET}"
    fi

    printf '  %s %-8s %-28s %b%b\n' "$icon" "$m" "(${pkg})" "$status_str" "$active_mark"
  done
}

main() {
  local target_manager=""

  while [ $# -gt 0 ]; do
    case "$1" in
      -h | --help)
        print_usage
        exit 0
        ;;
      -l | --list)
        show_list
        exit 0
        ;;
      -*)
        log_err "Unknown option: $1"
        printf '\n' >&2
        print_usage >&2
        exit 2
        ;;
      *)
        if [ -n "$target_manager" ]; then
          die "Multiple file managers specified: '${target_manager}' and '$1'."
        fi
        target_manager="$1"
        shift
        ;;
    esac
  done

  if [ -z "$target_manager" ]; then
    show_list
    printf '\n'
    print_usage
    exit 0
  fi

  if ! resolve_manager "$target_manager"; then
    die "Unsupported file manager: '${target_manager}'. Run with --help or --list to see supported options."
  fi

  step "Configuring default file manager: ${DISPLAY_NAME}"
  log_info "Target user: ${TARGET_USER} (${TARGET_HOME})"

  # Validate installation; install with sudo if missing
  if ! is_manager_installed "$BIN_NAME" "$PKG_ATOM"; then
    log_warn "${DISPLAY_NAME} is not installed on this system."
    install_manager "$CANONICAL_NAME" "$PKG_ATOM" "$BIN_NAME"
  else
    log_ok "${DISPLAY_NAME} is already installed."
  fi

  # Extra preparation for yazi terminal desktop file
  if [ "$CANONICAL_NAME" = "yazi" ]; then
    ensure_yazi_desktop
  fi

  local actual_desktop
  actual_desktop="$(find_desktop_file "$DESKTOP_FILE")"

  step "Step 2: Applying default file manager settings..."
  set_xdg_mime_default "$actual_desktop"
  set_hyprland_default "$HYPR_CMD"
  set_portal_filechooser "$CANONICAL_NAME"

  step "Default file manager updated successfully!"
  log_ok "Active manager:    ${DISPLAY_NAME}"
  log_ok "Desktop entry:     ${actual_desktop}"
  log_ok "Hyprland command:  ${HYPR_CMD}"
  if [ "$CANONICAL_NAME" = "luciole" ]; then
    log_ok "Portal chooser:    luciole;gtk"
  else
    log_ok "Portal chooser:    gtk"
  fi
}

main "$@"
