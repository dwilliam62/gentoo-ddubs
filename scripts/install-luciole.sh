#!/usr/bin/env bash
# ==============================================================================
# Script: install-luciole.sh
# Description: Installs, configures, checks status, or uninstalls gui-apps/luciole
#              (Wayland file manager) from the GURU overlay on Gentoo Linux.
#              Supports stable release (~amd64) and daily/live builds (**).
# ==============================================================================

set -euo pipefail

readonly PKG_ATOM="gui-apps/luciole"
readonly PKG_LIVE_ATOM="=gui-apps/luciole-9999"
readonly GURU_REPO_NAME="guru"
readonly KEYWORDS_BASE="/etc/portage/package.accept_keywords"

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

print_usage() {
  cat <<'EOF'
Usage:
  install-luciole.sh [OPTIONS]

Options:
  -h, --help            Show this help text and exit.
  -i, --install-stable  Install or update the stable release (~amd64).
  -d, --daily-build     Install or update the daily/live build (=gui-apps/luciole-9999, **).
  -s, --status          Display installation, overlay, and keyword configuration status.
  -u, --uninstall       Uninstall gui-apps/luciole and remove keyword configuration.

Default:
  When invoked with no arguments, displays current status followed by usage.

Examples:
  install-luciole.sh --status
  install-luciole.sh -i
  install-luciole.sh -d
  install-luciole.sh -u
EOF
}

get_keyword_target() {
  if [ -d "$KEYWORDS_BASE" ]; then
    printf '%s/luciole\n' "$KEYWORDS_BASE"
  else
    printf '%s\n' "$KEYWORDS_BASE"
  fi
}

is_guru_enabled() {
  if have portageq; then
    local repo_path
    repo_path="$(portageq get_repo_path / "$GURU_REPO_NAME" 2>/dev/null || true)"
    if [ -n "$repo_path" ] && [ -d "$repo_path" ]; then
      return 0
    fi
  fi

  if have eselect; then
    if eselect repository list -i 2>/dev/null | grep -E -q "(^|[[:space:]])${GURU_REPO_NAME}([[:space:]]|\\*)"; then
      return 0
    fi
    if eselect repository list 2>/dev/null | awk '/\*/ {print $2}' | grep -qx "$GURU_REPO_NAME"; then
      return 0
    fi
  fi

  if [ -d "/var/db/repos/${GURU_REPO_NAME}" ]; then
    return 0
  fi

  return 1
}

ensure_guru_enabled() {
  if is_guru_enabled; then
    log_ok "GURU overlay is already enabled."
    return 0
  fi

  step "Enabling GURU overlay repository..."
  if ! have eselect || ! eselect repository list >/dev/null 2>&1; then
    log_info "Installing app-eselect/eselect-repository..."
    emerge --oneshot --noreplace app-eselect/eselect-repository \
      || die "Failed to install app-eselect/eselect-repository."
  fi

  log_info "Enabling GURU repository via eselect..."
  eselect repository enable "$GURU_REPO_NAME" \
    || die "Failed to enable '${GURU_REPO_NAME}' repository."
  log_ok "GURU overlay enabled."

  log_info "Syncing GURU overlay metadata..."
  if have emaint; then
    emaint sync -r "$GURU_REPO_NAME" || log_warn "emaint sync -r ${GURU_REPO_NAME} failed; continuing..."
  else
    emerge --sync "$GURU_REPO_NAME" || log_warn "emerge --sync ${GURU_REPO_NAME} failed; continuing..."
  fi
  log_ok "GURU overlay synced."
}

get_current_keyword_state() {
  local kw_file
  kw_file="$(get_keyword_target)"
  if [ ! -e "$kw_file" ] && [ -d "$KEYWORDS_BASE" ]; then
    printf 'not configured\n'
    return 0
  fi

  local line
  line="$(grep -E "(^|[[:space:]])${PKG_ATOM}([[:space:]]|$)" "$kw_file" 2>/dev/null | grep -v '^[[:space:]]*#' | head -n 1 || true)"
  if [ -z "$line" ]; then
    printf 'not configured\n'
  elif [[ "$line" =~ \*\* ]]; then
    printf 'daily build (**)\n'
  elif [[ "$line" =~ ~amd64 ]]; then
    printf 'stable (~amd64)\n'
  else
    printf 'custom (%s)\n' "$line"
  fi
}

