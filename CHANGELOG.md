<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Changelog

All notable changes to `pnix` (`pnix-cores`) will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.1.0] - 2026-12-20

Initial public release of `pnix`.

### Added
- **Declarative profile lifecycle CLI (20 commands):** `pnix` (interactive launcher menu after README), `pnix-install`, `pnix-remove`, `pnix-gc`, `pnix-list`, `pnix-why`, `pnix-init`, `pnix-edit`, `pnix-recover`, `pnix-create-profile`, `pnix-update-profile`, `pnix-add-profile`, `pnix-search`, `pnix-select`, `pnix-flow`, `pnix-cart`, `pnix-recommend`, `pnix-update`, `pnix-profile-sync`, and `pnix-contribute`.
- **Go discovery & scan core (`libexec/pnix-core`):** Fast read-only Go binary powering unified `query` (AND-of-OR parser, `#tag` matching, additive ranking with `Weights`, `--explain-score`, and tag recommendations), lazy preview with `desc_overlay` support, anti-jitter table rendering (`views.tsv`), orthogonal `--scope`/`--source`/`--state` filters, and `gc-scan` pre-dependency refcount analysis integrated into `pnix-gc`.
- **Multi-backend driver architecture:** Full end-to-end **Void Linux (`xbps`)** driver (staged `PRE_DEPS` with `PRE_DEP_PROFILES`, normalized unofficial `REPOS`, update-only `PNIX_UPDATE`, `xbps-src` source builds via `xbpsix-src.sh` with `xbps-binpkgs` cache and safe `git pull --ff-only` handling, and **VUP (`vuru`)** integration via `xbpsix-vup` with runtime dependency tracking), plus mirrored **Debian/Ubuntu (`apt`)** and **Arch/Artix (`pacman`)** drivers with unified adapter helpers and strict backend-neutral frontend separation.
- **XDG user-space layout, ownership guards & lifecycle hooks:** Per-distro state outside the checkout (`$PNIX_STATE_DIR`), sealed `0500/0400` installed snapshots with `INSTALL_ORIGIN` tracking, 6-case ownership/installed state matrix (including `no-meta` recovery and token rotation without rerunning hooks), stage rollback on failed installs, manual package audit (`xbpsix-query --manual`), `pnix-recover`, `OWNED_PATHS` / `CONFIG_PATHS` manifest cleanup and upgrade pruning, and a full `utils/hook.sh` lifecycle (`pre_install`, `pre_upgrade`, `pre_remove`, `prune`, `post_install`, `post_upgrade`, `post_remove`, `final_cleanup`).
- **Interactive discovery & batch management:** Unified `fzf` pickers with live-reload and data-driven preview (plus `gum` menus, prompts, and markdown help/pager with `Esc` cancel handling); `pnix` command menu with localized descriptions; `pnix-list` interactive multi-select with `local → cached → enabled` ordering and batch actions; 2-step batch confirmation in `pnix-install`, unified batch recover/remove UX, 3-choice GC menu after `pnix-remove` with 2-step orphan preview, and live-tailed command logs.
- **Dual-mode installation & updates:** Supports Git checkout installs, `--from-source` / `--git-bundle` flows (`install.sh` / `uninstall.sh` with advisory checks, `make reconfig-views`, user/system scope, and optional vendored Noto CJK/JetBrainsMonoNL fonts), and verified release tarball updates (`utils/update-release.sh` with SHA-256 checks and rollback), plus tarball-compatible `pnix-profile-sync` and `pnix-contribute`.
- **Split catalog & overlay support:** Unified TSV loader reading per-distro split catalogs (`*-profiles.tsv`, `*-official.tsv`, `*-community.tsv`, `*-recommend.tsv`), community catalog sync/validation scripts, and local-over-upstream profile tag union merging so upstream keywords stay searchable.
- **Centralized i18n (English & Vietnamese):** Symmetric `lang/<lang>/{log,help}` layout with backend-selective log loading, backend extra-help chains (`PNIX_EXTRA_HELP`), fail-fast i18n lookup, complete Vietnamese CLI help translations (29 files), `scripts/msg-tool.sh check` validation, and localized template comment injection (`--full` / `--min` in `pnix-init`).
- **Documentation & verification:** Refactored README, `ROADMAP.md`, split technical/user/hooks reference guides, sandboxed Go and BATS test suites with default timeouts (split into host/core/driver/distro-profile groups), `make lint` (`shfmt`, `shellcheck`, frontend neutrality check), and `make check-profiles`.
