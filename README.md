<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](README.vi.md)

# pnix — A Poor Man's Nix

**Your distro, weaponized with ready-to-use installers.**
*Plain text. Transparent. Never a black box.*

`pnix` is a pure-Bash CLI that turns declarative `.conf` profiles into native package-manager metapackages (dependency bundles) with safe lifecycle hooks, sealed state snapshots, and clean garbage collection. There is no daemon, no build step, and no hidden state — every profile is readable plain text and every installed bundle is tracked by your distro's own package manager.

---

## Why pnix?

- **Declarative, plain-text profiles:** Define packages, optional unofficial repos, staged prerequisites (`PRE_DEPS`), source builds (`SRC_DEPS`), and post-install setup in simple UTF-8 `.conf` + `-hooks.sh` directories.
- **Native package manager ownership:** Every profile builds a real metapackage (`pnix-<token>-<NAME>`). Removing a profile never removes dependencies recursively; orphan cleanup happens explicitly via `pnix-gc`.
- **Safe by default:** Confirmations default to **no** (`[y/N]`), installed state is sealed in verifiable snapshots (`pnix-recover` repairs missing/damaged ones), and upstream profiles stay read-only while local edits live in `local/`.
- **Interactive yet scriptable:** Uses bundled `fzf` (search & preview) and `gum` (menus, prompts, markdown help) on a TTY, while falling back cleanly to plain CLI/non-interactive mode (`PNIX_NO_PROMPT=1`, `-y`, `--plain`).
- **Multilingual ready:** Centralized `lang/<lang>/{log,help}` catalogs (English and Vietnamese included), localized template comments, and optional bundled Noto fonts for CJK/Unicode terminals.

## Supported distributions

| Distribution (`PNIX_DISTRO`) | Backend (`PNIX_BACKEND`) | Status |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | Primary — tested end-to-end |
| Debian, Ubuntu, Mint, antiX | `apt` (`equivs-build`) | Mirrored driver (mock-tested) |
| Arch Linux, Artix | `pacman` (`makepkg`) | Mirrored driver (mock-tested) |

---

## Quick install (one-line script)

