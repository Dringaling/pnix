<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](README.vi.md)

# pnix — A Poor Man's Nix

**Your distro, weaponized with ready-to-use installers.**
*Plain text. Transparent. Never hidden in a black box.*

How many times have you wondered: *Why does installing a single piece of software on Linux take so much effort?*

You run a dozen commands, pull in a pile of packages and tweaks, and a year later you look at your system with no idea why half of them are there — what you still need, and what is just leftover clutter. It gets even more awkward when you convince friends or family to try Linux instead of Windows because *"Linux is awesome!"* Suddenly you have only two options: sit down and **redo that entire ritual** on their machine yourself, or somehow **"gaslight"** them into believing that not having a simple *Next → Next* installer is actually a feature — that *"the joy is in the tinkering"*, blah blah...

So you go looking for answers. **Nix** and **GNU Guix** are as elegant as philosophy — and just as hard to learn. **Flatpak** and **Snap** are convenient, yet they bring a whole new set of headaches around size, compatibility, integration, and fragmentation.

Wait a second — **why not just use the native package manager your Linux distro already has?** And more importantly: **you should only have to make it work once.**

**Make it work once, share it with everyone.** Once you have already figured out the exact packages, extra repos, and post-install quirks to make a setup run smoothly on your machine, why should your friends, your family — or anyone else on the same distro — have to go through the exact same pain? Chances are you already have dozens of great setups scattered across personal notes and shell scripts — you just lacked a clean way to package and share them.

**That is why `pnix` exists.**

