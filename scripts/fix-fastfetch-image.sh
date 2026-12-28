#!/usr/bin/env bash
# ==============================================================================
# Script: fix-fastfetch-image.sh
#
# Gentoo-local fix for fastfetch image logos.
#
# Symptom
#   An image logo config (for example "logo": { "type": "kitty-direct" }) fails:
#
#     JsonConfig Error (logo.type): Image logo types are not supported because
#       Fastfetch was built without image logo support
#
# Cause
#   app-misc/fastfetch-2.70.0 gates image logo support on the imagemagick USE
#   flag: -DENABLE_IMAGE_LOGO=$(usex imagemagick). When an update rebuilds
#   fastfetch without that flag (autounmask flags are not kept in @world), the
#   binary is built without any image logo backend. Newer ebuilds (2.72+)
#   always pass -DENABLE_IMAGE_LOGO=yes, so the flag is harmless there.
#
# Fix
#   Write app-misc/fastfetch imagemagick to /etc/portage/package.use/fastfetch,
#   rebuild fastfetch, and verify that a kitty-direct logo is accepted.
#
# Usage
#   sudo scripts/fix-fastfetch-image.sh           apply the fix and rebuild
#        scripts/fix-fastfetch-image.sh --check   report status, change nothing
#        scripts/fix-fastfetch-image.sh --help    show this help
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

FASTFETCH_ATOM="app-misc/fastfetch"
FASTFETCH_FLAG="imagemagick"
PACKAGE_USE_BASE="/etc/portage/package.use"

usage() {
  cat <<'EOF'
Usage: fix-fastfetch-image.sh [OPTIONS]

Fix "Image logo types are not supported because Fastfetch was built without
image logo support" on Gentoo by enabling the imagemagick USE flag for
app-misc/fastfetch, rebuilding it, and verifying a kitty-direct logo works.

Options:
  --check   Report installed USE flags and package.use state, change nothing
  -h, --help  Show this help and exit

Run without options as root (or with sudo) to apply the fix.
EOF
}

installed_use() {
  local f
  for f in /var/db/pkg/app-misc/fastfetch-*/USE; do
    [ -r "$f" ] || continue
    cat "$f"
    return 0
  done
  return 1
}

image_support_enabled() {
  local flags
  flags="$(installed_use)" || return 1
  case " ${flags} " in
    *" ${FASTFETCH_FLAG} "*) return 0 ;;
    *) return 1 ;;
  esac
}

package_use_configured() {
  local pattern='^[[:space:]]*app-misc/fastfetch(:[0-9]+)?[[:space:]]+([^#]*[[:space:]])?imagemagick([[:space:]]|$)'
  if [ -d "$PACKAGE_USE_BASE" ]; then
    grep -Eqs "$pattern" "$PACKAGE_USE_BASE"/* 2>/dev/null
  elif [ -r "$PACKAGE_USE_BASE" ]; then
    grep -Eqs "$pattern" "$PACKAGE_USE_BASE"
  else
    return 1
  fi
}

# Directory layout gets a dedicated managed snippet. A single-file layout only
# gets missing lines appended, so host entries are never overwritten.
write_package_use() {
  local content target line
  content="$(cat)"

  if [ ! -e "$PACKAGE_USE_BASE" ]; then
    mkdir -p "$PACKAGE_USE_BASE"
  fi

  if [ -d "$PACKAGE_USE_BASE" ]; then
    target="${PACKAGE_USE_BASE}/fastfetch"
    warn_drift_from_managed "$target" "$content"
    printf '%s\n' "$content" | portage_write_file "$target"
    return 0
  fi

  target="$PACKAGE_USE_BASE"
  log_warn "${PACKAGE_USE_BASE} is a single file; appending missing entries instead of overwriting it."
  while IFS= read -r line; do
    case "$line" in
      '' | '#'*) continue ;;
    esac
    if grep -qxF -- "$line" "$target" 2>/dev/null; then
      log_info "  already present: ${line}"
    else
      printf '%s\n' "$line" >> "$target"
      log_ok "  appended: ${line}"
    fi
  done <<< "$content"
}

# A valid 1x1 PNG lets fastfetch parse and load an image logo without a
# terminal: the old binary aborts on logo.type before drawing anything.
verify_logo_support() {
  local tmp png
  tmp="$(mktemp -d)"
  png="${tmp}/logo.png"
  printf '%s' 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==' |
    base64 -d >"$png" || true

  if fastfetch --logo-type kitty-direct --logo "$png" -s none >/dev/null 2>"${tmp}/err"; then
    rm -rf "$tmp"
    return 0
  fi
  cat "${tmp}/err" >&2
  rm -rf "$tmp"
  return 1
}

status() {
  local version
  version="$(ls -d /var/db/pkg/app-misc/fastfetch-* 2>/dev/null | sed -n 's#.*/fastfetch-##p' | head -n1)"
  if [ -z "$version" ]; then
    die "${FASTFETCH_ATOM} is not installed"
  fi
  say "fastfetch version:        ${version}"
  if image_support_enabled; then
    say "installed USE:            image logos enabled (${FASTFETCH_FLAG})"
  else
    log_warn "installed USE:            image logos DISABLED (${FASTFETCH_FLAG} missing)"
  fi
  if package_use_configured; then
    say "package.use:              ${FASTFETCH_ATOM} ${FASTFETCH_FLAG} configured"
  else
    log_warn "package.use:              ${FASTFETCH_ATOM} ${FASTFETCH_FLAG} not configured"
  fi
}

main() {
  case "${1:-}" in
    -h | --help)
      usage
      ;;
    --check)
      status
      image_support_enabled
      ;;
    "")
      need_root "$@"
      require_cmd emerge fastfetch
      installed_use >/dev/null || die "${FASTFETCH_ATOM} is not installed"

      step "Step 1: Enabling image logo support in ${PACKAGE_USE_BASE}"
      write_package_use <<'EOF'
# fastfetch image logo support (kitty, kitty-direct, iterm, sixel, ...).
# The 2.70.0 ebuild sets -DENABLE_IMAGE_LOGO=$(usex imagemagick); without this
# flag fastfetch aborts with:
#   JsonConfig Error (logo.type): Image logo types are not supported because
#   Fastfetch was built without image logo support
# Newer ebuilds (2.72+) always enable image logos; the flag is harmless there.
app-misc/fastfetch imagemagick
EOF

      step "Step 2: Rebuilding ${FASTFETCH_ATOM}"
      emerge --oneshot --ask=n "$FASTFETCH_ATOM" ||
        die "emerge failed for ${FASTFETCH_ATOM}"

      step "Step 3: Verifying image logo support"
      if image_support_enabled && verify_logo_support; then
        log_ok "fastfetch accepted a kitty-direct image logo"
        say "Verify in your desktop terminal with: fastfetch"
      else
        die "fastfetch still does not support image logos (check emerge output above)"
      fi
      ;;
    *)
      die "unknown argument: $1 (try --help)"
      ;;
  esac
}

main "$@"
