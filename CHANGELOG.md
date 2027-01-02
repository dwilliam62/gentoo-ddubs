# Changelog

All notable changes to this project will be documented in this file.

## Jan 2027

- Created `AGENTS.md` with guidelines and operating protocols for AI agents
  - Codified mandatory rule to automatically sync `/etc/portage` changes with `~/gentoo-ddubs/system/etc/portage` (excluding `gnupg/` keys and backup files)
  - Codified mandatory rule to prompt the user before syncing any `/etc` changes outside of `/etc/portage` to `system/etc`
  - Codified rules for ongoing `CHANGELOG.md` updates and commit discipline
  - Documented repository architecture, Portage configuration best practices, and script development standards
- Synchronized `system/etc/portage` with host `/etc/portage` configuration
  - Synced `make.conf` (restored host optimizations `-march=x86-64-v3`, binhost configuration, and `VIDEO_CARDS="virgl intel i915"`)
  - Synced granular `package.accept_keywords` files (`contour`, `edgets`, `guru`, `hyproverlay`, `kernel`, `libgit2`, `luciole`, `neovim`, `tree-sitter-markdown-inline`, `yazi`, `zig`, `zz-misc-gentoo`)
  - Synced `package.use`, `package.mask`, `package.unmask`, `package.env`, `package.keywords`, `binrepos.conf`, `repos.conf`, and `savedconfig`
  - Cleaned up obsolete entries, removed stale mask/use files, and pruned repository test artifacts
- Resolved Neovim 0.13.0 and luv 1.53.0.1 dependency masking blockers
  - Added `dev-libs/libuv ~amd64` and `dev-libs/tree-sitter-diff ~amd64` to `package.accept_keywords/neovim`
  - Verified dependency resolution resolves with zero backtracking and unblocks Neovim updates

## Dec 2026

- Added `scripts/set-default-filemgr.sh` to manage default file manager settings
  - Supports `thunar`, `nautilus`, `files` (GNOME Files alias), `dolphy`/`dolphin`, `luciole`, and `yazi`
  - Added `-h/--help` for usage instructions and `-l/--list` to inspect current settings and view installation status across all supported file managers
  - Validates that the selected file manager is installed before applying changes, automatically installing missing packages via `sudo emerge -av` or helper scripts (`install-luciole.sh` / `update-yazi.sh`)
  - Configures XDG default MIME associations (`inode/directory` and `application/x-directory`) via `xdg-mime` and updates `~/.config/mimeapps.list`
  - Updates Hyprland `$files` assignment in `~/.config/hypr/UserConfigs/01-UserDefaults.conf`
  - Generates `~/.local/share/applications/yazi.desktop` when configuring Yazi to ensure terminal file manager integration
  - Integrates with `xdg-desktop-portal`: sets `org.freedesktop.impl.portal.FileChooser=luciole;gtk` in `~/.config/xdg-desktop-portal/portals.conf` when Luciole is chosen, and restores `gtk` when switching to other file managers
- Added image, video thumbnailing, and archive packages to default install in `scripts/gentoo-install-hyprland.sh`
  - Added `media-video/ffmpegthumbnailer` for video filmstrip thumbnails
  - Added `app-arch/7zip` for encrypted 7z archive support
  - Added `gui-libs/gdk-pixbuf-loader-webp` for WebP image support
  - Added `media-libs/libavif` and enabled `USE="gdk-pixbuf"` in `ensure_use_flags()` (`/etc/portage/package.use/hyprland-qt`) for AVIF image loader support
- Hardened system configuration against update overwrite and config drift
  - Migrated `/etc/sudoers` privilege rules to drop-in file `system/etc/sudoers.d/10-custom` (`%wheel` and `dwilliams` `NOPASSWD: ALL` with `0440` permissions)
    - Replaced main `/etc/sudoers` with clean upstream stock that includes `@includedir /etc/sudoers.d` and updated LLVM toolchain secure_path (`/usr/lib/llvm/{20..23}/bin`)
    - Prevents future `app-admin/sudo` updates from triggering interactive `._cfg0000_sudoers` conflict prompts or risking permission loss
  - Added systemd logind lid-switch drop-in override (`system/etc/systemd/logind.conf.d/00-lid-ignore.conf`)
    - Explicitly sets `HandleLidSwitch=ignore`, `HandleLidSwitchExternalPower=ignore`, and `HandleLidSwitchDocked=ignore`
    - Replaced main `/etc/systemd/logind.conf` with clean stock upstream, permanently preventing `sys-apps/systemd` upgrades from attempting to revert laptop lid close to sleep/suspend
  - Preserved customized GRUB configuration in `system/etc/default/grub`
    - Retained saved default entry (`GRUB_DEFAULT=saved`, `GRUB_SAVEDEFAULT=true`), 12-second menu timeout, and `GRUB_DISABLE_BOOTNEXT=true` while pruning stale `._cfg0000_grub` files
  - Added `system/etc/portage/package.use/papers` with `>=app-text/papers-51.1 introspection`
    - Satisfies `gnome-extra/sushi-51.3` (previewer for `gnome-base/nautilus`) dependency requirements and removed obsolete `._cfg0000_zz-autounmask`
  - Updated helper and maintenance scripts:
    - `scripts/gentoo-install-hyprland.sh`: Added `ensure_sudoers_dropin` and `ensure_logind_lid_ignore` to automatically establish `/etc/sudoers.d` and `/etc/systemd/logind.conf.d` drop-ins during bootstrap
    - `scripts/sync-from-vm.sh` and `scripts/sync-gentoo-cfg.sh`: Extended system snapshot routines to capture `/etc/sudoers.d`, `/etc/sudoers`, `/etc/default/grub`, and `/etc/systemd/logind.conf.d`
