#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

# Keep the historical [after-kernel-update] tag on every line.
log() { log_info "[after-kernel-update] $*"; }
warn() { log_warn "[after-kernel-update] $*"; }
CHECK_ONLY=false
CHECK_FAILURES=0
fail() {
  # In check mode a failed condition is reported and counted instead of
  # aborting, so one run can list every problem.
  if [ "$CHECK_ONLY" = true ]; then
    log_err "[after-kernel-update] CHECK FAILED: $*"
    CHECK_FAILURES=$((CHECK_FAILURES + 1))
    return 0
  fi
  log_err "[after-kernel-update] ERROR: $*"
  exit 1
}

print_usage() {
  cat <<'EOF'
Usage: after-kernel-update.sh [--check]

  -c, --check, --dry-run  Report what a run would prune, verify the newest
                          kernel artifacts and the GRUB reference, and exit
                          non-zero if anything is wrong. Changes nothing and
                          does not require root.
  -h, --help              Show this help and exit.
EOF
}

for arg in "$@"; do
  case "$arg" in
    -c | --check | --dry-run) CHECK_ONLY=true ;;
    -h | --help)
      print_usage
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n\n' "$arg" >&2
      print_usage >&2
      exit 2
      ;;
  esac
done

# installkernel may write kernel-<ver> or vmlinuz-<ver>; both are supported.
kernel_image_paths() {
  find /boot -maxdepth 1 -type f \( -name 'kernel-*' -o -name 'vmlinuz-*' \) -printf '%p\n' 2>/dev/null \
    | sort -V
}

kernel_version_from_path() {
  basename -- "$1" | sed -E 's/^(kernel|vmlinuz)-//'
}

prune_kernels_missing_modules() {
  local running_version version
  running_version="$(uname -r)"

  while IFS= read -r kernel_path; do
    version="$(kernel_version_from_path "$kernel_path")"
    [ -n "$version" ] || continue

    if [ "$version" = "$running_version" ]; then
      continue
    fi

    if [ ! -d "/lib/modules/${version}" ]; then
      log "Removing kernel ${version} from /boot (missing /lib/modules/${version})..."
      rm -f "/boot/kernel-${version}" "/boot/vmlinuz-${version}" "/boot/initramfs-${version}.img"
    fi
  done < <(kernel_image_paths)
}
latest_boot_kernel_version() {
  local image
  while IFS= read -r image; do
    kernel_version_from_path "$image"
  done < <(kernel_image_paths) \
    | sort -V \
    | tail -n 1
}

verify_latest_kernel_artifacts() {
  local latest="$1"
  [[ -n "$latest" ]] || fail "No kernel images (kernel-* or vmlinuz-*) found in /boot after cleanup."
  # In check mode fail() returns, so stop here instead of reporting follow-on
  # misses that exist only because there is no version to test.
  [ -n "$latest" ] || return 0

  if [[ ! -f "/boot/kernel-${latest}" && ! -f "/boot/vmlinuz-${latest}" ]]; then
    fail "Missing /boot/kernel-${latest} or /boot/vmlinuz-${latest}"
  fi
  if [[ ! -f "/boot/initramfs-${latest}.img" ]]; then
    fail "Missing /boot/initramfs-${latest}.img"
  fi
  if [[ ! -d "/lib/modules/${latest}" ]]; then
    fail "Missing /lib/modules/${latest}"
  fi

  if [[ ! -d "/usr/src/linux-${latest}" ]]; then
    warn "Missing /usr/src/linux-${latest}; source symlink cannot be updated automatically."
  fi
}

ensure_linux_symlink_matches_latest() {
  local latest="$1"
  local latest_source="/usr/src/linux-${latest}"
  local current_target

  if [[ ! -d "$latest_source" ]]; then
    return 0
  fi

  current_target="$(readlink /usr/src/linux 2>/dev/null || true)"
  if [[ "$current_target" != "linux-${latest}" && "$current_target" != "/usr/src/linux-${latest}" ]]; then
    ln -sfn "linux-${latest}" /usr/src/linux
    log "Updated /usr/src/linux -> linux-${latest}"
  fi
}