configure_keywords() {
  local mode="$1" # "stable" or "daily"
  local target
  target="$(get_keyword_target)"

  local content
  if [ "$mode" = "stable" ]; then
    content="${PKG_ATOM} ~amd64"
  else
    content="${PKG_ATOM} **"
  fi

  if [ -d "$KEYWORDS_BASE" ]; then
    mkdir -p "$KEYWORDS_BASE"
    printf '%s\n' "$content" | portage_write_file "$target"
    log_ok "Configured keyword in ${target}: ${content}"
  else
    mkdir -p "$(dirname "$target")"
    touch "$target"
    local tmp
    tmp="$(mktemp)"
    grep -v -E "(^|[[:space:]])${PKG_ATOM}([[:space:]]|$)" "$target" >"$tmp" || true
    printf '%s\n' "$content" >>"$tmp"
    portage_backup_file "$target"
    cat "$tmp" >"$target"
    rm -f "$tmp"
    log_ok "Configured keyword in ${target}: ${content}"
  fi
}

remove_keywords() {
  local target
  target="$(get_keyword_target)"

  if [ -d "$KEYWORDS_BASE" ]; then
    if [ -f "$target" ]; then
      portage_backup_file "$target"
      rm -f "$target"
      log_ok "Removed ${target}."
    else
      log_info "Keyword file ${target} not present; nothing to remove."
    fi
  elif [ -f "$target" ]; then
    if grep -q -E "(^|[[:space:]])${PKG_ATOM}([[:space:]]|$)" "$target"; then
      portage_backup_file "$target"
      local tmp
      tmp="$(mktemp)"
      grep -v -E "(^|[[:space:]])${PKG_ATOM}([[:space:]]|$)" "$target" >"$tmp" || true
      cat "$tmp" >"$target"
      rm -f "$tmp"
      log_ok "Removed ${PKG_ATOM} keyword entries from ${target}."
    else
      log_info "No ${PKG_ATOM} keyword entries found in ${target}."
    fi
  fi
}

show_status() {
  step "Luciole Installation & Environment Status"

  if have luciole; then
    local bin_path ver
    bin_path="$(command -v luciole)"
    ver="$(luciole -v 2>/dev/null || luciole --version 2>/dev/null || true)"
    [ -n "$ver" ] || ver="unknown version"
    printf '  %s Binary:       %s%s%s (%s)\n' "$ICON_OK" "$C_GREEN" "$bin_path" "$C_RESET" "$ver"
  else
    printf '  %s Binary:       %snot found in PATH%s\n' "$ICON_INFO" "$C_YELLOW" "$C_RESET"
  fi

  local cpv=""
  if have portageq; then
    cpv="$(portageq match / "$PKG_ATOM" 2>/dev/null | tail -n 1 || true)"
  elif have qlist; then
    cpv="$(qlist -Iv "$PKG_ATOM" 2>/dev/null | tail -n 1 || true)"
  fi
  if [ -n "$cpv" ]; then
    printf '  %s Package:      %s%s%s (installed)\n' "$ICON_OK" "$C_GREEN" "$cpv" "$C_RESET"
  else
    printf '  %s Package:      %snot installed via Portage%s\n' "$ICON_INFO" "$C_YELLOW" "$C_RESET"
  fi

  local guru_path=""
  if is_guru_enabled; then
    if have portageq; then
      guru_path="$(portageq get_repo_path / "$GURU_REPO_NAME" 2>/dev/null || true)"
    fi
    [ -n "$guru_path" ] || guru_path="/var/db/repos/${GURU_REPO_NAME}"
    printf '  %s GURU overlay: %senabled%s (%s)\n' "$ICON_OK" "$C_GREEN" "$C_RESET" "$guru_path"
  else
    printf '  %s GURU overlay: %snot enabled%s\n' "$ICON_WARN" "$C_RED" "$C_RESET"
  fi

  local kw_state kw_file
  kw_state="$(get_current_keyword_state)"
  kw_file="$(get_keyword_target)"
  case "$kw_state" in
    stable*)
      printf '  %s Keywords:     %s%s%s (%s)\n' "$ICON_OK" "$C_GREEN" "$kw_state" "$C_RESET" "$kw_file"
      ;;
    daily*)
      printf '  %s Keywords:     %s%s%s (%s)\n' "$ICON_OK" "$C_CYAN" "$kw_state" "$C_RESET" "$kw_file"
      ;;
    "not configured")
      printf '  %s Keywords:     %s%s%s\n' "$ICON_INFO" "$C_YELLOW" "$kw_state" "$C_RESET"
      ;;
    *)
      printf '  %s Keywords:     %s%s%s (%s)\n' "$ICON_WARN" "$C_YELLOW" "$kw_state" "$C_RESET" "$kw_file"
      ;;
  esac
}

