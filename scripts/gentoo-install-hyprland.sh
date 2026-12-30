#!/usr/bin/env bash
# Gentoo Hyprland install helper using package hints from ../gentoo-ddubs

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"
# Repo root (one level above scripts/)
DDUBS_ROOT="$(realpath "${SCRIPT_DIR}/..")"
# Under `sudo bash script.sh` $USER is root while the desktop session belongs to
# the invoking user, so resolve the real target user once here.
TARGET_USER="${SUDO_USER:-${USER:-$(id -un)}}"

SCRIPT_DIR="${SCRIPT_DIR:-$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)}"
# shellcheck disable=SC1091
. "${SCRIPT_DIR}/lib/common.sh" || {
  printf '✖ Missing %s/lib/common.sh\n' "$SCRIPT_DIR" >&2
  exit 1
}

HYPROVERLAY_REPO_CONF="/etc/portage/repos.conf/hyproverlay.conf"
HYPROVERLAY_SYNC_URI="https://codeberg.org/hyproverlay/hyproverlay.git"

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "[$1] is required but not found. Exiting." >&2
    exit 1
  fi
}

nix_cmd_path() {
  if command -v nix >/dev/null 2>&1; then
    command -v nix
    return 0
  fi

  if [[ -x /nix/var/nix/profiles/default/bin/nix ]]; then
    printf '/nix/var/nix/profiles/default/bin/nix\n'
    return 0
  fi

  return 1
}

nix_install_healthy() {
  local nix_bin
  nix_bin="$(nix_cmd_path 2>/dev/null || true)"
  [[ -n "$nix_bin" ]] || return 1
  "$nix_bin" --version >/dev/null 2>&1
}

purge_existing_nix_install() {
  echo "[WARN] Detected broken or partial Nix installation. Purging existing Nix state..."

  if command -v systemctl >/dev/null 2>&1; then
    sudo systemctl stop nix-daemon.service nix-daemon.socket 2>/dev/null || true
  fi

  sudo pkill -f '[n]ix-daemon' 2>/dev/null || true
  sudo pkill -f '/nix/store/.*/bin/nix' 2>/dev/null || true

  sudo rm -rf /nix /etc/nix
  rm -rf "${HOME}/.nix-profile" "${HOME}/.nix-defexpr" "${HOME}/.nix-channels" 2>/dev/null || true

  if command -v hash >/dev/null 2>&1; then
    hash -r || true
  fi
}
ensure_nix_with_flakes() {
  local nix_conf="/etc/nix/nix.conf"
  local nix_features="extra-experimental-features = nix-command flakes"
  local url="${NIX_INSTALL_URL:-https://nixos.org/nix/install}"
  local flags="${NIX_INSTALL_FLAGS:---daemon --yes}"

  if nix_install_healthy; then
    echo "[OK] Nix installation detected and healthy."
  else
    if [[ -d /nix || -e /etc/nix || -x /nix/var/nix/profiles/default/bin/nix ]]; then
      purge_existing_nix_install
    fi

    echo "[INFO] Installing Nix (daemon) ..."
    local -a install_flags
    read -r -a install_flags <<< "${flags}"
    if curl -fsSL "$url" | sudo sh -s -- "${install_flags[@]}"; then
      echo "[INFO] Nix installed. Enabling flakes..."
      sudo mkdir -p /etc/nix
      if ! sudo grep -q "^extra-experimental-features" "$nix_conf" 2>/dev/null; then
        echo "$nix_features" | sudo tee -a "$nix_conf" >/dev/null
      fi
      if ! nix_install_healthy; then
        echo "[ERROR] Nix installation completed but nix is still not healthy."
        exit 1
      fi
      echo "[INFO] Nix installed and healthy; continuing installer. You may still want a new shell later for interactive nix usage."
    else
      echo "[ERROR] Nix install failed."
      exit 1
    fi
  fi
  # Ensure flakes enabled if nix already installed and healthy
  sudo mkdir -p /etc/nix
  if ! sudo grep -q "^extra-experimental-features" "$nix_conf" 2>/dev/null; then
    echo "$nix_features" | sudo tee -a "$nix_conf" >/dev/null
  fi
}
ensure_hyproverlay_repo() {
  echo "[INFO] Ensuring hyproverlay repository is enabled for latest Hyprland packages"

  if ! command -v eselect >/dev/null 2>&1; then
    echo "[WARN] eselect not found; cannot manage overlays automatically."
    return 0
  fi

  if ! eselect repository list >/dev/null 2>&1; then
    echo "[INFO] Installing app-eselect/eselect-repository..."
    sudo emerge -v --ask=n app-eselect/eselect-repository
  fi

  if eselect repository list 2>/dev/null | awk '/\*/ {print $2}' | grep -qx "hyproverlay"; then
    echo "[OK] hyproverlay is already enabled."
  elif eselect repository list 2>/dev/null | awk 'NR>1 {print $2}' | grep -qx "hyproverlay"; then
    echo "[INFO] Enabling existing hyproverlay entry..."
    sudo eselect repository enable hyproverlay || true
  else
    echo "[INFO] Adding hyproverlay repo config file (fallback path)..."
    sudo mkdir -p /etc/portage/repos.conf
    local hyproverlay_conf
    hyproverlay_conf=$(cat <<EOF
[hyproverlay]
location = /var/db/repos/hyproverlay
sync-type = git
sync-uri = ${HYPROVERLAY_SYNC_URI}
auto-sync = yes
EOF
)
    write_managed_file "${HYPROVERLAY_REPO_CONF}" "$hyproverlay_conf"
  fi

  if command -v emaint >/dev/null 2>&1; then
    echo "[INFO] Syncing hyproverlay metadata..."
    sudo emaint sync -r hyproverlay || echo "[WARN] Failed to sync hyproverlay (continuing)."
  else
    echo "[INFO] Syncing repositories (emerge --sync) to pick up hyproverlay..."
    sudo emerge --sync || echo "[WARN] emerge --sync failed (continuing)."
  fi
}

require_cmd sudo
require_cmd emerge
require_cmd curl
ensure_nix_with_flakes

# Ensure equery is available for package checks
if ! command -v equery >/dev/null 2>&1; then
  echo "[INFO] Installing app-portage/gentoolkit for equery..."
  sudo emerge -v --ask=n app-portage/gentoolkit
fi

# Ensure qlist (portage-utils) is available for fast installed-package checks
if ! command -v qlist >/dev/null 2>&1; then
  echo "[INFO] Installing app-portage/portage-utils for qlist..."
  sudo emerge -v --ask=n app-portage/portage-utils
