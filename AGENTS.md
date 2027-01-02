# AGENTS.md

Instructions and operating guidelines for AI agents working in `gentoo-ddubs`.

---

## 1. Repository Purpose & Architecture

`gentoo-ddubs` is a reproducible configuration repository and snapshot of a Gentoo Linux desktop environment (Hyprland Wayland compositor primary, OxWM/DWM X11 fallback), tailored for Proxmox VMs and bare-metal installations.

### Directory Structure
- **`system/`**: Reference Gentoo system snapshot captured from the active installation.
  - `system/etc/portage/`: Repository copy of the host's `/etc/portage` (make.conf, package.* snippets, repos.conf, binrepos.conf, etc.).
  - `system/var/lib/portage/world`: Selected package world set.
  - `system/etc/`: Other system configuration files (`fstab`, `locale.gen`, `sudoers.d/`, `systemd/`, etc.).
  - `system/boot/`: Boot configuration snapshots (`config-*`).
  - `system/usr/src/linux/.config`: Kernel configuration.
- **`dotfiles/`**: User-level configuration trees deployed into `$HOME` by `scripts/deploy-dotfiles.sh`.
  - `home/.config/hypr/`: Hyprland configuration, binds, window rules, themes, and helper scripts.
  - `home/.config/suckless/`: Dunst, picom, rofi, sxhkd, and suckless scripts.
  - `home/.dwm/`: DWM session bootstrap.
- **`scripts/`**: Operational tools, installers, kernel post-updaters, file manager switchers, and sync helpers.
  - `scripts/lib/common.sh`: Shared bash library providing standardized logging, error handling, privilege management (`need_root`), and Portage helpers (`portage_backup_file`, `portage_write_file`).
- **`docs/`**: System metadata exports (`emerge-info.txt`, `eselect-profile.txt`, `uname.txt`) and design/migration notes.

---

## 2. Core Operational Directives for Agents

### A. Automatic Portage Snapshot Sync
- **Rule**: Whenever changes are made to `/etc/portage` on the local host (such as modifying `make.conf`, adding entries to `package.accept_keywords`, `package.use`, `package.mask`, `package.unmask`, `repos.conf`, or `package.env`), **automatically sync those changes** to `system/etc/portage/` in this repository.
- **Exclusions**:
  - **Never** sync `/etc/portage/gnupg/` (contains private keys and keyring secrets).
  - **Never** sync backup or temporary files (`*.bak*`, `*~`, `.#*`, `._cfg*`, `oztest`).
- **Command reference**:
  ```bash
  rsync -avP --delete \
    --exclude='gnupg/***' \
    --exclude='*.bak*' \
    --exclude='*~' \
    --exclude='.#*' \
    --exclude='._cfg*' \
    --exclude='oztest' \
    /etc/portage/ system/etc/portage/
  ```

### B. Prompt Before Syncing Other `/etc` Files
- **Rule**: For files in `/etc` **outside** of `/etc/portage` (e.g., `/etc/fstab`, `/etc/systemd/`, `/etc/sudoers.d/`, `/etc/locale.conf`, `/etc/alsa/`, `/etc/default/grub`), **DO NOT** sync them automatically.
- **Action**: Always prompt the user before modifying or syncing files into `system/etc/` outside of `system/etc/portage/`. List the specific files that diverged and ask if the user wants those changes captured in the repository.

### C. Maintain CHANGELOG.md
- **Rule**: Always update `CHANGELOG.md` whenever modifications, fixes, new scripts, or configuration updates are made.
- Place new entries under the current month and year heading (e.g., `## Jan 2027`). Follow the concise bullet-point style established in the changelog.

### D. Commit Discipline
- **Rule**: **NEVER** commit changes to git unless the user explicitly requests a commit. Staging and editing files is allowed, but `git commit` requires explicit approval.

---

## 3. Gentoo & Portage Best Practices

1. **Never Save Backups Inside `/etc/portage/`**:
   - Portage evaluates **every** regular file inside `package.*` directories as active configuration. A file named `package.use/waypaper.bak` is parsed by Portage and will cause conflicting USE flags or syntax errors.
   - Use `portage_backup_file` from `scripts/lib/common.sh`, which places backups in `/root/portage-backups/` outside the Portage search path.
2. **Keyword Architecture**:
   - The host system uses stable `amd64` globally (`ACCEPT_KEYWORDS` in `make.conf` is unset/stable).
   - Targeted `~amd64` testing keywords are placed in granular files inside `/etc/portage/package.accept_keywords/` (e.g., `neovim`, `kernel`, `yazi`, `zz-misc-gentoo`).
   - Group related dependencies together (for example, `neovim`, `luv`, `libuv`, and `tree-sitter-diff` live in `package.accept_keywords/neovim`).
3. **Python Target Handling**:
   - Global default is `python3_14` (matches official binary packages).
   - For packages requiring `python3_13` (e.g., GURU overlay apps like `waypaper`, `variety`), assign per-package USE overrides in `/etc/portage/package.use/zz-autounmask` or dedicated snippets (`python_targets_python3_13`).
4. **Verifying Configuration**:
   - Check world file consistency: `sudo emaint --check world`
   - Test dependency resolution without merging: `emerge -pv <atom>` or `emerge -p -uD --newuse --with-bdeps=y @world`
   - Check effective environment variables: `portageq envvar <VAR>` (e.g., `portageq envvar ACCEPT_KEYWORDS PYTHON_TARGETS`)

---

## 4. Scripting Conventions

- **Shell Requirements**: All shell scripts must start with `#!/usr/bin/env bash` and `set -euo pipefail`.
- **Shared Library**: Source `scripts/lib/common.sh` using:
  ```bash
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  # shellcheck disable=SC1091
  . "${SCRIPT_DIR}/lib/common.sh"
  ```
- **Privilege Escalation**: Use `need_root "$@"` or `require_root` from `lib/common.sh` instead of hardcoding raw `sudo` calls across the script.
- **Verification**:
  - Check syntax: `bash -n scripts/<script_name>.sh`
  - Lint: `find scripts/ -type f -name "*.sh" -exec shellcheck -x {} +`
  - Formatting: `shfmt -i 2 -ci -bn -w scripts/<script_name>.sh`
