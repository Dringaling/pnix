<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](getting-started.vi.md)

# Getting Started & Installation

This guide covers all installation methods for `pnix` (one-line installer, offline release tarballs with SHA-256 verification, and `git clone` from source), along with the XDG per-user directory layout and optional bundled terminal fonts.

---

## Quick install (one-line script)

Install `pnix` and `pnix-profiles` cleanly into user-space (`~/.local/share/pnix` and `~/.local/bin` — no `sudo` or `git clone` required):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Upgrade anytime by running `pnix-update`. User profiles, settings, and state live strictly in XDG directories outside the application folder and are never overwritten during upgrades. See [`pnix-installer`](https://github.com/Dringaling/pnix-installer) for installer flags such as `--version`, `--local-dir`, `--lang`, and `--no-prompt`.

---

## XDG per-user directory layout

`pnix` keeps application code strictly separated from user data:

| Path | Purpose |
| --- | --- |
| `~/.local/share/pnix/cores/` | Installed `pnix` CLI scripts, drivers, `libexec/pnix-core`, default `views.tsv`, and vendored tools |
| `~/.local/share/pnix/pnix-profiles/` | Read-only upstream profiles, templates, and split TSV catalogs |
| `~/.local/bin/pnix*` | Symlinks to the 20 CLI commands + `pnix-core` |
| `~/.config/pnix/config` | User settings (`PNIX_LANG`, `PNIX_EDITOR`, `PNIX_SOURCE_PRIORITY`, `PNIX_STATE_PRIORITY`, etc.) |
| `~/.config/pnix/views.tsv` | Optional user column/preview overrides (created & validated via `make reconfig-views`; never overwritten on install/upgrade) |
| `~/.config/pnix/local/` | Local profile overlay (`profiles/`, `cached_profiles/`, `unused/`, `backup/`) |
| `~/.local/state/pnix/` | Per-distro installed tokens, state records, and hash-verified snapshots |
| `~/.cache/pnix/` | Temporary caches and source-build artifacts (`xbps-binpkgs`, contribute temp dirs) |
| `~/.local/share/fonts/pnix/` | Optional bundled terminal fonts (OFL-1.1) |

---

## Manual install (offline tarballs from Releases)

Download the archive(s) and `.sha256` file(s) from [GitHub Releases](https://github.com/Dringaling/pnix/releases) (replace `0.1.0` and `x86_64` with your release version and CPU architecture).

### Option A: All-in-one bundle (recommended)

Download `pnix-0.1.0-x86_64.tar.gz` and `pnix-0.1.0-x86_64.tar.gz.sha256`:

```sh
# 1. Verify checksum
sha256sum -c pnix-0.1.0-x86_64.tar.gz.sha256

# 2. Extract into ~/.local/share/pnix (creates cores/, pnix-profiles/, install.sh, uninstall.sh)
mkdir -p ~/.local/share/pnix
tar -xzf pnix-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix

# 3. Run the installer (choose local profiles path, language, editor, and optional bundled fonts)
chmod +x ~/.local/share/pnix/install.sh
~/.local/share/pnix/install.sh
```

### Option B: Separate archives (`pnix-cores` + `pnix-profiles`)

If you downloaded `pnix-cores-0.1.0-x86_64.tar.gz` and `pnix-profiles-0.1.0.tar.gz` separately, extract them side by side under `~/.local/share/pnix/`:

```sh
# 1. Verify checksums
sha256sum -c pnix-cores-0.1.0-x86_64.tar.gz.sha256
sha256sum -c pnix-profiles-0.1.0.tar.gz.sha256

# 2. Create sibling directories and extract both archives
mkdir -p ~/.local/share/pnix/cores ~/.local/share/pnix/pnix-profiles
tar -xzf pnix-cores-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix/cores
tar -xzf pnix-profiles-0.1.0.tar.gz --strip-components=1 -C ~/.local/share/pnix/pnix-profiles

# 3. Run the installer
chmod +x ~/.local/share/pnix/cores/install.sh
~/.local/share/pnix/cores/install.sh
```

> **Note:** Both options produce the exact same `~/.local/share/pnix/{cores,pnix-profiles}` layout so `pnix-update` works automatically afterward. If you unpack `pnix-profiles` elsewhere, `install.sh` prompts for its path and symlinks it into `cores/pnix-profiles` (or you can export `PNIX_PROFILES_ROOT`).

---

## Install from source (`git clone`)

To install or develop from source with all required vendor binaries (`fzf`, `gum`, and optional fonts), use [`pnix-installer`](https://github.com/Dringaling/pnix-installer):

1. **Clone `pnix-installer`** to clone the repositories, download & SHA-256 verify vendor binaries from `vendor-lock.tsv`, and install in one command:

```sh
git clone https://github.com/Dringaling/pnix-installer.git
cd pnix-installer
./pnix-install.sh --from-source   # defaults to --link; supports --copy, --with-fonts, --offline, --local-dir
```

Or build a self-contained git-source bundle (`pnix-git-<ver>-<arch>.tar.gz`) with `./build-release.sh --git-bundle --cores-tag <TAG> --profiles-tag <TAG> --fetch-vendor`.

2. If you already have `pnix` (`pnix-cores`) and `pnix-profiles` side by side with vendor binaries ready, run from `pnix`:

```sh
make build-core         # compile static Go binary libexec/pnix-core (install profile 'pnix-dev' for Go)
make test-go            # run Go unit tests in core/ (CGO_ENABLED=0)
make install            # prompts Copy (~/.local/share/pnix, default) or Symlink (--link, for dev/git pull)
make configure          # choose display language (en/vi) and default editor (~/.config/pnix/config)
make reconfig-views     # copy (if missing), edit, and validate ~/.config/pnix/views.tsv via pnix-core
make uninstall          # advisory user-space uninstall (checks packages/snapshots; keeps fonts, config & state by default; pass --remove-fonts / --purge-data)
```

Non-interactive flags:

- `./install.sh --copy` *(default)*: copies files with user-writable permissions so you can inspect or patch locally.
- `./install.sh --link`: symlinks `~/.local/share/pnix/{cores,pnix-profiles}` directly to your git checkout for live development and git-mode `pnix-update`.
- `--local-dir <DIR>`: symlinks `~/.config/pnix/local` to a custom directory (useful when syncing local profiles via Git or Syncthing).

---

## Bundled terminal fonts & vendor verification

During installation, `install.sh` verifies `vendor/SHA256SUMS`, unpacks vendor documentation, and optionally installs bundled terminal fonts (**JetBrainsMonoNL Nerd Font Mono**, **Noto Sans Mono**, and **Noto Sans CJK**, licensed under **OFL-1.1**) into `~/.local/share/fonts/pnix` for crisp Vietnamese, CJK, and Unicode box-drawing rendering.

---

## Next steps

- [Full User Guide](user-guide.en.md) — walkthrough of profiles, search, editing, syncing, and contributing.
- [Hooks Guide](hooks-guide.en.md) — writing safe, idempotent `-hooks.sh` scripts.
- [CLI & Scripting Reference](cli-reference.en.md) — all 20 commands, flags, and non-interactive automation.
