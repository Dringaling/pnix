<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](architecture.vi.md)

# pnix Technical Architecture & Evolution Notes

> Keep the `pnix` core stupidly simple — all the real power and value belong in the profiles.

This document holds the core technical details behind [`ROADMAP.md`](../ROADMAP.md): how `pnix` delegates package ownership to native backends, why the core stays minimal, and how the engine evolves cleanly from `v1.0` (Bash) to `v2.0` (Go + TOML) and the long-term `v3.0` option (native Go TUI).

---

## 1. Core design philosophy

The engine stays small, predictable, and boring on purpose — every invariant below is designed to protect system safety while letting `pnix-profiles` carry the real-world value.

### Permanent architectural invariants

Regardless of implementation language (`v1.0` Bash or `v2.0+` Go), these contracts never change:

- **Plain-text declarative profiles:** Package lists, repositories, and metadata stay human-readable, diffable text files. `v1.0` uses shell-sourced `.conf` files, and `v2.0` transitions metadata to **zero-execution TOML parsing** so browsing and searching profiles never executes shell code.
- **Standalone, concise Bash hooks (`-hooks.sh`):** Lifecycle automation stays in separate shell files — kept short and easy to audit (typically under ~100 lines) — so editors keep syntax highlighting and CI can validate them with `shellcheck` and `shfmt`.
- **Native metapackage ownership:** Every profile compiles into a real native metapackage (`pnix-<token>-<NAME>`) tracked by `xbps` (`xbps-create`/`xbps-src`), `apt` (`equivs-build`), or `pacman` (`makepkg`).
- **Non-recursive removal:** `pnix-remove` removes only the profile metapackage (and its `-rN` stage helpers) — never passing `-R`/`-Rs`/`-Rns` or `autoremove`. Orphan cleanup belongs strictly to `pnix-gc`.
- **Zero daemon, zero lock-in:** No background daemon, custom store, or container layer. Uninstalling `pnix` leaves every installed package working normally.
- **Inspectable & rebuildable in seconds:** Even after the core moves to Go in `v2.0+`, `pnix` never becomes a black box: it always exposes the exact native commands and hooks it runs (`--dry-run` / verbose output), and the core stays small and simple enough to inspect quickly — paired with a dedicated `pnix-dev` profile shipping the toolchain to edit the Go source directly and rebuild it in seconds.

---

## 2. Engine evolution details (`v1.0` → `v2.0` → `v3.0`)

### `v1.0` — Bash Core
- Frontends (`bin/pnix-*`) remain strictly backend-neutral and delegate package operations to `drivers/{xbps,apt,pacman}/`.
- Profiles use shell-sourced `.conf` files plus optional `-hooks.sh` scripts.
- Interactive menus use checksum-pinned `fzf` and `gum` under `vendor/` with clean fallback to plain CLI (`--plain`, `PNIX_NO_PROMPT=1`).
- Installed state is tracked per-distro in XDG `~/.local/state/pnix/` using hash-verified sealed snapshots (`pnix-recover` repairs damaged or missing snapshots).

### `v2.0` — Go + Bash Hybrid & TOML Profiles
- **Static binary (`CGO_ENABLED=0`):** Core orchestration, CLI parsing, snapshot hashing, 3-way profile sync, and driver dispatch move to a statically compiled Go binary that runs natively on both `glibc` and `musl` minimal installs without external runtimes.
- **Zero-execution TOML parsing:** Declarative metadata migrates from `.conf` to `.toml` so searching, listing, and previewing profiles never executes shell code.
- **Automatic migration:** A built-in `.conf` → `.toml` converter upgrades existing `v1.0` profiles automatically without manual rewrites.
- **Isolated scope:** `-hooks.sh` stays pure Bash, and `fzf`/`gum` remain temporarily in `v2.0` so core migration is separated from TUI rewrites.

### `v3.0` *(Long-Term / Optional)* — Native Go TUI & Single Binary
*Only considered far in the future, after `pnix-profiles` has grown large and proven stable.*

- External `fzf` and `gum` invocations are replaced by an integrated Go TUI (e.g., Bubble Tea / Lip Gloss) running in a single process with zero subshell overhead.
- External TUI binaries in `vendor/` are removed, leaving a single static executable plus plain-text profiles and hooks.

---

## 3. Repository boundaries

`pnix` separates the engine, community profiles, and release tooling across three Git SHA-256 repositories:

| Repository | Responsibility |
| --- | --- |
| [`pnix`](https://github.com/Dringaling/pnix) (`pnix-cores`) | CLI frontends, backend drivers, shared helpers, i18n catalogs (`lang/`), tests, docs. |
| [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) | Read-only upstream profiles (`cached_profiles/`), templates (`templates/`), search/recommendation catalogs (`catalog/`). |
| [`pnix-installer`](https://github.com/Dringaling/pnix-installer) | Reproducible release tarballs (`build-release.sh`), `vendor-lock.tsv`, and the one-line installer (`pnix-install.sh`). |