- Fixed fastfetch image logo support
  - An update rebuilt `app-misc/fastfetch-2.70.0` without the `imagemagick` USE flag, so image logo configs failed with `JsonConfig Error (logo.type): Image logo types are not supported because Fastfetch was built without image logo support`
  - The 2.70.0 ebuild passes `-DENABLE_IMAGE_LOGO=$(usex imagemagick)`, so image logos require `USE=imagemagick`; the flag was never in `package.use`, so an autounmask flag was lost on the next update
  - Added `system/etc/portage/package.use/fastfetch` with `app-misc/fastfetch imagemagick`
  - Added `scripts/fix-fastfetch-image.sh` for other Gentoo systems: writes the `package.use` entry, rebuilds fastfetch, and verifies a `kitty-direct` logo loads (`--check` reports status)
- Added `scripts/sync-to-localhost.sh` to push Portage config updates from the repo snapshot to the live system
  - Copies only files from `system/etc/portage` that differ from `/etc/portage`, leaves live-only files untouched, and never deletes configuration
  - Changed files are backed up outside `/etc/portage` via `portage_backup_file` (default `/root/portage-backups`), so backups are not parsed as live config
  - Supports `--dry-run`/`-n`, `--help`, and optional path filters relative to `/etc/portage` (for example `package.mask/llvm`); a full dry-run currently reports 47 differing files because the live host has drifted from the snapshot
  - Used to sync `package.mask/libgit2-cargo-c`, `package.mask/llvm`, and `package.use/llvm-core` to the host; `package.accept_keywords/zig` already matched
- Added `dev-lang/zig-bin` 0.17.1 via `system/etc/portage/package.accept_keywords/zig`
  - New file: `dev-lang/zig-bin ~amd64`. `x11-misc/ly-1.5.0::guru` needs the package, and `~amd64` is needed because 0.17.1 is not marked stable
  - `emerge -pv dev-lang/zig-bin` now resolves to `dev-lang/zig-bin-0.17.1:0.17`; `0.15.2:0.15` is still installed, so both slots coexist
- Fixed the `libclc` 23 / `mesa_clc` 22 dependency conflict
  - `dev-util/mesa_clc-26.2.7` (and `media-libs/mesa` 26.x) support LLVM up to 22 and require `=llvm-runtimes/libclc-22*`
  - `llvm-runtimes/libclc` is unslotted (`SLOT=0`), so the visible `libclc-23.1.6` could only replace `libclc-22.1.8`, which Portage skipped with a conflict warning on every `@world` update
  - `package.mask/llvm` now masks `>=llvm-runtimes/libclc-23` instead of the stale `>=llvm-core/libclc-22` (category was renamed upstream), keeping `libclc-22` until mesa supports LLVM 23
  - `package.use/llvm-core` no longer sets `llvm_slot_21` on `llvm-runtimes/libclc`; libclc has no `llvm_slot_*` USE flags and its LLVM version follows the package version
- `gui-apps/waybar` 0.16.0 now merges: the reload fix is upstream
  - The 0.16.0 merge failed in `eapply_user`: the user patch `99-waybar-per-process-app-id.patch` (written for 0.15.0) no longer applies (`Hunk #1 FAILED at 3`, `Hunk #2 FAILED at 268`)
  - Upstream 0.16.0 passes `Gio::APPLICATION_NON_UNIQUE` in `src/client.cpp`, which fixes the reload crash, so the patch is obsolete from 0.16.0 on
  - `scripts/fix-waybar-reload-crash.sh` now checks the best visible Waybar version: on 0.16.0 or newer it removes the obsolete patch and rebuilds instead of writing it again; `--check` reports the obsolete patch
  - `gentoo-waybar-issue.md` records the upstream fix and the failed merge