verify_grub_cfg_contains_latest() {
  local latest="$1"
  [[ -f /boot/grub/grub.cfg ]] || fail "Missing /boot/grub/grub.cfg after grub-mkconfig"

  # Match the exact image name, not a bare "-$latest" (which could hit an
  # unrelated string such as a distro or module path).
  if ! grep -Fq "kernel-${latest}" /boot/grub/grub.cfg &&
    ! grep -Fq "vmlinuz-${latest}" /boot/grub/grub.cfg; then
    fail "grub.cfg does not reference kernel-${latest} or vmlinuz-${latest}"
  fi
}

if [[ ${EUID:-$(id -u)} -ne 0 ]] && [ "$CHECK_ONLY" = false ]; then
  fail "must be run as root"
fi

if ! command -v eclean-kernel >/dev/null 2>&1; then
  if [ "$CHECK_ONLY" = true ]; then
    warn "eclean-kernel not found in PATH; a real run would fail until app-admin/eclean-kernel is installed."
  else
    fail "eclean-kernel not found in PATH (install app-admin/eclean-kernel)"
  fi
fi
KEEP_KERNELS="${KEEP_KERNELS:-2}"

if ! [[ "$KEEP_KERNELS" =~ ^[0-9]+$ ]] || [[ "$KEEP_KERNELS" -lt 1 ]]; then
  fail "KEEP_KERNELS must be a positive integer (got: $KEEP_KERNELS)"
fi

detect_eclean_layout() {
  local configured_layout
  configured_layout="$(
    awk -F= '
      /^[[:space:]]*layout[[:space:]]*=/ {
        gsub(/[[:space:]]/, "", $2)
        print tolower($2)
        exit
      }
    ' /etc/kernel/install.conf 2>/dev/null || true
  )"

  case "$configured_layout" in
    grub|compat|std)
      printf 'std\n'
      ;;
    bls|blspec)
      printf 'blspec\n'
      ;;
    auto|'')
      printf 'auto\n'
      ;;
    *)
      warn "Unknown layout '$configured_layout' in /etc/kernel/install.conf; falling back to auto"
      printf 'auto\n'
      ;;
  esac
}

eclean_layout="$(detect_eclean_layout)"

if [ "$CHECK_ONLY" = true ]; then
  step "Check mode: reporting only (nothing is pruned or regenerated)"
  # /boot is commonly 0700 root, so a non-root check cannot see the images.
  if [ ! -r /boot ]; then
    log_err "[after-kernel-update] Cannot read /boot as $(id -un); re-run with sudo to check kernel artifacts."
    exit 2
  fi
  log "Running kernel:   $(uname -r)"
  log "eclean layout:    ${eclean_layout}"
  log "Kernels to keep:  ${KEEP_KERNELS}"

  if kernel_image_paths | grep -q .; then
    log "Kernel images in /boot (image -> parsed version):"
    while IFS= read -r image; do
      printf '    %s -> %s\n' "$(basename -- "$image")" "$(kernel_version_from_path "$image")"
    done < <(kernel_image_paths)
  else
    warn "No kernel-*/vmlinuz-* images found in /boot."
  fi

  # The decisions prune_kernels_missing_modules() would take, without deleting.
  while IFS= read -r image; do
    version="$(kernel_version_from_path "$image")"
    [ -n "$version" ] || continue
    [ "$version" = "$(uname -r)" ] && continue
    if [ ! -d "/lib/modules/${version}" ]; then
      warn "Would remove $(basename -- "$image") (missing /lib/modules/${version})"
    fi
  done < <(kernel_image_paths)

  latest_kernel="$(latest_boot_kernel_version)"
  log "Newest kernel:    ${latest_kernel:-none}"
  verify_latest_kernel_artifacts "$latest_kernel"

  current_target="$(readlink /usr/src/linux 2>/dev/null || true)"
  if [[ -n "$latest_kernel" && -d "/usr/src/linux-${latest_kernel}" ]] &&
    [[ "$current_target" != "linux-${latest_kernel}" && "$current_target" != "/usr/src/linux-${latest_kernel}" ]]; then
    warn "Would repoint /usr/src/linux to linux-${latest_kernel} (currently ${current_target:-unset})"
  fi

  if [ "$eclean_layout" = "blspec" ]; then
    log "BLS layout: no GRUB config to verify."
  elif [[ -f /boot/grub/grub.cfg ]]; then
    verify_grub_cfg_contains_latest "$latest_kernel"
  else
    warn "Missing /boot/grub/grub.cfg; a real run would regenerate it."
  fi

  printf '\n'
  if [ "$CHECK_FAILURES" -eq 0 ]; then
    log "Check complete: no problems found."
    exit 0
  fi
  log_err "[after-kernel-update] Check complete with ${CHECK_FAILURES} problem(s)."
  exit 1