`pnix` (*A Poor Man's Nix*) does not ask you to learn a new language, does not replace your package manager, and is not another container layer. It is simply a **pure-Bash CLI wrapper** sitting right on top of your distro's native package manager (`xbps`, `apt`, `pacman`).

Write down what you want in a plain-text `.conf` profile. From that moment on, it becomes a ready-to-use installer — one command to run on your own machine, one command to set up a friend's laptop, or a clean pull request for the whole community. Everything is installed natively by your distro, and when you no longer need it, you can wipe the whole setup cleanly in seconds without leaving clutter behind.

> **Current status:** `pnix` is currently tested and stable on **Void Linux (`xbps`)**; support for **`apt`** and then **`pacman`** will be completed shortly.

- **Make it once, everyone benefits:** Turn hard-won setup notes into readable, shareable, reusable plain-text profiles.
- **Pure Bash, native tools:** No background daemon, no build step — 100% backed by your distro's own package manager.
- **Completely transparent:** Everything is readable plain text. You always know exactly what gets installed and removed — never a black box.

---

## What does a profile look like?

Just a plain-text `.conf` file (with an optional `-hooks.sh` script when you want post-install setup):

```bash
# my-tools/my-tools.conf
NAME="my-tools"
VERSION="1.0_1"
DESC="Everyday terminal utilities"
DEPS="
  ripgrep
  fd
  jq
  tmux
"
TAGS="cli utils pnix"
```

Run `pnix-install my-tools` — `pnix` builds a real native metapackage and installs the bundle; when you are done with it, run `pnix-remove my-tools` and `pnix-gc`.

## How it works & highlights

- **Plain-text profiles, easy to read and share:** Keep packages, optional unofficial repos (`REPOS`), prerequisite packages (`PRE_DEPS`), source builds (`SRC_DEPS`), and post-install scripts neatly inside a single directory containing `<name>.conf` and `<name>-hooks.sh`.
- **Native package manager ownership:** Every profile builds a real metapackage (`pnix-<token>-<NAME>`). Removing a profile with `pnix-remove` never removes dependencies recursively; cleanup of *unused orphan packages* happens explicitly via `pnix-gc`.
- **Safe by default:** Confirmations default to **no** (`[y/N]`), installed state is backed up as a hash-verified snapshot (`pnix-recover` repairs missing/damaged ones), and upstream profiles stay read-only while local edits live in `local/`.
- **Interactive yet scriptable:** Uses bundled `fzf` (search & preview) and `gum` (menus, prompts, markdown help) on a TTY, while falling back cleanly to plain CLI/non-interactive mode (`PNIX_NO_PROMPT=1`, `-y`, `--plain`).
- **Multilingual ready:** Centralized `lang/<lang>/{log,help}` catalogs (English and Vietnamese included), localized template comments, and optional bundled terminal fonts (JetBrainsMonoNL Nerd Font Mono + Noto Sans Mono & CJK) for clean Vietnamese/CJK/Unicode rendering.

## Supported distributions

| Distribution (`PNIX_DISTRO`) | Backend (`PNIX_BACKEND`) | Status |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | Primary — tested end-to-end |
| Debian, Ubuntu, Mint, antiX | `apt` (`equivs-build`) | Feature-parity driver implemented (mock-tested) |
| Arch Linux, Artix | `pacman` (`makepkg`) | Feature-parity driver implemented (mock-tested) |

---

## Quick install (one-line script)

Install `pnix` and `pnix-profiles` into user-space (`~/.local/share/pnix` and `~/.local/bin`, no `sudo` or `git clone` required):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Upgrade anytime with `pnix-update` (user profiles in `~/.config/pnix/local/`, settings in `~/.config/pnix/config`, and state in `~/.local/state/pnix/` live outside the app folder and are never touched during upgrades). See [`pnix-installer`](https://github.com/Dringaling/pnix-installer) for `--version`, `--local-dir`, `--lang`, and `--no-prompt`.

<details>
<summary><strong>Manual install (download from Releases — no <code>curl</code> or <code>git</code> required)</strong></summary>

Download the archive(s) and `.sha256` file(s) from the [GitHub Releases](https://github.com/Dringaling/pnix/releases) page (replace `0.1.0` and `x86_64` with your version and architecture).

### Option A: All-in-one bundle (recommended)

Download `pnix-0.1.0-x86_64.tar.gz` and `pnix-0.1.0-x86_64.tar.gz.sha256`.

> **XDG per-user layout:** `pnix` installs per-user under `~/.local/share/pnix/{cores,pnix-profiles}` (commands symlinked in `~/.local/bin`), while user settings (`~/.config/pnix/config`), local profiles (`~/.config/pnix/local/`), state/snapshots (`~/.local/state/pnix/`), and cache (`~/.cache/pnix/`) live strictly in your XDG directories.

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

</details>

<details>
<summary><strong>Install from source (git clone)</strong></summary>

Clone `pnix` (cores) and [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) side by side, then run from `pnix`:

```sh
make install            # prompts Copy (~/.local/share/pnix, default) or Symlink (--link, for dev/git pull)
make configure          # choose display language (en/vi) and default editor (~/.config/pnix/config)
make uninstall          # advisory user-space uninstall (checks packages/snapshots; keeps fonts, config & state by default; pass --remove-fonts / --purge-data)
```

Non-interactive flags: `./install.sh --copy` (default, copies files with user-writable permissions so you can patch locally), `./install.sh --link` (symlinks `~/.local/share/pnix/{cores,pnix-profiles}` to your checkout for live dev and git-mode `pnix-update`), and `--local-dir <DIR>` (symlinks `~/.config/pnix/local` to a custom folder). During install, `pnix` verifies `vendor/SHA256SUMS`, unpacks vendor docs, and optionally installs bundled terminal fonts (JetBrainsMonoNL Nerd Font Mono + Noto Sans, OFL-1.1) into `~/.local/share/fonts/pnix`.

</details>

---

## Quick start

```sh
# 0. View this guide anytime in your terminal (matches your configured PNIX_LANG)
pnix

# 1. Start a guided discovery session (search -> draft -> build profile -> install)
pnix-flow

# 2. Or browse profiles interactively (fzf + preview -> Install / Edit / Remove / Archive)
pnix-list

# 3. Create and edit your own profile (prompts Full vs Minimal on TTY; or --full / --min)
pnix-init my-tools
pnix-edit my-tools

# 4. Install one or multiple profiles directly
pnix-install my-tools archive

# 5. Remove profiles safely (never recursive) and clean orphans explicitly
pnix-remove my-tools
pnix-gc
```

---

## Command reference

Although `pnix` ships **20 commands**, **99% of the time you only need the 3 main commands below** — each covers a complete interactive cycle and invokes the other commands automatically. Run `<command> -h` for full options.

### Main commands (start here)
| Command | Scope | Description |
| --- | --- | --- |
| `pnix` | Local documentation | Render this README in your configured language (`PNIX_LANG`, fallback to `README.md`; supports `--lang`, `--plain`). |
| `pnix-flow` | Search, create & batch-install | Guided interactive session: search repeatedly, collect draft packages, create/update profiles, and install in one batch. |
| `pnix-list` | Local profiles & installed packages | Unified browser for profiles already on your machine and installed packages (`SOURCE STATUS REGISTERED NAME TOKEN VERSION` on TTY with 3-part preview, scroll via `Ctrl+U/D` / `Alt+↑↓`, contextual actions `Install`/`Update`/`Reinstall (--force)`/`Edit`/`Recover`/`Remove`/`Archive`/`gc-token`; `--installed`, `--all-tokens`, `--pkg-names`). |

### Core execution commands
Direct commands when you want to run a single step explicitly or inside scripts:

| Command | Description |
| --- | --- |
| `pnix-search <query>` | Search profiles, curated catalogs, and backend repositories with `fzf` preview (`--repo`, `--refresh-index`). |
| `pnix-install <name...>` | Validate, build, and install one or more profiles (`-a/--all`, `-u/--update`, `-f/--force`, `--overwrite`, `--no-hooks`). |
| `pnix-remove <name...>` | Remove one or more profile metapackages without recursive dependency removal (`-f/--force`, `-u` archive local, `--gc`). |
| `pnix-gc` | Clean broken symlinks, orphaned metapackages, stale snapshots (`--prune`), `local/unused/`, and backend package orphans (`--force` same-UID old tokens, `--token <HEX>` explicit cleanup). |
| `pnix-recover <name>` | Rebuild missing or corrupted installed snapshots (`--all`, `--dry-run`, `--yes`). |
| `pnix-init [name]` | Initialize workspace and create a profile from a template (`--full`, `--min`, `-t`, `-d`, `-v` Python venv scan). |
| `pnix-edit [name]` | Pick (on TTY), fork (if upstream), and edit `<name>.conf` / `<name>-hooks.sh` with syntax validation (`bash -n`) and post-edit install prompt. |
| `pnix-why <pkg>` | Trace which enabled profiles (or other users/tokens on the machine via `.meta`) hold a package. |

<details>
<summary><strong>Supporting &amp; standalone commands (6 commands)</strong> — script individual profile edits, recommendations, or cart management (see also <a href="docs/user-guide.en.md">user-guide.en.md</a>)</summary>

### Supporting & standalone commands
| Command | Description |
| --- | --- |
| `pnix-add-profile` | Append packages to an existing profile (`pnix-update-profile` merge shorthand). |
| `pnix-create-profile` | Create a profile directly from package names or a file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Merge or `--replace` packages in a profile's `DEPS` (keeps a `.bak` backup). |
| `pnix-select` | Browse catalog, profile, or installed packages and turn selections into a profile. |
| `pnix-recommend [name]` | Suggest related profiles and packages from `catalog/recommend.tsv` and tag similarity (opens picker on TTY when omitted). |
| `pnix-cart` | Inspect, prune, remove, or clear the saved `pnix-flow` profile cart. |

</details>

### Update, sync & contribute
| Command | Description |
| --- | --- |
| `pnix-update` | Update `pnix-cores` and `pnix-profiles` (Git fast-forward or release tarball swap/rollback) and launch `pnix-profile-sync` on upstream fork changes. |
| `pnix-profile-sync` | 3-way compare local profile forks against upstream interactively or via `--check`, `--diff`, `--take-upstream` (with automatic backup). |
| `pnix-contribute` | Validate and submit local profile additions/edits upstream via an interactive 5-step wizard or scripted CLI Pull Request flow. |

---

## Frequently Asked Questions (FAQ)

<details>
<summary><strong>1. Why is pnix terminal-only instead of building a graphical UI (GUI)?</strong></summary>

On Linux, *"all roads lead to Rome"* — sooner or later you will open a terminal to install something, fix an issue, or paste a couple of commands. Running a few clean commands is always the fastest, most reliable, and least fragile path.

Instead of hiding the terminal behind a heavy GUI layer (easy to break across GTK/Qt/Wayland and dragging in extra toolkits), `pnix` focuses on making **the terminal itself effortless**:
- Built-in interactive menus (`fzf`, `gum`) let you search, preview, and pick with arrow keys — close to a *Next → Next* installer, without the bloat.
- Works identically everywhere: full desktops, low-spec machines, or helping set up a friend's laptop remotely over SSH.
- Lightweight to write, easy to extend, fast to test, and simple to ship.

</details>

<details>
<summary><strong>2. Why does the first release (v0.1.0) support Void Linux first instead of Ubuntu or Arch?</strong></summary>

Because Void Linux (`xbps`) is the author's daily driver. Every install, remove, snapshot, and recovery path needs real-world testing on live hardware before being declared production-ready.

`pnix` cleanly separates its frontend core from backend drivers; feature-parity drivers for `apt` (Debian/Ubuntu/Mint/antiX) and `pacman` (Arch/Artix) are already implemented and awaiting real-machine testing before full release.

</details>

<details>
<summary><strong>3. Why pure Bash instead of Python, Go, or Rust?</strong></summary>

- **Already installed:** Bash ships out of the box on virtually every Linux machine — no runtime to install, no per-distro compilation step.
- **Total transparency:** Anyone who can read basic shell scripts can open a file and see the exact system commands `pnix` runs — nothing hidden inside an opaque binary.
- **Easy to maintain:** The right tool for a thin CLI wrapper orchestrating existing command-line tools.

</details>

<details>
<summary><strong>4. Does pnix replace my native package manager or lock me into its ecosystem?</strong></summary>

**No.** `pnix` does not run a custom repository, a background daemon, or containers. Every package is installed and tracked by your native `xbps` / `apt` / `pacman` via a real metapackage.

If you ever decide to stop using `pnix` and uninstall it, every application you installed keeps working normally.

</details>

<details>
<summary><strong>5. Can removing a profile accidentally delete packages still needed by the system or another profile?</strong></summary>

**No.** `pnix-remove` removes only the metapackage representing that profile and **never** removes dependencies recursively.

When you explicitly run `pnix-gc`, your distro's native package manager calculates orphans and only removes packages that are truly no longer required by any other profile or installed software.

</details>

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
make tests                         # run everything (core + all drivers + all distro profiles)
make test-host                     # run core + detected host driver + host distro profiles
make test-cores                    # run core BATS suites only
make test-core <group|suite>       # run one core group (ui, hooks, ...) or suite (recover)
make test-drivers [backend|all]    # run host driver (default) or explicit/all backends
make test-driver <backend>         # run one driver suite (xbps, apt, pacman)
make test-profiles [distro|all]    # validate & test host distro profiles (default) or all
make test-profile [<distro>/]<name> # validate & test one profile (e.g., tmux or void/tmux)
make lint                          # shfmt -w ., shellcheck -x, frontend neutrality guard
scripts/msg-tool.sh check          # validate EN/VI log key parity and centralized help layout
make check-profiles                # validate profile manifests and text-only rules
tests/cleanup.sh --dry-run         # confirm zero test leftovers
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
- Optional vendored fonts (JetBrainsMonoNL Nerd Font Mono & Noto Sans): **OFL-1.1**