- `dev-libs/libgit2` masked below 1.10.0 instead of below 1.9.3
  - The old `package.mask/libgit2-cargo-c` line `>=dev-libs/libgit2-1.9.3` also masked the 1.9.x releases that eza and cargo-c need
  - `>=dev-libs/libgit2-1.10.0` keeps 1.9.x (eza needs `=1.9*`; wezterm and cargo-c need `<1.10.0`) and blocks the skipped 2.0.0 update
- Added and overhauled `scripts/install-luciole.sh`
  - Replaced hardcoded script with a robust management script for `gui-apps/luciole` from the GURU overlay
  - Added `-h/--help`, `-i/--install-stable`, `-d/--daily-build`, `-s/--status`, and `-u/--uninstall`
  - Automatically detects if the GURU repository is already enabled, installs `eselect-repository` if missing, and synchronizes overlay metadata
  - Configures `package.accept_keywords` for stable release (`~amd64`) vs daily build (`**`) with automated backups via `lib/common.sh`
  - Integrated `lib/common.sh` styling (colors, status icons, step logging) and privilege escalation via `need_root`
- Portage configuration & dependency fixes for system updates
  - Added `~amd64` keywords for `dev-libs/libuv` and `dev-libs/tree-sitter-diff` (required by `app-editors/neovim-0.13.0`)
  - Enabled `dbus` USE flag on `net-wireless/wpa_supplicant` for NetworkManager WiFi support
  - Unblocked world update slot conflicts, enabling smooth upgrades for Qt 6.12 (`gui-apps/quickshell`) and Go 1.27.4 packages
- Updated GRUB theme
  - Updated `GRUB_THEME` in `etc/default/grub` from `gentoo_glass` to `gentoo_purple`
  - Installed `/boot/grub/themes/gentoo_purple` on the host as a purple variant of `gentoo_glass` (purple-shifted gradient/logo, purple selection borders, `#7d4fbf` title/countdown text)
  - Updated only the `GRUB_THEME` line in the live `/etc/default/grub` and regenerated `/boot/grub/grub.cfg`; other host GRUB settings were preserved and both files were backed up

## Nov 2026

- Hardened `tui-installer` (vendored from `oddlama/gentoo-install`)
  - `disk_create_luks` and `disk_create_gpt` referenced `$id` without ever assigning it, so any LUKS layout aborted with `id: unbound variable` after `cryptsetup luksFormat` and before the header backup; the id is now taken from the action's own arguments, and the header backup falls back to the new id when the container is created on a raw device
  - an empty answer to "Do you really want to apply this disk configuration?" meant yes, so one stray Enter wiped every listed disk; the prompt now defaults to no via the new `ask_no`
  - the stage3 tarball is downloaded and signature-checked before the disks are touched, instead of afterwards: a mirror outage or an invalid signature used to leave the machine wiped with no operating system
  - a failed tarball or `.DIGESTS` download, or a mirror that lists no matching tarball, now aborts with the URL; previously `wget` failures were ignored and the empty name from an unmatched file listing was passed on as a broken request, so the install carried on and failed later at extraction. The accepted fingerprints are documented in `gentoo.conf.example`
  - `--chroot <DIR> [CMD...]` now runs `CMD...` inside the chroot; every argument after the directory used to be rejected as `Invalid option`, and `--chroot` without a directory crashed with `$2: unbound variable` instead of a usage error (same guard for `-c/--config`)
  - `__install_gentoo_in_chroot` is now rejected unless `EXECUTED_IN_CHROOT=true`, so running it directly as root can no longer clear the live system's root password and emerge into the live environment
  - the LUKS passphrase is unset before the in-chroot phase, so `emerge` and every build job no longer inherit `GENTOO_INSTALL_ENCRYPTION_KEY` for the whole installation
  - the stage3 `.DIGESTS` signature is verified in a throwaway keyring, and the fetched key must match a pinned Release Engineering fingerprint (`13EB…2910` weekly key or `D99E…72058` release key, overridable via `STAGE3_GPG_FINGERPRINTS` in `gentoo.conf`); before, whatever key already sat in the caller's keyring could vouch for the tarball
  - if the install aborts between clearing and setting the root password, an `EXIT` trap locks the target's root account again instead of leaving it passwordless (and thus reachable over ssh)
  - `/tmp/gentoo-install` is created `0700`, and the installer refuses to continue if it is a symlink or is owned by another user; it holds the mounted target root, the LUKS header backups and the uuid store, and was left `0755` where any local user could read the volume keys
  - the `FEATURES` written for `ENABLE_BINPKG` now extends the existing value (`FEATURES="${FEATURES-} ..."`) instead of adding a second assignment that overrode whatever the stage3 or a drop-in enabled; `EMERGE_DEFAULT_OPTS` in the chroot is appended to in the same way, so options like `--keep-going` survive
  - the clock fallback asks `https://example.com` instead of `http://` and parses the `Date` header as UTC, which plain http let anyone on the path rewrite and which was previously applied in the live environment's timezone
  - the optional archiso-zfs helper is fetched with `curl -f` into a file whose sha256 is printed, then run with `bash`, instead of being piped into a shell that executed HTTP error pages and hid the script's exit status; its URL is pinned to the reviewed commit `01427bd` rather than upstream `master`, so the code cannot differ from what was audited without a deliberate edit to `config.sh`
  - the archzfs repository the same helper needs is now set up by the installer before the helper runs (pinned `DDF7…D9D76` fingerprint, `SigLevel = Required`, https-only mirrors), and the helper's own init is thereby skipped; it trusts the collidable short id `F75D9D76` and appends two plain `http://` servers, so an on-path attacker who won the short-id race chose the key that pacman would then trust
  - that setup now says `pacman is present, but pacman-key is not` instead of failing with `Could not initialize the pacman keyring`, and both the Gentoo branch and `README.md` state that zfs cannot be installed automatically on a Gentoo live medium: `pacman` is only ever used inside the Arch live environment, the installed system gets `sys-fs/zfs` from portage
  - `tests/shellcheck.sh` now also lints `scripts/dispatch_chroot.sh`, which the chroot `exec`s but nothing sources, and no longer hides the first failing check behind the last
