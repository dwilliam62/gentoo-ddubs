#!/usr/bin/env bash
# ==============================================================================
# Script: sync-to-localhost.sh
# Description: Push managed Portage configuration updates from the repo
#              snapshot (system/etc/portage) to the live system (/etc/portage).
#              Only files that differ are copied; files that exist only on the
#              live host are never removed. Overwritten files are backed up
#              outside /etc/portage, where Portage will not read them.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
SRC_DIR="${REPO_ROOT}/system/etc/portage"
DST_DIR="${PORTAGE_CFG_DIR:-/etc/portage}"
DRY_RUN=false

print_usage() {
  cat <<'EOF'
Usage:
  sync-to-localhost.sh [OPTIONS] [PATH...]

Push the repo's system/etc/portage snapshot to the live /etc/portage.

Options:
  -n, --dry-run   Show which files would change without touching them.
  -h, --help      Show this help text and exit.

Arguments:
  PATH...         Optional paths relative to /etc/portage (for example
                  package.mask/llvm or package.use). Defaults to everything
                  in system/etc/portage.

Notes:
  - Live-only files are left untouched; this script never deletes config.
  - Changed files are backed up outside /etc/portage (PORTAGE_BACKUP_DIR,
    default /root/portage-backups).
EOF
}

orig_args=("$@")
filters=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    -h|--help)
      print_usage
      exit 0
      ;;
    -n|--dry-run)
      DRY_RUN=true
      ;;
    -*)
      log_err "Unknown option: $1"
      printf '\n' >&2
      print_usage >&2
      exit 2
      ;;
    *)
      if [[ "$1" = /* || "$1" == *..* ]]; then
        die "Filter path must be relative and stay inside /etc/portage: $1"
      fi
      [[ -e "${SRC_DIR}/$1" ]] || die "Not found in repo snapshot: system/etc/portage/$1"
      filters+=("$1")
      ;;
  esac
  shift
done

[[ -d "$SRC_DIR" ]] || die "Repo snapshot directory not found: $SRC_DIR"
[[ -d "$DST_DIR" ]] || die "Live Portage directory not found: $DST_DIR"

if [[ "$DRY_RUN" == false ]]; then
  need_root "${orig_args[@]}"
fi

# Build the list of individual files/symlinks to consider.
src_paths=()
collect_dir_targets() {
  local dir="$1" child
  while IFS= read -r -d '' child; do
    src_paths+=("$child")
  done < <(find "$dir" \( -type f -o -type l \) -print0 | sort -z)
}

if [[ ${#filters[@]} -gt 0 ]]; then
  for f in "${filters[@]}"; do
    p="${SRC_DIR}/${f}"
    if [[ -d "$p" && ! -L "$p" ]]; then
      collect_dir_targets "$p"
    else
      src_paths+=("$p")
    fi
  done
else
  collect_dir_targets "$SRC_DIR"
fi

synced=0
unchanged=0
skipped=0

sync_one() {
  local src="$1"
  local rel="${src#"$SRC_DIR"/}"
  local dst="${DST_DIR}/${rel}"

  if [[ -L "$src" ]]; then
    local target
    target="$(readlink "$src")"
    if [[ -L "$dst" && "$(readlink "$dst")" == "$target" ]]; then
      unchanged=$((unchanged + 1))
      return 0
    fi
    if [[ "$DRY_RUN" == true ]]; then
      say "would update symlink ${rel} -> ${target}"
      synced=$((synced + 1))
      return 0
    fi
    [[ -e "$dst" || -L "$dst" ]] && portage_backup_file "$dst"
    install -d -m 0755 "$(dirname "$dst")"
    ln -sfn "$target" "$dst"
    log_ok "Updated symlink /etc/portage/${rel} -> ${target}"
    synced=$((synced + 1))
    return 0
  fi

  [[ -f "$src" || -L "$src" ]] || { skipped=$((skipped + 1)); return 0; }

  if [[ -f "$dst" && ! -L "$dst" ]] && cmp -s "$src" "$dst"; then
    unchanged=$((unchanged + 1))
    return 0
  fi

  if [[ "$DRY_RUN" == true ]]; then
    say "would sync ${rel}"
    synced=$((synced + 1))
    return 0
  fi

  local mode
  mode="$(stat -c '%a' "$src")"
  if [[ -e "$dst" || -L "$dst" ]]; then
    portage_backup_file "$dst"
  fi
  install -d -m 0755 "$(dirname "$dst")"
  install -m "$mode" "$src" "$dst"
  log_ok "Synced /etc/portage/${rel}"
  synced=$((synced + 1))
}

step "Syncing repo Portage snapshot -> ${DST_DIR}"
for src in "${src_paths[@]}"; do
  sync_one "$src"
done

if [[ "$DRY_RUN" == true ]]; then
  log_info "Dry run: ${synced} would change, ${unchanged} unchanged, ${skipped} skipped."
else
  log_ok "Sync complete: ${synced} changed, ${unchanged} unchanged, ${skipped} skipped."
fi