Install `pnix` and `pnix-profiles` into user-space (`~/.local/share/pnix` and `~/.local/bin`, no `sudo` or `git clone` required):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Upgrade anytime with `pnix-update` (preserves `pnix-profiles/local/`, `.pnix.local.config`, and `~/.local/pnix/`). See [`pnix-installer`](https://github.com/Dringaling/pnix-installer) for `--version`, `--system`, `--lang`, and `--no-prompt`.

## Manual install (download from Releases — no `curl` or `git` required)

Download the archive(s) and `.sha256` file(s) from the [GitHub Releases](https://github.com/Dringaling/pnix/releases) page (replace `0.1.0` and `x86_64` with your version and architecture).

### Option A: All-in-one bundle (recommended)

Download `pnix-0.1.0-x86_64.tar.gz` and `pnix-0.1.0-x86_64.tar.gz.sha256`.

> **Where to extract?** `pnix` runs in place from **any** directory you prefer (for example `~/pnix` or `/opt/pnix`), so keep the extracted folder after installing (command binaries in `~/.local/bin` are symlinks pointing to it). Extracting into **`~/.local/share/pnix`** is recommended to follow the standard XDG layout and stay consistent with the one-line installer.

```sh
# 1. Verify checksum
sha256sum -c pnix-0.1.0-x86_64.tar.gz.sha256

# 2. Extract into ~/.local/share/pnix (creates cores/, pnix-profiles/, install.sh, uninstall.sh)
mkdir -p ~/.local/share/pnix
tar -xzf pnix-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix

# 3. Run the installer (choose user or system scope, language, editor, and optional Noto fonts)
chmod +x ~/.local/share/pnix/install.sh
~/.local/share/pnix/install.sh
```

### Option B: Separate archives (`pnix-cores` + `pnix-profiles`)

If you downloaded the two separate archives (`pnix-cores-0.1.0-x86_64.tar.gz` and `pnix-profiles-0.1.0.tar.gz`), extract them side by side under `~/.local/share/pnix/`:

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

> **Note:** Both options produce the exact same `~/.local/share/pnix/{cores,pnix-profiles}` layout, so `pnix-update` works automatically afterward. If you unpack `pnix-profiles` somewhere else, `install.sh` will prompt for its path and symlink it into `cores/pnix-profiles` (or you can export `PNIX_PROFILES_ROOT`).

## Install from source

Clone `pnix` (cores) and [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) side by side, then run from `pnix`:

```sh
make install            # prompts user (~/.local/bin, default) or system (/usr/local/bin)
make configure          # choose display language (en/vi) and default editor
make uninstall          # remove symlinks, PATH block, and installed pnix fonts
```

Non-interactive scope flags: `./install.sh --user` or `./install.sh --system` (`PREFIX` and `DESTDIR` are overridable). During install, `pnix` verifies `vendor/SHA256SUMS`, unpacks vendor docs, and optionally installs bundled Noto fonts (OFL-1.1) into user or system font directories.

---

## Quick start

```sh
# 1. Browse profiles interactively (fzf + preview -> Install / Remove / Archive)
pnix-list

# 2. Or start a guided discovery session (search -> draft -> build profile -> install)
pnix-flow

# 3. Create your own profile (prompts Full vs Minimal on TTY; or pass --full / --min)
pnix-init my-tools
pnix-edit my-tools

# 4. Install one or multiple profiles
pnix-install my-tools archive

# 5. Remove profiles safely (never recursive) and clean orphans explicitly
pnix-remove my-tools
pnix-gc
```

---

## Command reference

### Profile lifecycle
| Command | Description |
| --- | --- |
| `pnix-list` | Browse profiles (`local` → `cached` → `enabled`) with `fzf` preview & batch actions (`--plain`, `--installed`, `--details <name>`). |
| `pnix-install <name...>` | Validate, build, and install one or more profiles (`-a/--all`, `-u/--update`, `--overwrite`, `--no-hooks`). |
| `pnix-remove <name...>` | Remove one or more profile metapackages without recursive dependency removal (`-f/--force`, `-u` archive local, `--gc`). |
| `pnix-gc` | Clean broken symlinks, orphaned metapackages, stale snapshots (`--prune`), `local/unused/`, and backend package orphans. |
| `pnix-init [name]` | Initialize workspace and create a profile from a template (`--full`, `--min`, `-t`, `-d`, `-v` Python venv scan). |
| `pnix-edit <name>` | Fork (if upstream) and edit `<name>.conf` / `<name>-hooks.sh` with syntax validation (`bash -n`). |
| `pnix-why <pkg>` | Trace which enabled profiles declare a package and whether it is installed. |
| `pnix-recover <name>` | Rebuild missing or corrupted installed snapshots (`--all`, `--dry-run`, `--yes`). |
| `pnix-create-profile` | Create a profile directly from package names or a file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Merge or `--replace` packages in a profile's `DEPS` (keeps a `.bak` backup). |
| `pnix-add-profile` | Append packages to an existing profile (`pnix-update-profile` merge shorthand). |

### Discovery & interactive flow
| Command | Description |
| --- | --- |
| `pnix-flow` | Guided interactive session: search repeatedly, draft packages, create/update profiles, and install in one batch. |
| `pnix-search <query>` | Search profiles, curated catalogs, and backend repositories with `fzf` preview (`--repo`, `--refresh-index`). |
| `pnix-select` | Browse catalog, profile, or installed packages and turn selections into a profile. |
| `pnix-recommend <name>` | Suggest related profiles and packages from `catalog/recommend.tsv` and tag similarity. |
| `pnix-cart` | Inspect, prune, remove, or clear the saved `pnix-flow` profile cart. |

### Update, sync & contribution
| Command | Description |
| --- | --- |
| `pnix-update` | Update `pnix-cores` and `pnix-profiles` (supports both Git fast-forward and release tarball swap/rollback). |
| `pnix-profile-sync` | 3-way compare local profile forks against upstream (`--check`, `--diff`, `--take-upstream` with automatic backup). |
| `pnix-contribute` | Validate and submit local profile additions/edits upstream via a Pull Request. |

---

## Repository architecture

pnix is published across three focused repositories (all Git SHA-256):

| Repository | Role |
| --- | --- |
| [`pnix`](https://github.com/Dringaling/pnix) *(this repo / `pnix-cores`)* | CLI frontends (`bin/`), backend drivers (`drivers/`), shared helpers (`utils/`), centralized i18n (`lang/<lang>/{log,help}`), tests, docs, and checksum-pinned `vendor/` assets. |
| [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) | Read-only upstream profiles (`cached_profiles/`), full/minimal templates (`templates/`), localized template comments (`templates/lang/`), and search/recommendation catalogs (`catalog/`). User state lives in gitignored `local/`. |
| [`pnix-installer`](https://github.com/Dringaling/pnix-installer) | Reproducible release tarball builder (`build-release.sh`), changelog merger (`build-release-notes.sh`), `vendor-lock.tsv`, and the one-line user installer (`pnix-install.sh`). |

---

## Development & testing

Run from the repository root:

```sh
setsid bats tests/ < /dev/null   # run the full BATS suite (sandboxed, no system writes)
make lint                        # shfmt -w ., shellcheck -x, frontend neutrality guard
scripts/msg-tool.sh check        # validate EN/VI log key parity and centralized help layout
make check-profiles              # validate profile manifests and text-only rules
tests/cleanup.sh --dry-run       # confirm zero test leftovers
```

## Documentation & changelog

- [CHANGELOG.md](CHANGELOG.md) — release history (`v0.1.0`+)
- [docs/README.md](docs/README.md) — user documentation index
- [docs/user-guide.en.md](docs/user-guide.en.md) | [docs/user-guide.vi.md](docs/user-guide.vi.md) — full user guide
- [docs/hooks-guide.en.md](docs/hooks-guide.en.md) | [docs/hooks-guide.vi.md](docs/hooks-guide.vi.md) — hook API and lifecycle guide
- [tests/ENVIRONMENT.md](tests/ENVIRONMENT.md) — environment switches and test hooks

## License

- Scripts, tests, Makefiles, and installers: **MPL-2.0** (see [LICENSE](LICENSE))
- Profile data in `pnix-profiles`: **CC0-1.0**
- Optional vendored Noto fonts: **OFL-1.1**