- `update.sh` reports which packages failed to merge
  - The apply log was deleted immediately after the pipeline, before the failure branch read it, so `failed_packages_from_log` always parsed a missing file; `--keep-going` runs that merged most of `@world` ended with `Update failed. No post-update report generated.` and no `Post-Update-*-Report.md`
  - The log is now removed after the failure branch has read it, so a partial run lists the failed atoms and records them under `Failed Packages` in the report
- `after-kernel-update.sh` survives a broken `dev-python/zstandard`
  - The 2026-11-25 `--apply` run pulled `app-arch/zstd` 1.6.0, which dropped the deprecated `ZSTD_copyCCtx`; the installed `zstandard` extension had been built against 1.5.7, so `eclean-kernel` aborted with `ImportError: .../_cffi...so: undefined symbol: ZSTD_copyCCtx` and `update.sh` ended with `after-kernel-update.sh failed`
  - The script now recognises that import failure, rebuilds `dev-python/zstandard` in place and continues; it builds from source (`--getbinpkg=n --usepkg=n`) because the binhost package was built against the previous libzstd as well and reinstalling it changed nothing
  - A broken extension is only rebuilt when `zstandard` is installed at all, so hosts whose `eclean-kernel` lacks the `zstd` USE flag are untouched
  - `eclean-kernel` failing is now a warning, not a fatal error: pruning is retention housekeeping and must not stop `/usr/src/linux` and `grub.cfg` from being updated for the kernel that was just installed (the previous run exited before regenerating GRUB)
- Waybar no longer dies silently on a bad include
  - A zero-byte `~/.config/hypr/waybar/UserModules` made jsoncpp fail with `Error parsing JSON: * Line 1, Column 1`; Waybar exits before drawing anything, the message names no file, and the only visible symptom is "no bar"
  - New `scripts/check-waybar-config.sh` resolves the config's `include` list and names the file that is empty, missing or invalid, accepting the comments and trailing commas jsoncpp allows so it never reports a document Waybar itself accepts
  - KooL's `WaybarStartup.sh` runs it before launching, so the reason is recorded in `waybar-startup.log` instead of leaving an empty screen
- `gui-apps/waybar` is built with the modules the bar config uses
  - `system/etc/portage/package.use/waybar` enables `mpris network pulseaudio tray`; the bar logged `Unknown module` for all four and rendered empty slots
  - `emerge -pv` shows only waybar itself rebuilding - no new dependencies
- The patched Waybar launcher now lives in the repo
  - The include check sat in KooL's `~/.config/hypr/scripts/WaybarStartup.sh`, which is outside the repo and is replaced wholesale by dots updates, so the check silently disappeared
  - `dotfiles/home/.config/hypr/scripts/WaybarStartup.sh` carries the patched launcher, so `scripts/deploy-dotfiles.sh` restores it after an update; re-deploy after any KooL update
- `package.use/llvm-core` snapshot matches the host again
  - Upstream moved `llvm-core/libclc` to `llvm-runtimes/libclc`; the drift check reported the repo snapshot as stale