fi

ensure_use_flags() {
  echo "[INFO] Ensuring required USE flags for qtbase, libxkbcommon, gtkmm, gtk+, cairo/mesa"
  local use_file="/etc/portage/package.use/hyprland-qt"
  local use_content
  sudo mkdir -p /etc/portage/package.use
  use_content=$(cat <<'EOF'
>=dev-qt/qtbase-6.10.1 wayland opengl icu
dev-qt/qtwayland wayland opengl
# quickshell links the Qt5Compat QML modules
dev-qt/qt5compat icu qml
>=dev-qt/qtdeclarative-6.10.1 opengl
 x11-libs/libxkbcommon X wayland
>=sys-apps/systemd-259 policykit
dev-cpp/gtkmm:3.0 wayland X
# Waybar GTK/mesa stack (enable both X and Wayland to satisfy slot resolver)
>=x11-libs/gtk+-3.24.51 wayland X
>=media-libs/mesa-25.3.3 wayland
# cairo / cairomm for GTK/Waybar
# Align with Portage suggestion to resolve slot collision:
#   - x11-libs/cairo-1.18.4-r1 (Change USE: +X +aqua)
#   - dev-cpp/cairomm-1.14.5 (Change USE: +X)
>=x11-libs/cairo-1.18.4-r1 X aqua svg
dev-cpp/cairomm X
# Thunar requires libxfce4ui with either wayland or X
>=xfce-base/libxfce4ui-4.20.2 wayland
# XFCE stack for Thunar + panel on Wayland
>=xfce-base/libxfce4windowing-4.20.5 wayland
>=xfce-base/xfce4-panel-4.20.6 wayland dbusmenu
>=xfce-base/exo-4.20.0 wayland
>=xfce-base/thunar-4.20.6 wayland
>=xfce-base/tumbler-4.20.1 wayland
# Panel deps
>=app-crypt/gcr-3.41.2 wayland
dev-libs/libdbusmenu gtk3
# PipeWire audio stack
media-video/pipewire pulseaudio sound-server extra alsa-pipewire
media-libs/libcanberra alsa pulseaudio
>=media-libs/libpulse-17.0 X glib
# gdk-pixbuf JPEG loaders (for rofi/thumbnailing)
x11-libs/gdk-pixbuf jpeg
xfce-base/tumbler jpeg
# AVIF image loader for gdk-pixbuf (thumbnails/wallpapers)
media-libs/libavif gdk-pixbuf
# swaync (GTK4) requirements
>=gui-libs/gtk-4.20.3-r2 wayland
>=gui-libs/gtk4-layer-shell-1.1.1-r1 vala introspection
# legacy GTK3 layer-shell helper
gui-libs/gtk-layer-shell introspection
# kitty Wayland build
x11-terms/kitty wayland
# ly display manager should enumerate X sessions and install systemd unit
x11-misc/ly X systemd
# quickshell crash-handler unwind support
dev-cpp/cpptrace unwind
# Python 3.13 targets for packages not yet supporting 3.14
gui-apps/waypaper python_targets_python3_13
gui-apps/nwg-displays python_targets_python3_13
x11-misc/variety python_targets_python3_13
dev-python/pycairo python_targets_python3_13
dev-python/pygobject python_targets_python3_13
dev-python/imageio python_targets_python3_13
dev-python/imageio-ffmpeg python_targets_python3_13
dev-python/screeninfo python_targets_python3_13
# mpv/vlc dependency
>=media-libs/vulkan-loader-1.4.335.0-r1 X
EOF
)
  write_managed_file "$use_file" "$use_content"
}

# Replace a script-managed Portage file, reporting entries it would drop first.
write_managed_file() {
  local file="$1" content="$2"
  warn_drift_from_managed "$file" "$content"
  printf '%s\n' "$content" | sudo tee "$file" >/dev/null
}

# Explicit per-atom keywords: the overlay packages this installer selects are
# ~amd64, but accepting "*/*::<overlay>" would keyword every package that
# overlay ships, including ones this installer never merges. An existing
# blanket entry is respected, so such a host gets no extra lines.
ensure_keyword_entry() {
  local file="$1" entry="$2" repo="$3"
  sudo mkdir -p "$(dirname "$file")"
  sudo touch "$file"
  if sudo grep -qxF -- "$entry" "$file" 2>/dev/null; then
    return 0
  fi
  if [ -n "$repo" ] && sudo grep -qE "^[[:space:]]*\*/\*::${repo}([[:space:]]|$)" "$file" 2>/dev/null; then
    return 0
  fi
  printf '%s\n' "$entry" | sudo tee -a "$file" >/dev/null
  echo "[OK] Added ${entry} to ${file}"
}

ensure_overlay_keywords() {
  echo "[INFO] Ensuring ~amd64 keywords for the overlay and testing packages this installer needs"
  local kw_dir="/etc/portage/package.accept_keywords"
  local entry
  sudo mkdir -p "$kw_dir"

  for entry in \
    "gui-wm/hyprland::hyproverlay ~amd64" \
    "gui-libs/hyprwire::hyproverlay ~amd64" \
    "gui-libs/hyprcursor::hyproverlay ~amd64" \
    "gui-libs/hyprutils::hyproverlay ~amd64" \
    "gui-libs/hyprland-qt-support::hyproverlay ~amd64" \
    "gui-libs/hyprland-guiutils::hyproverlay ~amd64" \
    "gui-apps/hypridle::hyproverlay ~amd64" \
    "gui-apps/hyprlock::hyproverlay ~amd64" \
    "gui-apps/hyprpaper::hyproverlay ~amd64" \
    "gui-apps/hyprshot::hyproverlay ~amd64" \
    "gui-libs/xdg-desktop-portal-hyprland::hyproverlay ~amd64"; do
    ensure_keyword_entry "${kw_dir}/hyproverlay" "$entry" hyproverlay
  done

  for entry in \
    "gui-apps/quickshell::guru ~amd64" \
    "dev-cpp/cpptrace::guru ~amd64" \
    "dev-libs/libdwarf::guru ~amd64"; do
    ensure_keyword_entry "${kw_dir}/guru" "$entry" guru
  done

  for entry in \
    "dev-cpp/sdbus-c++ ~amd64" \
    "gui-apps/uwsm ~amd64" \
    "gui-libs/gtk4-layer-shell ~amd64" \
    "dev-libs/wayland-protocols ~amd64" \
    "dev-util/wayland-scanner ~amd64" \
    "dev-libs/wayland ~amd64" \
    "gui-apps/quickshell ~amd64" \
    "dev-cpp/cpptrace ~amd64" \
    "dev-libs/libdwarf ~amd64" \
    "dev-python/imageio ~amd64" \
    "dev-python/imageio-ffmpeg ~amd64"; do
    ensure_keyword_entry "${kw_dir}/hypr-gentoo" "$entry" ""
  done
  echo "[OK] Overlay keywords configured."
}

