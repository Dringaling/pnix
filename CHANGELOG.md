<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Changelog

All notable changes to `pnix` (`pnix-cores`) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-05

Initial public release of `pnix`.

### Added
- **Declarative profile lifecycle CLI (19 commands):** `pnix-install`, `pnix-remove`, `pnix-gc`, `pnix-list`, `pnix-why`, `pnix-init`, `pnix-edit`, `pnix-recover`, `pnix-create-profile`, `pnix-update-profile`, `pnix-add-profile`, `pnix-search`, `pnix-select`, `pnix-flow`, `pnix-cart`, `pnix-recommend`, `pnix-update`, `pnix-profile-sync`, and `pnix-contribute`.
- **Multi-backend driver architecture:** Full end-to-end **Void Linux (`xbps`)** driver (including staged `PRE_DEPS`, unofficial `REPOS`, update-only `PNIX_UPDATE`, and `xbps-src` source builds via `xbpsix-src.sh`), plus mirrored **Debian/Ubuntu (`apt`)** and **Arch/Artix (`pacman`)** drivers with strict backend-neutral frontend separation.
- **Sealed state & lifecycle hooks:** Per-distro state outside the checkout (`$PNIX_STATE_DIR`), sealed `0500/0400` installed snapshots, `pnix-recover`, `OWNED_PATHS` / `CONFIG_PATHS` manifest cleanup and upgrade pruning, and a full `utils/hook.sh` lifecycle (`pre_install`, `pre_upgrade`, `pre_remove`, `prune`, `post_install`, `post_upgrade`, `post_remove`, `final_cleanup`).
- **Interactive discovery & batch management:** Bundled `fzf` (search + data-driven preview) and `gum` (menus, prompts, markdown help/pager); `pnix-list` interactive multi-select with `local → cached → enabled` ordering and 4-action batch menu (`Install`, `Remove`, `Remove & archive local`, `Cancel`); multi-profile `pnix-install` / `pnix-remove` and consistent short flag aliases (`-f`, `-y`, `-a`, `-n`, `-q`).
- **Dual-mode installation & updates:** Supports both Git checkout installs (`install.sh` / `uninstall.sh` with user/system scope and optional vendored Noto CJK/Mono fonts) and verified release tarball updates (`utils/update-release.sh` with SHA-256 checks and rollback), plus tarball-compatible `pnix-profile-sync` and `pnix-contribute`.
- **Centralized i18n (English & Vietnamese):** Symmetric `lang/<lang>/{log,help}` layout with backend-selective log loading, complete Vietnamese CLI help translations (27 files), `scripts/msg-tool.sh check` validation, and localized template comment injection (`--full` / `--min` in `pnix-init`).
- **Comprehensive verification:** Sandboxed BATS test suite, `make lint` (`shfmt`, `shellcheck`, frontend neutrality check), and `make check-profiles`.