- `update.sh` survives Haskell ABI breakage
  - A `--apply` run used to abort as soon as a `dev-haskell` package died in `src_configure` with `//==-- Please, run 'haskell-updater' to fix broken packages --==//` (seen with `dev-haskell/tls-2.1.5`), leaving the rest of `@world` unmerged
  - Portage sub-slots cannot track GHC/library ABI hashes, so the apply step now recognises that message, runs `haskell-updater --all` and retries the update once
  - When `haskell-updater` is not installed the run explains how to add it (`app-admin/haskell-updater` is `~amd64`) instead of stopping without a hint
  - emerge output is teed to a temporary log, so the failure is detectable while progress still reaches the terminal
  - `--apply` passes `--keep-going`, so one failing ebuild no longer holds back the merge of the rest of `@world`
  - `--eval`/`--dry-run` now warn before the fact when `ghc-pkg check` reports broken installed packages, or when `dev-lang/ghc` or `dev-haskell/*` packages are queued for upgrade
  - New `--haskell-only` mode runs `haskell-updater --all` and exits without syncing, for repairing the Haskell stack on its own
  - `--haskell-only` accepts extra atoms and forwards them to emerge (`haskell-updater --all -- dev-haskell/tls`), so one broken dependency can be targeted
  - The Haskell warning is also written into `precheck-<DATE>.md` under `## Haskell Rebuild Required`, not just printed
  - `Post-Update-<DATE>-Report.md` is now written even when `--keep-going` leaves packages unmerged, listing them under `## Failed Packages` with an `incomplete` status
- Refactored all 29 scripts onto a shared library
  - Added `scripts/lib/common.sh` (with `scripts/lib/README.md` documenting the API)
    - Colours, icons and helpers: `log_info`/`log_ok`/`log_warn`/`log_err`, `die`, `step`, `run_step`/`run_summary`, `have`, `require_cmd`, `need_root`/`require_root`, `portage_conf_file`, `pkg_installed`, `version_ge`
    - `portage_conf_file` handles configs that are either a file or a per-package directory
    - Output honours `NO_COLOR` and non-tty stdout, so icons/colours are now consistent everywhere
  - Every script sources it through an absolute `SCRIPT_DIR`, so scripts run from any cwd
  - Each script keeps its historical message prefix and layout (e.g. `[migrate-efi-to-grub]`, `[after-kernel-update]`) as thin wrappers
  - Steps that fail now surface in a `run_summary` and set a non-zero exit status (`cleanup.sh`, `post-install-cleanup.sh`)
- Fixed correctness and safety bugs
  - `update.sh`: post-update report dropped one package row (off-by-one); the `sudo` re-exec lost `JUST_OXWM`; `emaint sync -a` errors were silently ignored
  - `install-grub-efi.sh`: NVMe/mmcblk devices were truncated to `/dev/nvme0n`; `df` output could wrap on long device names; GRUB target arch is detected instead of hardcoded x86_64
  - `manage-efi-boot.sh`: `--set-default` replaced the whole `BootOrder`; the initramfs was not copied next to `vmlinuz.efi` (unbootable after module changes); `--switch-grub`/`--switch-efi` now prioritise an entry instead of discarding the others
  - `migrate-efi-to-grub.sh`: `BootOrder` is prepended to rather than replaced; the detected EFI mountpoint is reused for the boot-entry step instead of assuming `/boot/efi`
  - `after-kernel-update.sh`: `eclean-kernel -L auto` aborted (only `std`/`blspec` are valid layouts); BLS systems no longer fail trying to verify a GRUB menu they do not boot from
  - `sync-gentoo-cfg.sh`: `[[ -f /boot/config-* ]]` never expanded a glob; `emerge-info` is not a command (now `emerge --info`); sudo redirects no longer create root-owned log files
  - `gentoo-cfg-backup.sh`: under `sudo`, `whoami` captured `/root/.config` instead of the invoking user's home
  - `deploy-dotfiles.sh`, `install-fuse.sh`, `fix-variety.sh`, `install-weather-waybar.sh`: rewritten for idempotency, artifact checks and hard failure instead of continuing half-installed
  - `install-hyprmod.sh`: `--help` and unknown arguments are handled; `gentoo-install-hyprland.sh` passes Nix installer flags without re-globbing
  - Repeated `emerge` USE-flag writes are idempotent; `lspci` GPU detection is de-duplicated; `eselect` module probing no longer assumes a fixed module name
- Lint: shellcheck-clean at warning level across all scripts
  - Fixed dead variables, `local` masking exit status (SC2155), literal `=~` matching (SC2076), sudo redirects (SC2024) and unquoted pattern removal (SC2295)
  - Seven `SC2016` notes remain by design: awk field references and a runtime-expanded `$(id -u)` written into shell rc files
  - shellcheck is not installable here (masked `~amd64`, pulls masked `dev-haskell/aeson`), so the official static binary is used