fi

# eclean-kernel imports dev-python/zstandard to read a zstd-compressed initramfs,
# and that extension links the system libzstd. After app-arch/zstd is upgraded
# the extension still calls symbols the new library dropped (zstd 1.6.0 removed
# ZSTD_copyCCtx), so the import fails and eclean-kernel aborts with:
#   ImportError: .../_cffi...so: undefined symbol: ZSTD_copyCCtx
# Prints the ImportError line and returns 0 when the import is broken.
zstandard_import_error() {
  local err
  err="$(python3 -c 'import zstandard' 2>&1)" && return 1
  printf '%s\n' "$err" | tail -n 1
}

# True when the zstandard module is installed at all, so a host whose
# eclean-kernel was built without the zstd USE flag is left untouched.
zstandard_installed() {
  python3 -c 'import importlib.util, sys; sys.exit(0 if importlib.util.find_spec("zstandard") else 1)' >/dev/null 2>&1
}

# Rebuilds dev-python/zstandard in place when its extension no longer matches
# the installed libzstd. Built from source on purpose: a binhost package can
# have been built against the previous libzstd and keep the stale symbol.
repair_zstandard_if_broken() {
  local err
  command -v python3 >/dev/null 2>&1 || return 0
  zstandard_installed || return 0
  err="$(zstandard_import_error)" || return 0
  warn "dev-python/zstandard cannot be imported, so zstd initramfs cannot be read: ${err}"

  if ! command -v emerge >/dev/null 2>&1; then
    warn "Rebuild it manually with: emerge --oneshot --usepkg=n dev-python/zstandard"
    return 1
  fi

  log "Rebuilding dev-python/zstandard from source..."
  if ! emerge --oneshot --ask=n --getbinpkg=n --usepkg=n dev-python/zstandard; then
    warn "Rebuild failed. Fix it with: emerge --oneshot --usepkg=n dev-python/zstandard"
    return 1
  fi

  if err="$(zstandard_import_error)"; then
    warn "dev-python/zstandard still fails to import: ${err}"
    return 1
  fi
  log "dev-python/zstandard rebuilt; zstd initramfs can be read again."
  return 0
}

prune_kernels_missing_modules

repair_zstandard_if_broken || true

log "Pruning old kernels (keeping ${KEEP_KERNELS}, layout=${eclean_layout})..."
eclean_args=(-n "$KEEP_KERNELS" -d)
# eclean-kernel only understands the concrete 'std'/'blspec' layouts; passing
# 'auto' makes it abort, so let it auto-detect instead of forcing a layout.
if [ "$eclean_layout" != "auto" ]; then
  eclean_args=(-L "$eclean_layout" "${eclean_args[@]}")
fi
# Pruning is retention housekeeping: a broken eclean-kernel (or a bare Python
# install missing its dependencies) must not stop the GRUB config from being
# regenerated for the kernel that was just installed.
prune_failed=false
if ! eclean-kernel "${eclean_args[@]}"; then
  prune_failed=true
  warn "eclean-kernel failed; old kernels were left in /boot. GRUB is still regenerated below."
fi

latest_kernel="$(latest_boot_kernel_version)"
verify_latest_kernel_artifacts "$latest_kernel"
ensure_linux_symlink_matches_latest "$latest_kernel"

if [ "$eclean_layout" = "blspec" ]; then
  # BLS layout: kernels are booted from their Type #1 entries, so there is no
  # GRUB menu to regenerate and a missing grub.cfg must not fail the run.
  log "BLS layout detected; skipping GRUB config regeneration."
else
  if ! command -v grub-mkconfig >/dev/null 2>&1; then
    fail "grub-mkconfig not found in PATH"
  fi
  log "Regenerating GRUB config..."
  grub-mkconfig -o /boot/grub/grub.cfg
  verify_grub_cfg_contains_latest "$latest_kernel"
fi

if [ "$prune_failed" = true ]; then
  log "Done. Latest kernel validated: ${latest_kernel} (kernel pruning failed; fix eclean-kernel and rerun)"
else
  log "Done. Latest kernel validated: ${latest_kernel}"
fi