ensure_video_cards() {
  echo "[INFO] Ensuring VIDEO_CARDS reflects detected GPU hardware..."
  local mc="/etc/portage/make.conf"
  local libdrm_use_file="/etc/portage/package.use/libdrm-gpu-cards"
  sudo touch "$mc"
  local detected=()
  if command -v lspci >/dev/null 2>&1; then
    if lspci | grep -qiE "virtio|qxl|vmware"; then
      detected+=("virgl")
    fi
    if lspci | grep -qi "nvidia"; then
      detected+=("nvidia")
    fi
    if lspci | grep -qiE "amd|ati"; then
      detected+=("amdgpu" "radeonsi")
    fi
    if lspci | grep -qi "intel"; then
      detected+=("intel" "i915")
    fi
  else
    echo "[WARN] lspci not found; defaulting VIDEO_CARDS to virgl."
  fi

  if [[ ${#detected[@]} -eq 0 ]]; then
    detected=("virgl")
  fi
  local cards
  cards="$(printf '%s\n' "${detected[@]}" | awk 'NF && !seen[$0]++' | paste -sd' ' -)"

  # Update make.conf if the line exists, otherwise append
  if grep -q '^VIDEO_CARDS=' "$mc"; then
    sudo sed -i "s/^VIDEO_CARDS=.*/VIDEO_CARDS=\"$cards\"/" "$mc"
  else
    echo "VIDEO_CARDS=\"$cards\"" | sudo tee -a "$mc" >/dev/null
  fi
  if printf ' %s ' "$cards" | grep -qE ' (amdgpu|radeonsi) '; then
    sudo mkdir -p /etc/portage/package.use
    write_managed_file "$libdrm_use_file" '>=x11-libs/libdrm-2.4.134 video_cards_radeon'
    echo "[OK] Added AMD libdrm USE compatibility: $libdrm_use_file"
  elif [[ -f "$libdrm_use_file" ]]; then
    sudo rm -f "$libdrm_use_file"
    echo "[INFO] Removed stale AMD libdrm USE compatibility file."
  fi

  echo "[OK] VIDEO_CARDS set to: $cards"
}

# Generic helper: install a package only if it is not already installed.
# Uses the same pkg_installed() check as install_pkg, but keeps the call-site
# simple and avoids re-emerging things on script re-runs when they are
# already present.
install_if_missing() {
  local pkg="$1"
  if pkg_installed "$pkg"; then
    echo "[OK] $pkg is already installed, skipping."
    return 0
  fi

  echo "[INFO] Installing $pkg (first-time or previously failed build)..."
  install_pkg "$pkg"
}

prebuild_problematic_binaries() {
  local problematic=(
    "sci-libs/fftw"
    "sci-libs/openblas"
    "sci-libs/flexiblas"
  )

  echo "[INFO] Pre-building problematic math libraries from source to avoid Python async bugs..."
  for pkg in "${problematic[@]}"; do
    if ! qlist -I "$pkg" >/dev/null 2>&1; then
      echo "[INFO] Forcing source build for $pkg..."
      # --usepkg=n is the magic flag that ignores the buggy binaries
      sudo emerge -v --ask=n --usepkg=n "$pkg"
    else
      echo "[INFO] $pkg is already installed, skipping."
    fi
  done
}

install_pkg() {
  local pkg="$1"

  echo "[INFO] Installing $pkg ..."

  # First attempt: auto-fix typical config/USE issues and respect binpkg USE
  if sudo emerge --ask=n --autounmask-write --autounmask-continue --binpkg-respect-use=y "$pkg"; then
    echo "[SUCCESS] $pkg installed."
    return 0
  fi

  # If that failed, try to auto-apply pending config updates, then retry once
  echo "[RETRY] Applying Portage config changes and retrying $pkg..."
  if command -v etc-update >/dev/null 2>&1; then
    echo -e "-5\ny" | sudo etc-update >/dev/null || true
  else
    echo "[WARN] etc-update not found; skipping automatic config merge."
  fi

  sudo emerge --ask=n --oneshot "$pkg"
}

install_list() {
  local label="$1"
  shift
  local pkgs=("$@")
  echo "[INFO] Installing ${label} (${#pkgs[@]} items)"
  for pkg in "${pkgs[@]}"; do
    install_if_missing "$pkg"
  done
}


copy_file() {
  local src="$1" dst="$2" mode="$3"
  if [[ -f "$src" ]]; then
    sudo install -Dm"$mode" "$src" "$dst"
    echo "[OK] Deployed $(basename "$src") -> $dst"
  else
    echo "[WARN] Missing source $src (skipped)"
  fi
}

configure_ly() {
  echo "[INFO] Ensuring ly login manager and configuration (systemd)"
  install_if_missing x11-misc/ly
  install_if_missing app-misc/cmatrix

  # Deploy config files from your ddubs repo
  copy_file "${DDUBS_ROOT}/system/etc/ly/config.ini" "/etc/ly/config.ini" 644
  copy_file "${DDUBS_ROOT}/system/etc/ly/save.ini" "/etc/ly/save.ini" 644
  copy_file "${DDUBS_ROOT}/system/etc/ly/wsetup.sh" "/etc/ly/wsetup.sh" 755
  copy_file "${DDUBS_ROOT}/system/etc/ly/xsetup.sh" "/etc/ly/xsetup.sh" 755
  copy_file "${DDUBS_ROOT}/system/etc/pam.d/ly" "/etc/pam.d/ly" 644
  copy_file "${DDUBS_ROOT}/system/etc/pam.d/hyprlock" "/etc/pam.d/hyprlock" 644

  # Force matrix animation and enable big clock
  if [[ -f /etc/ly/config.ini ]]; then
    sudo sed -i -e 's/^animation *=.*/animation = matrix/' \
      -e 's/^bigclock *=.*/bigclock = true/' /etc/ly/config.ini
  fi

  if ! command -v systemctl >/dev/null 2>&1; then
    echo "[WARN] systemctl not found; ly installed but not enabled via systemd."
    return 0
  fi

  local units unit target_unit ly_tty="${LY_TTY:-tty2}"
  sudo systemctl daemon-reload || true
  units="$(systemctl list-unit-files --type=service --no-legend 2>/dev/null | awk '{print $1}')"
  if printf '%s\n' "$units" | grep -qx 'ly.service'; then
    unit="ly.service"
  elif printf '%s\n' "$units" | grep -qx 'ly@.service'; then
    unit="ly@${ly_tty}.service"
  elif printf '%s\n' "$units" | grep -qx 'display-manager.service'; then
    unit="display-manager.service"
  else
    if [[ -f /usr/lib/systemd/system/ly.service ]]; then
      target_unit="/usr/lib/systemd/system/ly.service"
    elif [[ -f /lib/systemd/system/ly.service ]]; then
      target_unit="/lib/systemd/system/ly.service"
    elif [[ -f /usr/lib/systemd/system/ly@.service || -f /lib/systemd/system/ly@.service ]]; then
      unit="ly@${ly_tty}.service"
    else
      echo "[WARN] No ly systemd unit found; rebuilding ly with current USE flags..."
      install_pkg x11-misc/ly
      sudo systemctl daemon-reload || true
      units="$(systemctl list-unit-files --type=service --no-legend 2>/dev/null | awk '{print $1}')"
      if printf '%s\n' "$units" | grep -qx 'ly.service'; then
        unit="ly.service"
      elif printf '%s\n' "$units" | grep -qx 'ly@.service'; then
        unit="ly@${ly_tty}.service"
      elif printf '%s\n' "$units" | grep -qx 'display-manager.service'; then
        unit="display-manager.service"
      elif [[ -f /usr/lib/systemd/system/ly.service ]]; then
        target_unit="/usr/lib/systemd/system/ly.service"
      elif [[ -f /lib/systemd/system/ly.service ]]; then
        target_unit="/lib/systemd/system/ly.service"
      elif [[ -f /usr/lib/systemd/system/ly@.service || -f /lib/systemd/system/ly@.service ]]; then
        unit="ly@${ly_tty}.service"
      else
        echo "[WARN] ly installed but no enable-able systemd unit exists."
        return 0
      fi
    fi

    if [[ -n "${target_unit:-}" ]]; then
      sudo mkdir -p /etc/systemd/system
      sudo ln -sfn "$target_unit" /etc/systemd/system/display-manager.service
      sudo systemctl daemon-reload || true
      unit="display-manager.service"
    fi
  fi

  echo "[INFO] Enabling ${unit} via systemd"
  sudo systemctl enable "$unit"
}

configure_pipewire() {
  echo "[INFO] Enabling PipeWire + WirePlumber (systemd user units)"

  # Ensure the target user is in required audio/video/pipewire groups
  local grp
  for grp in audio video pipewire; do
    if id -nG "${TARGET_USER}" | grep -qw "$grp"; then
      echo "[OK] User ${TARGET_USER} already in group $grp"
    else
      if sudo gpasswd -a "${TARGET_USER}" "$grp"; then
        echo "[INFO] Added ${TARGET_USER} to group $grp"
      else
        echo "[WARN] Failed to add ${TARGET_USER} to group $grp (group may not exist?)"
      fi
    fi
  done

  if command -v loginctl >/dev/null 2>&1; then
    echo "[INFO] Enabling systemd user lingering for ${TARGET_USER} (for user services at boot)"
    sudo loginctl enable-linger "${TARGET_USER}" ||
      echo "[WARN] Failed to enable linger for ${TARGET_USER}; PipeWire user services will start only after login."
  fi

  if command -v systemctl >/dev/null 2>&1; then
    echo "[INFO] Enabling PipeWire user units for ${TARGET_USER}"
    if ! systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service; then
      echo "[WARN] Could not enable PipeWire user units (no user systemd session yet?)."
      echo "[WARN] After first login, run manually as ${TARGET_USER}:"
      echo "       systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service"
    fi
  else
    echo "[WARN] systemctl not found; skipping PipeWire user-unit enable step."
  fi
}

configure_gtk_dark_theme() {
  echo "[INFO] Setting GTK to prefer dark theme for current user"
  mkdir -p "${HOME}/.config/gtk-3.0" "${HOME}/.config/gtk-4.0"
  cat >"${HOME}/.config/gtk-3.0/settings.ini" <<'EOF'
[Settings]
gtk-theme-name=Adwaita-dark
gtk-application-prefer-dark-theme=1
gtk-icon-theme-name=Adwaita
EOF
  cp "${HOME}/.config/gtk-3.0/settings.ini" "${HOME}/.config/gtk-4.0/settings.ini"

  # Also set GNOME interface preferences so xdg-desktop-portal Settings reports dark mode
  # to Flatpak/libadwaita apps (e.g., Gear Lever).
  if command -v gsettings >/dev/null 2>&1; then
    gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark' >/dev/null 2>&1 || true
    gsettings set org.gnome.desktop.interface gtk-theme 'Adwaita-dark' >/dev/null 2>&1 || true
  fi
}

ensure_sudoers_dropin() {
  echo "[INFO] Ensuring sudoers drop-in configuration for wheel group in /etc/sudoers.d"
  local sudoers_d="/etc/sudoers.d"
  local dropin="${sudoers_d}/10-custom"

  sudo mkdir -p "$sudoers_d"
  sudo chmod 0750 "$sudoers_d"

  if [[ ! -f "$dropin" ]]; then
    local content
    content=$(cat <<'EOF'
%wheel ALL=(ALL:ALL) NOPASSWD: ALL
EOF
)
    printf '%s\n' "$content" | sudo tee "$dropin" >/dev/null
    sudo chmod 0440 "$dropin"
    if command -v visudo >/dev/null 2>&1; then
      if ! sudo visudo -cf "$dropin" >/dev/null 2>&1; then
        echo "[WARN] Sudoers drop-in syntax validation failed; removing $dropin"
        sudo rm -f "$dropin"
        return 1
      fi
    fi
    echo "[OK] Installed sudoers drop-in: $dropin"
  else
    echo "[OK] Sudoers drop-in already exists: $dropin"
  fi
}

ensure_logind_lid_ignore() {
  echo "[INFO] Ensuring systemd-logind lid switch drop-in (/etc/systemd/logind.conf.d/00-lid-ignore.conf)"
  local logind_d="/etc/systemd/logind.conf.d"
  local dropin="${logind_d}/00-lid-ignore.conf"

  sudo mkdir -p "$logind_d"
  if [[ ! -f "$dropin" ]]; then
    local content
    content=$(cat <<'EOF'
[Login]
HandleLidSwitch=ignore
HandleLidSwitchExternalPower=ignore
HandleLidSwitchDocked=ignore
EOF
)
    printf '%s\n' "$content" | sudo tee "$dropin" >/dev/null
    sudo chmod 0644 "$dropin"
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet systemd-logind 2>/dev/null; then
      sudo systemctl restart systemd-logind || true
    fi
    echo "[OK] Installed logind lid drop-in: $dropin"
  else
    echo "[OK] Logind lid drop-in already exists: $dropin"
  fi
}

ensure_gentoo_rsync_repo() {
  echo "[INFO] Configuring Gentoo main repo to use rsync"
  local repo_conf_dir="/etc/portage/repos.conf"
  local gentoo_conf="${repo_conf_dir}/gentoo.conf"

  local gentoo_conf_content
  sudo mkdir -p "${repo_conf_dir}"
  gentoo_conf_content=$(cat <<'EOF'
[gentoo]
location = /var/db/repos/gentoo
sync-type = rsync
sync-uri = rsync://rsync.gentoo.org/gentoo-portage
auto-sync = yes
EOF
)
  write_managed_file "${gentoo_conf}" "$gentoo_conf_content"

  if [ -d /var/db/repos/gentoo ]; then
    echo "[INFO] Removing any git metadata from /var/db/repos/gentoo for rsync"
    sudo find /var/db/repos/gentoo -maxdepth 1 -name '.git*' -exec rm -rf {} +
  fi
}

ensure_pamixer_cxx17_fix() {
  echo "[INFO] Ensuring C++17 fix for media-sound/pamixer (Portage env)"

  # Create the directory if it doesn't exist
  sudo mkdir -p /etc/portage/env

  # Write the flag to a dedicated environment file (idempotent overwrite)
  local cxx17_content
  cxx17_content=$(cat <<'EOF'
CXXFLAGS="${CXXFLAGS} -std=c++17"
EOF
)
  write_managed_file /etc/portage/env/cxx17-fix "$cxx17_content"

  # Handle both valid Portage layouts:
  # 1) /etc/portage/package.env as a file
  # 2) /etc/portage/package.env as a directory of snippets
  local package_env_path="/etc/portage/package.env"
  local pamixer_line="media-sound/pamixer cxx17-fix"
  local pamixer_env

  if [[ -d "${package_env_path}" ]]; then
    pamixer_env="${package_env_path}/pamixer"
  elif [[ -f "${package_env_path}" ]]; then
    pamixer_env="${package_env_path}"
  elif [[ -e "${package_env_path}" ]]; then
    echo "[WARN] ${package_env_path} exists but is neither a regular file nor a directory; skipping pamixer package.env update."
    return 0
  else
    sudo mkdir -p "${package_env_path}"
    pamixer_env="${package_env_path}/pamixer"
  fi

  # Link pamixer to the fix, but avoid duplicating the line on re-runs
  if sudo grep -qF "${pamixer_line}" "${pamixer_env}" 2>/dev/null; then
    echo "[INFO] pamixer package.env entry already present; leaving as-is."
  else
    echo "${pamixer_line}" | sudo tee -a "${pamixer_env}" >/dev/null
  fi
}

ensure_pipewire_use_fix() {
  echo "[INFO] Ensuring PipeWire/libpulse USE flags via package.use files"

  sudo mkdir -p /etc/portage/package.use

  local pipewire_use="/etc/portage/package.use/pipewire"
  local libpulse_use="/etc/portage/package.use/libpulse"

  if [[ -f "${pipewire_use}" ]] && grep -q 'media-video/pipewire' "${pipewire_use}"; then
    echo "[OK] media-video/pipewire USE flags already present in ${pipewire_use}"
  else
    echo 'media-video/pipewire sound-server extra alsa-pipewire' | sudo tee -a "${pipewire_use}" >/dev/null
  fi

  if [[ -f "${libpulse_use}" ]] && grep -q 'media-libs/libpulse' "${libpulse_use}"; then
    echo "[OK] media-libs/libpulse USE flags already present in ${libpulse_use}"
  else
    echo 'media-libs/libpulse glib' | sudo tee -a "${libpulse_use}" >/dev/null
  fi
}

ensure_virt_viewer_portage_fixes() {
  echo "[INFO] Ensuring Portage settings for virt-viewer/libvirt networking"

  sudo mkdir -p /etc/portage/package.use /etc/portage/package.accept_keywords

  local use_file="/etc/portage/package.use/virt-viewer"
  if [[ -f "${use_file}" ]] && grep -q 'net-dns/dnsmasq' "${use_file}"; then
    echo "[OK] dnsmasq USE flags already present in ${use_file}"
  else
    {
      echo ">=net-dns/dnsmasq-2.92_p2 script"
      echo ">=net-libs/gnutls-3.8.13 tools pkcs11"
    } | sudo tee -a "${use_file}" >/dev/null
    echo "[OK] Added dnsmasq/gnutls USE flags to ${use_file}"
  fi

  local arch=""
  if command -v portageq >/dev/null 2>&1; then
    arch="$(portageq envvar ARCH 2>/dev/null || true)"
  fi
  if [[ -z "${arch}" ]]; then
    echo "[WARN] Could not determine ARCH for keywording; skipping dnsmasq accept_keywords entry."
    return 0
  fi

  local keyword_file="/etc/portage/package.accept_keywords/virt-viewer"
  if [[ -f "${keyword_file}" ]] && grep -q '^net-dns/dnsmasq' "${keyword_file}"; then
    echo "[OK] dnsmasq keyword already present in ${keyword_file}"
  else
    echo "net-dns/dnsmasq ~${arch}" | sudo tee -a "${keyword_file}" >/dev/null
    echo "[OK] Added dnsmasq keyword to ${keyword_file}"
  fi
}
ensure_discord_license_acceptance() {
  echo "[INFO] Ensuring Discord license acceptance in Portage"
  local line="net-im/discord all-rights-reserved"
  local package_license_path="/etc/portage/package.license"
  local package_license_file="/etc/portage/package.license/discord"

  if [[ -d "$package_license_path" ]]; then
    if [[ -f "$package_license_file" ]] && sudo grep -q '^net-im/discord[[:space:]].*all-rights-reserved' "$package_license_file"; then
      echo "[OK] Discord license acceptance already configured."
    else
      write_managed_file "$package_license_file" "$line"
      echo "[OK] Added Discord license acceptance to ${package_license_file}."
    fi
    return 0
  fi

  sudo mkdir -p /etc/portage
  if [[ -f "$package_license_path" ]]; then
    if sudo grep -q '^net-im/discord[[:space:]].*all-rights-reserved' "$package_license_path"; then
      echo "[OK] Discord license acceptance already configured."
    else
      echo "$line" | sudo tee -a "$package_license_path" >/dev/null
      echo "[OK] Added Discord license acceptance to ${package_license_path}."
    fi
  else
    echo "$line" | sudo tee "$package_license_path" >/dev/null
    echo "[OK] Added Discord license acceptance to ${package_license_path}."
  fi
}
ensure_localrepo_priority_override() {
  local localrepo_override_conf="/etc/portage/repos.conf/localrepo-override.conf"

  sudo mkdir -p /etc/portage/repos.conf
  if [[ ! -f "$localrepo_override_conf" ]]; then
    sudo tee "$localrepo_override_conf" >/dev/null <<'EOF'
[localrepo]
location = /var/db/repos/localrepo
masters = gentoo
auto-sync = no
priority = 9999
EOF
    return 0
  fi

  if ! sudo grep -q '^priority[[:space:]]*=' "$localrepo_override_conf"; then
    echo 'priority = 9999' | sudo tee -a "$localrepo_override_conf" >/dev/null
  fi
}

ensure_nerdfonts_workdir_override() {
  local guru_pkg_dir="/var/db/repos/guru/media-fonts/nerdfonts"
  local guru_ebuild="${guru_pkg_dir}/nerdfonts-3.4.0.ebuild"
  local guru_metadata="${guru_pkg_dir}/metadata.xml"
  local localrepo_pkg_dir="/var/db/repos/localrepo/media-fonts/nerdfonts"
  local localrepo_ebuild="${localrepo_pkg_dir}/nerdfonts-3.4.0.ebuild"
  local localrepo_metadata="${localrepo_pkg_dir}/metadata.xml"
  local source_ebuild=""
  local tmp_ebuild

  if [[ -f "$guru_ebuild" ]]; then
    source_ebuild="$guru_ebuild"
  elif [[ -f "$localrepo_ebuild" ]]; then
    source_ebuild="$localrepo_ebuild"
  else
    echo "[WARN] nerdfonts ebuild not found in guru/localrepo; skipping override."
    return 0
  fi

  ensure_localrepo_priority_override
  sudo mkdir -p "$localrepo_pkg_dir"

  if [[ -f "$guru_metadata" ]]; then
    sudo cp -f "$guru_metadata" "$localrepo_metadata"
  elif [[ ! -f "$localrepo_metadata" ]]; then
    sudo tee "$localrepo_metadata" >/dev/null <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE pkgmetadata SYSTEM "https://www.gentoo.org/dtd/metadata.dtd">
<pkgmetadata/>
EOF
  fi

  tmp_ebuild="$(mktemp)"
  awk '
    { print }
    /^KEYWORDS=/ {
      print ""
      print "S=\"${WORKDIR}\""
    }
  ' "$source_ebuild" >"$tmp_ebuild"
  sudo install -m 644 "$tmp_ebuild" "$localrepo_ebuild"
  rm -f "$tmp_ebuild"

  if command -v ebuild >/dev/null 2>&1; then
    sudo ebuild "$localrepo_ebuild" manifest
    echo "[OK] Ensured nerdfonts localrepo override with S=\"\${WORKDIR}\""
  else
    echo "[WARN] ebuild command missing; override created but Manifest was not regenerated."
  fi
}
ensure_gdk_pixbuf_loaders_cache() {
  if command -v gdk-pixbuf-query-loaders >/dev/null 2>&1; then
    echo "[INFO] Updating gdk-pixbuf loaders cache"
    if ! sudo gdk-pixbuf-query-loaders --update-cache; then
      echo "[WARN] Failed to update gdk-pixbuf loaders cache; run manually if needed."
    fi
  else
    echo "[WARN] gdk-pixbuf-query-loaders not found; skipping loaders cache update."
  fi
}
ensure_kernel_postinst_efi_update() {
  if command -v efibootmgr >/dev/null 2>&1; then
    if sudo efibootmgr -v 2>/dev/null | grep -qi 'grub'; then
      echo "[INFO] GRUB-managed EFI detected; EFI copy postinst hook not needed."
      # A hook left over from an EFI-stub install keeps running on every kernel
      # merge and exits non-zero when /boot/efi is not mounted, so drop it.
      if [ -e /etc/kernel/postinst.d/99-efi-update.sh ]; then
        sudo rm -f /etc/kernel/postinst.d/99-efi-update.sh
        echo "[INFO] Removed stale EFI copy postinst hook (99-efi-update.sh)."
      fi
      return 0
    fi
  fi
  echo "[INFO] Ensuring kernel postinst hook updates EFI boot files"

  # Create the directory if it doesn't exist
  sudo mkdir -p /etc/kernel/postinst.d

  # Create the automation script (idempotent overwrite)
  sudo tee /etc/kernel/postinst.d/99-efi-update.sh >/dev/null <<'EOF'
#!/bin/sh
set -eu

KVER="${1:-}"
if [ -z "$KVER" ]; then
  echo "Usage: $0 <kernel-version>" >&2
  exit 1
fi

VMLINUX="/boot/kernel-${KVER}"
INITRAMFS="/boot/initramfs-${KVER}.img"
EFI_DIR="/boot/efi"

if [ ! -d "$EFI_DIR" ]; then
  echo "EFI directory not found: $EFI_DIR (is it mounted?)" >&2
  exit 1
fi

if [ ! -f "$VMLINUX" ] || [ ! -f "$INITRAMFS" ]; then
  echo "Missing kernel/initramfs for ${KVER} in /boot" >&2
  exit 1
fi

cp "$VMLINUX" "$EFI_DIR/vmlinuz.efi"
cp "$INITRAMFS" "$EFI_DIR/initramfs.img"
echo "EFI Boot files updated to $KVER"
EOF

  # Make it executable
  sudo chmod +x /etc/kernel/postinst.d/99-efi-update.sh
}

# Separate from the EFI-copy hook on purpose: that one is skipped (and removed)
# on GRUB-managed systems, but every kernel install should leave a report.
ensure_kernel_check_report_hook() {
  local postinst_dir="${KERNEL_POSTINST_DIR:-/etc/kernel/postinst.d}"
  local hook="${postinst_dir}/90-after-kernel-update-check"
  local check_script="${SCRIPT_DIR}/after-kernel-update.sh"
  local report_log="${KERNEL_CHECK_LOG:-/var/log/after-kernel-update-check.log}"
  local hook_content

  echo "[INFO] Ensuring kernel postinst hook records an after-kernel-update --check report"
  sudo mkdir -p "$postinst_dir"

  hook_content=$(cat <<EOF
#!/bin/sh
# Record boot/kernel health after every kernel install. Best-effort only: a
# failing check is logged, never fails the merge.
KVER="\${1:-unknown}"
CHECK_SCRIPT="${check_script}"
REPORT_LOG="${report_log}"

# Keep the log bounded without relying on logrotate, which is not installed
# everywhere: trim to the last 500 lines once it passes 1 MiB. This has to run
# before the block below opens the log, otherwise the report would be appended
# to the inode the rename had just replaced.
if [ -f "\$REPORT_LOG" ] && [ "\$(wc -c <"\$REPORT_LOG")" -gt 1048576 ]; then
  tail -n 500 "\$REPORT_LOG" > "\$REPORT_LOG.tmp" && mv "\$REPORT_LOG.tmp" "\$REPORT_LOG"
fi

{
  printf '=== %s kernel %s ===\\n' "\$(date -Is 2>/dev/null || date)" "\$KVER"
  if [ ! -f "\$CHECK_SCRIPT" ]; then
    printf 'check script missing: %s\\n' "\$CHECK_SCRIPT"
    printf 'result: PROBLEMS (see above)\\n'
  elif bash "\$CHECK_SCRIPT" --check; then
    printf 'result: OK\\n'
  else
    printf 'result: PROBLEMS (see above)\\n'
  fi
} >>"\$REPORT_LOG" 2>&1 || true
exit 0
EOF
)

  # Plain tee, not write_managed_file: the hook is script-owned and always
  # regenerated, and the drift check is meant for atom-per-line Portage files.
  printf '%s\n' "$hook_content" | sudo tee "$hook" >/dev/null
  sudo chmod +x "$hook"
}

detect_efi_mountpoint() {
  local candidate
  for candidate in /boot/efi /efi /boot; do
    if [[ -d "$candidate" ]] && mountpoint -q "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

ensure_kernel_install_layout_grub() {
  local conf="/etc/kernel/install.conf"
  sudo mkdir -p /etc/kernel

  if [[ -f "$conf" ]] && grep -q '^layout=' "$conf"; then
    sudo sed -i 's/^layout=.*/layout=grub/' "$conf"
  elif [[ -f "$conf" ]]; then
    printf '\nlayout=grub\n' | sudo tee -a "$conf" >/dev/null
  else
    echo 'layout=grub' | sudo tee "$conf" >/dev/null
  fi

  if [[ -f "$conf" ]] && grep -q '^initrd_generator=' "$conf"; then
    sudo sed -i 's/^initrd_generator=.*/initrd_generator=dracut/' "$conf"
  else
    printf 'initrd_generator=dracut\n' | sudo tee -a "$conf" >/dev/null
  fi

  if [[ -f "$conf" ]] && grep -q '^uki_generator=' "$conf"; then
    sudo sed -i 's/^uki_generator=.*/uki_generator=none/' "$conf"
  else
    printf 'uki_generator=none\n' | sudo tee -a "$conf" >/dev/null
  fi
}

ensure_grub_bootloader_when_efi_manager_detected() {
  echo "[INFO] Checking EFI boot manager state..."

  if [[ ! -d /sys/firmware/efi ]]; then
    echo "[INFO] System is not booted in UEFI mode; skipping EFI manager check."
    return 0
  fi

  install_if_missing sys-boot/efibootmgr
  install_if_missing sys-boot/grub

  if ! command -v efibootmgr >/dev/null 2>&1; then
    echo "[WARN] efibootmgr unavailable; cannot inspect EFI entries."
    return 0
  fi

  local boot_entries
  boot_entries="$(sudo efibootmgr -v 2>/dev/null || true)"
  if [[ -z "$boot_entries" ]]; then
    echo "[WARN] No EFI entries returned; skipping conversion check."
    return 0
  fi

  if echo "$boot_entries" | grep -qi 'grub'; then
    echo "[OK] GRUB EFI entry already present."
    ensure_kernel_install_layout_grub
    return 0
  fi

  if ! echo "$boot_entries" | grep -qiE 'Linux Boot Manager|systemd'; then
    echo "[INFO] EFI entries do not indicate a systemd EFI manager takeover."
    return 0
  fi

  local efi_dir
  if ! efi_dir="$(detect_efi_mountpoint)"; then
    echo "[WARN] Could not determine mounted EFI directory (/boot/efi, /efi, /boot)."
    return 0
  fi

  local target
  case "$(uname -m)" in
    x86_64) target="x86_64-efi" ;;
    aarch64|arm64) target="arm64-efi" ;;
    *)
      echo "[WARN] Unsupported architecture for automated grub-install: $(uname -m)"
      return 0
      ;;
  esac

  echo "[INFO] EFI manager detected without GRUB entry; installing GRUB bootloader..."
  if sudo grub-install --target="$target" --efi-directory="$efi_dir" --bootloader-id=GentooGRUB --recheck; then
    ensure_kernel_install_layout_grub
    sudo grub-mkconfig -o /boot/grub/grub.cfg
    if [[ -f /etc/kernel/postinst.d/99-efi-update.sh ]]; then
      sudo rm -f /etc/kernel/postinst.d/99-efi-update.sh
      echo "[INFO] Removed EFI copy hook; GRUB now manages boot entries."
    fi
    echo "[OK] Converted EFI boot flow to GRUB."
  else
    echo "[WARN] grub-install failed; manual bootloader conversion may be required."
  fi
}

install_latest_yazi_from_script() {
  local yazi_updater="${SCRIPT_DIR}/update-yazi.sh"

  if [[ ! -f "$yazi_updater" ]]; then
    echo "[WARN] Missing ${yazi_updater}; skipping latest Yazi install."
    return 0
  fi

  echo "[INFO] Installing latest Yazi from guru via update-yazi.sh..."
  if ! sudo bash "$yazi_updater" --install; then
    echo "[WARN] update-yazi.sh failed; keeping repository Yazi package state."
  fi
}

configure_shell_runtime_exports() {
  echo "[INFO] Ensuring XDG_RUNTIME_DIR and PULSE_SERVER exports in user shell rc files"

  local rc
  for rc in "${HOME}/.bashrc" "${HOME}/.zshrc"; do
    if [[ -f "$rc" ]]; then
      if grep -q 'Hyprland audio runtime exports (added by gentoo-install-hyprland.sh)' "$rc"; then
        echo "[OK] Runtime exports already present in $rc"
      else
        {
          echo ''
          echo '# Hyprland audio runtime exports (added by gentoo-install-hyprland.sh)'
          echo 'export XDG_RUNTIME_DIR="/run/user/$(id -u)"'
          echo 'export PULSE_SERVER="unix:${XDG_RUNTIME_DIR}/pulse/native"'
        } >>"$rc"
        echo "[OK] Added runtime exports to $rc"
      fi
    else
      echo "[INFO] Shell rc file not found: $rc (skipping)"
    fi
  done
}

configure_flatpak_flathub() {
  echo "[INFO] Ensuring Flathub (stable) Flatpak remote is configured for user ${TARGET_USER}"

  if ! command -v flatpak >/dev/null 2>&1; then
    echo "[WARN] flatpak command not found; skipping Flatpak remote configuration."
    return 0
  fi

  # Only configure the main Flathub repo (no beta/testing remotes)
  if flatpak --user remote-list 2>/dev/null | awk '{print $1}' | grep -qx "flathub"; then
    echo "[OK] Flathub Flatpak remote already present for user ${TARGET_USER}"
  else
    if flatpak --user remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo; then
      echo "[OK] Added Flathub Flatpak remote (user scope)."
    else
      echo "[WARN] Failed to add Flathub Flatpak remote; you may need to configure it manually."
    fi
  fi
}

HYPR_PACKAGES=(
  app-arch/7zip
  app-crypt/gcr
  # app-misc/app2unit   # need find source for this
  app-misc/fastfetch
  app-misc/ranger
  app-misc/tmux
  app-misc/nwg-look
  app-misc/yazi
  app-shells/starship
  app-shells/zoxide
  dev-lang/python
  dev-util/hyprwayland-scanner
  dev-libs/libdbusmenu
  dev-libs/newt
  gui-apps/awww
  gui-apps/clipman
  gui-apps/grim
  gui-apps/quickshell
  # Required by newer hyprpaper releases during cmake configure
  gui-libs/hyprwire::hyproverlay
  gui-apps/hypridle::hyproverlay
  gui-apps/hyprlock::hyproverlay
  gui-apps/hyprpaper::hyproverlay
  gui-apps/nwg-drawer
  gui-apps/nwg-displays
  gui-apps/hyprshot::hyproverlay
  gui-apps/slurp
  gui-apps/swappy
  gui-apps/swaync
  gui-apps/uwsm
  gui-apps/waybar
  gui-apps/wlogout
  gui-apps/wofi
  gui-apps/wlr-randr
  gui-apps/wl-clipboard
  gui-apps/waypaper
  gui-libs/gdk-pixbuf-loader-webp
  gui-libs/hyprcursor::hyproverlay
  gui-libs/xdg-desktop-portal
  gui-libs/xdg-desktop-portal-gtk
  gui-libs/xdg-desktop-portal-hyprland::hyproverlay
  gui-libs/hyprutils
  gui-libs/hyprland-qt-support
  gui-libs/hyprland-guiutils
  gui-wm/hyprland::hyproverlay
  media-libs/libavif
  media-sound/cava
  media-video/ffmpegthumbnailer
  media-video/pipewire
  media-video/wireplumber
  media-libs/alsa-lib
  media-plugins/alsa-plugins
  media-libs/libshumate
  media-libs/mesa
  media-sound/alsa-utils
  media-sound/pavucontrol
  media-sound/pamixer # C++17 env fix applied via ensure_pamixer_cxx17_fix
  media-sound/playerctl
  media-sound/pavucontrol
  media-libs/libcanberra
  media-video/mpv
  #  media-video/vlc  # Causes build failures not essential
  net-wireless/bluez
  net-wireless/bluez-tools
  net-misc/networkmanager
  app-emulation/virt-viewer
  sys-apps/bat
  sys-apps/ripgrep
  sys-apps/ugrep
  sys-kernel/installkernel
  sys-fs/ncdu
  sys-apps/eza
  sys-auth/rtkit
  sys-apps/flatpak
  www-client/google-chrome
  x11-misc/matugen
  x11-misc/dmenu
  x11-misc/rofi
  x11-misc/wallust
  x11-misc/xdg-user-dirs
  x11-terms/alacritty
  x11-terms/kitty
  x11-libs/libdrm
  xfce-base/thunar
  xfce-base/tumbler
  xfce-base/xfce4-panel
  xfce-base/libxfce4windowing
  xfce-base/libxfce4ui
  xfce-base/exo
)

KERNEL_MAINT_PACKAGES=(
  app-admin/eclean-kernel
  dev-python/zstandard
)


FONTS=(
  media-fonts/cardo
  media-fonts/cascadia-code
  media-fonts/dejavu
  media-fonts/fira-code
  media-fonts/fontawesome
  media-fonts/hack
  media-fonts/jetbrains-mono
  media-fonts/nerdfonts
  media-fonts/droid
  media-fonts/victor-mono
  media-fonts/fantasque-sans-mono
  media-fonts/noto
  media-fonts/noto-emoji
  media-fonts/source-code-pro
  media-fonts/symbols-nerd-font
  media-fonts/urw-fonts
)

SET_DARK_ONLY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
  --set-dark)
    SET_DARK_ONLY=1
    shift
    ;;
  -h | --help)
    echo "Usage: $0 [--set-dark]"
    echo "  --set-dark   Only configure GTK dark theme for current user and exit."
    exit 0
    ;;
  *)
    echo "Unknown option: $1" >&2
    exit 1
    ;;
  esac