- Reworked `scripts/install-contour.sh`
  - Added `--check-only` and `--help`; check-only writes the Portage configuration, skips Steps 1–2 (overlay setup), reports Qt USE overrides, and previews the Qt rebuild and Contour emerge with `emerge --pretend` without merging anything
  - Trimmed the generated `/etc/portage/package.use/contour`: dropped `qml`, `vulkan` and `qtquick3d`, while keeping `opengl` on `qtbase`, `qtdeclarative` and `qtmultimedia` because their `opengl=` USE dependencies must match
  - Kept `sys-libs/zlib minizip` because the installed `virtual/minizip` (pulled in by `media-libs/assimp`) requires it; documented why `qml`/`vulkan` are not negated (`quickshell` hard-requires `qtbase[vulkan]`, and other `package.use` files enable `qml`)
  - Suppressed Portage's "binary packages have been ignored due to non matching USE" warning with `--binpkg-respect-use=y` on every emerge
  - Step 6 now uses `--oneshot` so the Qt dependencies stay out of `@world`; `@world` keeps only `gui-apps/contour`
  - Added non-fatal warnings when global `USE` or another `package.use` file turns `qml`/`vulkan` back on, followed by the effective per-package flags from `equery uses`
  - Handles both layouts for `package.accept_keywords`, `package.mask` and `package.use`: a missing path is created as a directory, an existing directory gets the dedicated snippet, and an existing single file only has the missing entries appended (with a `# managed by install-contour.sh` marker) instead of being overwritten
- Finished the remaining review findings
  - `after-kernel-update.sh` handles `vmlinuz-*` images as well as `kernel-*` when pruning, detecting the newest kernel, verifying artifacts and checking `grub.cfg` (exact image names only, not a loose `-<version>` match)
  - `after-kernel-update.sh` gained `--check`/`--dry-run`: it lists the /boot images it recognises, the prune decisions, the newest-kernel artifacts and the GRUB reference, changes nothing, and exits non-zero on problems. `/boot` is usually `0700 root`, so such hosts need `sudo` even for the check
  - `gentoo-install-hyprland.sh`: the truncating Portage writes (hyproverlay and gentoo `repos.conf`, `package.use/hyprland-qt`, `package.use/libdrm-gpu-cards`, `/etc/portage/env/cxx17-fix`, the Discord `package.license` entry) go through a `write_managed_file` wrapper that reports entries they would drop
  - `gentoo-install-hyprland.sh` also installs `/etc/kernel/postinst.d/90-after-kernel-update-check`, which appends an `after-kernel-update.sh --check` report to `/var/log/after-kernel-update-check.log` after every kernel install. It is deliberately separate from the EFI-copy hook, which GRUB-managed systems skip or have removed, and it never fails the merge
  - When GRUB manages the EFI entries, `gentoo-install-hyprland.sh` now removes a left-over `/etc/kernel/postinst.d/99-efi-update.sh` instead of only skipping its own install: the stale hook still ran on every kernel merge and exited non-zero when `/boot/efi` was not mounted
  - The report hook trims `/var/log/after-kernel-update-check.log` down to its last 500 lines once it passes 1 MiB, so repeated kernel installs cannot grow it forever on hosts without logrotate
  - `clone-repo-configs.sh` warns before replacing `package.use/mesa-gpu-cards`, `libdrm-gpu-cards`, `ly-login-manager` and `audio-runtime`, which it used to truncate silently
  - Audited `tui-installer/scripts/main.sh`: its only truncating Portage write is `repos.conf/gentoo.conf`, in the stage3 chroot it just created, so it keeps the plain write
  - Audited `install-grub-efi.sh`, `manage-efi-boot.sh` and `install-fuse.sh`: none of them write to `/etc/portage` (they only touch `/boot`, the EFI variables, `/etc/modules-load.d`, `/etc/fuse.conf` and `/dev/fuse`), so none need a drift warning
  - Audited the remaining truncating writes outside `/etc/portage`: `install-warp-desktop.sh`, `deploy-dotfiles.sh`, `mask-nintendo-hid.sh`, `mask-nintendo-hid.sh`'s dummy eclass and `set-default-pointer-theme.sh` only overwrite files they own (the last one backs up first), and `install-fuse.sh` now appends `fuse` to an existing `/etc/modules-load.d/fuse.conf` instead of truncating a file that may list other modules
  - `scripts/lib/common.sh`: `warn_drift_from_managed <path> <content>` reports host-specific entries a managed write would drop; `install-contour.sh`, `set-glaze-7-hl-fix.sh` and `update-yazi.sh` now call it before replacing a file
  - `warn_drift_from_managed` normalizes both sides of the comparison (comments stripped, whitespace collapsed, lines trimmed), so an indented file no longer reports entries that the rewrite writes verbatim; it is documented as being for one-entry-per-line Portage files only
  - `gentoo-install-hyprland.sh`: added `ensure_overlay_keywords` with explicit per-atom `~amd64` entries instead of blanket `*/*::<overlay>` lines (an existing blanket entry is respected, so nothing is appended), plus `dev-qt/qt5compat icu qml`, `dev-cpp/cpptrace unwind`, the Python 3.13 target block and `media-plugins/alsa-plugins`