install_luciole() {
  local mode="$1"
  shift
  need_root "$@"
  require_cmd emerge

  step "Step 1: Checking GURU overlay repository..."
  ensure_guru_enabled

  # Check if ebuilds are present locally; if not, sync GURU
  if [ ! -d "/var/db/repos/${GURU_REPO_NAME}/${PKG_ATOM}" ]; then
    log_warn "${PKG_ATOM} not found in local GURU repository; syncing..."
    if have emaint; then
      emaint sync -r "$GURU_REPO_NAME" || log_warn "emaint sync failed; attempting emerge anyway..."
    else
      emerge --sync "$GURU_REPO_NAME" || log_warn "emerge --sync failed; attempting emerge anyway..."
    fi
  fi

  step "Step 2: Configuring Portage keywords for ${mode}..."
  configure_keywords "$mode"

  local target_atom="$PKG_ATOM"
  if [ "$mode" = "daily" ]; then
    target_atom="$PKG_LIVE_ATOM"
  fi

  step "Step 3: Emerging ${target_atom} (${mode})..."
  local emerge_opts=("-v")
  if [ -t 0 ]; then
    emerge_opts=("-av")
  fi

  log_info "Running: emerge ${emerge_opts[*]} ${target_atom}"
  if emerge "${emerge_opts[@]}" "$target_atom"; then
    log_ok "Successfully emerged ${target_atom}."
  else
    die "Failed to emerge ${target_atom}."
  fi

  step "Step 4: Verifying installation..."
  if have luciole; then
    local bin_path ver
    bin_path="$(command -v luciole)"
    ver="$(luciole -v 2>/dev/null || luciole --version 2>/dev/null || true)"
    log_ok "Luciole is installed at ${bin_path} (${ver})."
  else
    log_warn "Binary 'luciole' was not found in PATH."
  fi
}

uninstall_luciole() {
  need_root "$@"
  require_cmd emerge

  step "Step 1: Checking current installation..."
  if pkg_installed "$PKG_ATOM"; then
    log_info "Unmerging ${PKG_ATOM}..."
    local unmerge_opts=()
    if [ ! -t 0 ]; then
      unmerge_opts=("--ask=n")
    fi
    if emerge --unmerge "${unmerge_opts[@]}" "$PKG_ATOM"; then
      log_ok "Successfully unmerged ${PKG_ATOM}."
    else
      die "Failed to unmerge ${PKG_ATOM}."
    fi
  else
    log_info "${PKG_ATOM} is not installed via Portage."
  fi

  step "Step 2: Cleaning up Portage keyword configuration..."
  remove_keywords

  step "Step 3: Verifying uninstallation..."
  if ! pkg_installed "$PKG_ATOM" && ! have luciole; then
    log_ok "Luciole uninstallation complete!"
  else
    log_warn "Luciole binary or package remnants may still be present on the system."
  fi
}

main() {
  local action=""

  for arg in "$@"; do
    case "$arg" in
      -h | --help)
        print_usage
        exit 0
        ;;
      -i | --install-stable)
        if [ -n "$action" ] && [ "$action" != "install-stable" ]; then
          die "Conflicting options specified: cannot combine '${action}' with '$arg'."
        fi
        action="install-stable"
        ;;
      -d | --daily-build)
        if [ -n "$action" ] && [ "$action" != "daily-build" ]; then
          die "Conflicting options specified: cannot combine '${action}' with '$arg'."
        fi
        action="daily-build"
        ;;
      -s | --status)
        if [ -n "$action" ] && [ "$action" != "status" ]; then
          die "Conflicting options specified: cannot combine '${action}' with '$arg'."
        fi
        action="status"
        ;;
      -u | --uninstall)
        if [ -n "$action" ] && [ "$action" != "uninstall" ]; then
          die "Conflicting options specified: cannot combine '${action}' with '$arg'."
        fi
        action="uninstall"
        ;;
      *)
        log_err "Unknown argument: $arg"
        printf '\n' >&2
        print_usage >&2
        exit 2
        ;;
    esac
  done

  case "$action" in
    install-stable)
      install_luciole "stable" "$@"
      ;;
    daily-build)
      install_luciole "daily" "$@"
      ;;
    uninstall)
      uninstall_luciole "$@"
      ;;
    status)
      show_status
      ;;
    "")
      show_status
      printf '\n'
      print_usage
      ;;
  esac
}

main "$@"