done

if [[ "$SET_DARK_ONLY" -eq 1 ]]; then
  configure_gtk_dark_theme
  echo "[DONE] GTK dark theme configured."
  exit 0
fi

echo "[INFO] Starting Gentoo Hyprland package installation"
ensure_use_flags
ensure_overlay_keywords
ensure_video_cards
ensure_gentoo_rsync_repo
ensure_sudoers_dropin
ensure_logind_lid_ignore
ensure_hyproverlay_repo
ensure_grub_bootloader_when_efi_manager_detected
ensure_pamixer_cxx17_fix
ensure_pipewire_use_fix
ensure_virt_viewer_portage_fixes
ensure_discord_license_acceptance
ensure_kernel_postinst_efi_update
ensure_kernel_check_report_hook
prebuild_problematic_binaries
install_list "Hyprland stack" "${HYPR_PACKAGES[@]}"
install_latest_yazi_from_script
install_list "Kernel maintenance" "${KERNEL_MAINT_PACKAGES[@]}"
ensure_gdk_pixbuf_loaders_cache
configure_shell_runtime_exports
ensure_nerdfonts_workdir_override

install_list "Fonts" "${FONTS[@]}"

configure_ly
configure_pipewire
configure_flatpak_flathub
configure_gtk_dark_theme

echo "[DONE] Hyprland environment packages, ly login manager, and PipeWire audio stack ready."