- Followed `docs/fix-contour-plan.md` on the source host and fixed what it exposed
  - Added `portage_backup_file`/`portage_write_file` to `scripts/lib/common.sh` (`PORTAGE_BACKUP_DIR`, default `/root/portage-backups`): the previous contents are backed up outside `/etc/portage` and unchanged files are not rewritten, because Portage reads every regular file inside `package.*` directories and a `*.bak` left in place becomes live configuration
  - `install-contour.sh` writes its three managed files through that helper, so a rerun no longer silently discards hand-added flags
  - `install-contour.sh` warns when any of its three managed files already holds entries the new contents would drop (the `qtbase[vulkan]` that installed `gui-apps/quickshell` requires, for example) and points at a separate `-extra` snippet
  - `install-contour.sh`, `update.sh`, `update-yazi.sh`, `install-hyprmod.sh`: `app-eselect/eselect-repository` is installed with `--oneshot` and stays out of `@world`
  - `set-glaze-7-hl-fix.sh` and `update-yazi.sh` no longer truncate an existing mask file or `repos.conf` entry in place
  - `docs/fix-contour-plan.md`: the Phase 2.8 backup recipe copies outside `/etc/portage`; rows 8 and 9 match the script's backup and `--oneshot` behaviour
  - `set-glaze-7-hl-fix.sh`: the check-mode advice lines and the final summary printed a literal `\n\n` (their printf formats carried escaped backslashes); they now emit real line breaks
- Hardened `scripts/install-hyprmod.sh`
  - Re-execs through `need_root`, so creating `/etc/portage/package.accept_keywords` no longer fails with a bare “Permission denied” on fresh hosts; Portage commands run without repeated `sudo`
  - Detects `ARCH` with `portageq envvar ARCH` instead of hardcoding `~amd64`, and anchors the duplicate check so a commented-out entry is not mistaken for an active one
  - Verifies that the `edgets` repository is enabled and synced, failing with an actionable message instead of continuing to a confusing “hyprmod installation failed”
  - Added `--check-only`, which reports repository/keyword state and previews `emerge -p -v gui-apps/hyprmod` without changing anything
  - Uses `--ask` only on a terminal, so unattended runs do not block, and verifies the `hyprmod` executable after the merge

## Oct 2026

- Added `scripts/fix-waybar-reload-crash.sh`
  - Waybar aborts on reload when a second bar is running
  - `pkill -SIGUSR2` is what the KooL dots send on lid, monitor and wallpaper events
  - Installs a Portage user patch giving each Waybar process its own D-Bus app id, then rebuilds
  - `--check` reports status, `--test` reproduces and verifies the crash, `--remove` backs it out
- Added `gentoo-waybar-issue.md`
  - Symptom, cause, evidence and maintenance notes for the above

## Sep 2026

- Added scripts/set-glaze-7-hl.sh 
    - Hyprland doesn't support glaze v8.0 
    - Script masks glaze and will optionally reubild Hyprland


## Aug 2026

- Added `install-contour` script
- Added `install-fuse` script
- Added `install-hyprmod` script
- Fixed `oxwm` build errors

## Jul 2026

- Fixed:
  - `update.sh` building oxwm failed on unbound variable

- Added:
  - Script `quickshell-qtcompact.sh`

## Jun 2026

- Updated:
  - `gentoo-install-hyprland` script
    - Chaned default from `efibootmgr` to `grub`
  - `yazi` build script to install current yazi bld
- Added:
  - Script to migrate `efibootmgr` to grub with current kernel
  - `oxwm` install script
    - Removed `oxwm` install from hyprland install
  - `clone-gentoo.sh` script
  - installs my config on blank systems
  - `ly` login mgr
  - `nwg-display`
  - `variety`
  - `docutils`
  - `pycairo`
  - `pygobject`
  - `waypaper`
  - python target fix to `make.conf`
  - `PYTHON_TARGETS="python3_13 python3_14"`
  - `PYTHON_SINGLE_TARGET="python3_14"`
- Added python overrides for:
  - `nwg-display`
  - `variety`
  - `docutils`
  - `pycairo`
  - `pygobject`
  - `waypaper`
- Added python target fix to `make.conf`
  - `PYTHON_TARGETS="python3_13 python3_14"`
  - # `PYTHON_SINGLE_TARGET="python3_14"`
- Added gentoo installer
  - From `https://github.com/oddlama/gentoo-install`
  - I had to patch it to get it to install
  - The patched version is now included
- Added python overrides for:
  - `nwg-display`
  - `variety`
  - `docutils`
  - `pycairo`
  - `pygobject`
  - `waypaper`
- Added python target fix to `make.conf`
  - `PYTHON_TARGETS="python3_13 python3_14"`
  - `PYTHON_SINGLE_TARGET="python3_14"`
    > > > > > > > fa38ee9d (Added tui-installer from GH oddlama/gentoo-install)

## May 2026

- Updated: `scripts/update.sh` Now calls kernel cleanup script
- Added `scripts/update-yazi.sh`
  - Checks existing version and updates to current build
- Updated `zig` compiler to v0.16.0 `oxwm` now compatible
- Reworked `/boot/efi` mount options
  - To prevent boot failure `can't mount /boot/efi`

## Apr 2026

- Added gdk-pixbuf/tumbler JPEG USE flags in ensure_use_flags.
- Added ensure_gdk_pixbuf_loaders_cache
- Called after the Hyprland package install.

## Mar 2026

- Removed source-build helper for `hyprland-qtutils` now that it is available via Portage/overlay.
- Added `gui-libs/hyprland-qtutils` to the Hyprland package list in `gentoo-install-hyprland.sh`.

## Jan 2026

- Added: `OxWM` Window Manager from `@tony,btw`
- GitHub repo [here](https://github.com/tonybanters/oxwm)
- Inspired by `dwm` built with `rust`
- Major re-do of the script
  - Added function in flatpak install to add flathub repo
  - Set `ly` login manager to `Hyprland` not `Hyprland-uwsm`
  - Added document describing project
    - `gentoo-insall-project-overview.md`
  - Walked through process found issues, missing pkgs
  - Wrong package names, conflicting USE flags
  - Added post install script `post-install-cleanup.sh`
  - Fixed `pamixer` compile issue
  - Fixed `pipewire` not starting
  - Added function to add current user to audio groups
  - Added function to set proper paths for `pamixer`
    - Adds them to `~/.zshrc` and/or `~/.bashrc`
      - Checks to see if already added to them
  - Updted hyprland dotfiles to v2.3.19-dev
  - Added `install-bugsvim.sh` script
    - clones and installs `bugsvim` Neovim config
    - Disabled `dev-lang/rust` and `llvim-core/clang`
      - Both are long builds
      - Nodejs is still there also a large build
  - Added `uwsm` package as `hyprland-uwsm` is default
    - In case someone leaves it at that and tries to login
  - Added `quickshell` package
  - Added solo script to build `hyprland-qtutils` from source
    - Gentoo does not have it in any repo I could find
  - Disabled `pamixer` as it won't build waiting for upstream fix
    - There is a potential workaround but for now leaving as-is
  - Added functions to the script to try to resolve common issues
    - slot conficts
    - USE flag autounmasking
    - If binary emerge fails switch to source build
    - `equery` wasn't detecting installed packages
      - Causing all packages to be rebuilt every time script ran
      - Switch to `qlist -I` faster, and works
    ```bash
     install_if_missing() {
         local pkg=$1
         if ! qlist -I "$pkg" > /dev/null 2>&1; then
             echo ">>> Installing $pkg..."
             sudo emerge --ask=n --verbose --oneshot "$pkg"
         else
             echo ">>> $pkg is already installed, skipping."
         fi
     }
    ```
  - Added check to suggest reboot and deep clean rebuild pkgs
  - Added "prebuild problem packages" function to fix python failures
  - Added script to fix gentoo default cursor issue in HL
    - Need to integrate into install script
  - Added Backup script for gentoo config
  - Added `--set-dark` flag set GTK themes to `Aiwaita-Dark`
  - Need investigate this repo:
    - `https://codeberg.org/hyproverlay/hyproverlay/src/branch/main`
    - To build current Hyprland from source

## Nov 2025

- Initial repository: imported Gentoo system snapshot (Portage configs, world, fstab, locale, kernel .config) and system metadata.
- Added dotfiles captured from VM: Hyprland, suckless (dunst, picom, rofi, sxhkd, scripts), and `~/.dwm/autostart.sh`.
- Deployment: added `scripts/deploy-dotfiles.sh` (backups, PATH setup, script install to `~/.local/bin`).
- DWM setup:
  - Built and installed local `dwm`, `st`, `slstatus` to `~/.local/bin`.
  - Created wrapper `~/.local/bin/dwm-session` to run autostart, start `sxhkd`/`slstatus`, then exec `dwm`.
  - Added X session entry `/usr/share/xsessions/dwm-local.desktop` using the wrapper.
  - Ensured `~/.local/bin` is first in `PATH` for login/interactive shells.
  - Inserted `xrandr --output Virtual-1 --mode 1920x1080` at top of `~/.dwm/autostart.sh` for VM resolution.
  - Fixed `sxhkd` config typo (shft -> shift).
- Ly configuration: kept Hyprland set as default session by updating `/etc/ly/save.ini`.
- Package changes on VM:
  - Removed Portage-managed `dwm` and `st` (local builds preferred); `slstatus` wasn’t installed via Portage.
  - Installed `wezterm` and copied `~/.config/wezterm/wezterm.lua`.
  - Installed `feh`, `nitrogen`, `fortune-mod`.
  - Attempted Variety via Flatpak; not available on Flathub at time of setup.
