<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](user-guide.vi.md)

# pnix for beginners

This guide is for people who are new to the command line. You do not need to
learn Linux first: open a terminal, paste a command, read the question, answer.
pnix asks before risky steps and explains what it is doing.

> **Current status (`v0.1.0`):** `pnix` is daily-driven and tested end-to-end on **Void Linux (`xbps`)**; `apt` and `pacman` drivers are being polished for `v1.0`. Always read a profile's preview before installing it.

## 1. What is a terminal?

A terminal is a window where you type commands instead of clicking. The basics:

- Open it with `Ctrl+Alt+T` on many Linux desktops, or search for “Terminal”.
- Paste with `Ctrl+Shift+V` (some terminals use `Ctrl+V` or right click).
- Run a command with `Enter`.
- Stop a running command with `Ctrl+C`.
- A prompt such as `$` (normal user) or `#` (root) means the shell is ready.

Commands in this guide look like this:

```bash
pnix-list
```

Copy the line inside the box and paste it into the terminal.

## 2. What is `sudo`?

`sudo` runs one command with administrator rights. pnix only uses `sudo`/`doas`
for package-manager actions; profile files stay owned by your normal user.

- Use `sudo` only when the guide says so.
- Do not run `sudo pnix-install ...`; pnix elevates only what it needs.
- If you do not understand a command, stop and read its help first.

## 3. Install pnix

The quickest way (installs cleanly in user-space under `~/.local/share/pnix` and `~/.local/bin`, no `sudo` or `git clone` required):

```bash
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

During installation, pnix prompts for basic preferences (display language, default editor, optional bundled terminal fonts) and adds `~/.local/bin` to `PATH` in your shell rc file if needed. Open a new terminal afterwards.

All user data follows the XDG layout:
- User settings: `~/.config/pnix/config` (`PNIX_CONFIG_FILE`)
- Local profiles: `~/.config/pnix/local/`
- State & snapshots: `~/.local/state/pnix/`

Need offline tarballs with `SHA-256` verification, source install via `pnix-installer`, reconfiguring (`make configure`), or uninstalling (`uninstall.sh`)? See [Getting Started & Installation](getting-started.en.md).

Quick check after installing:

```bash
pnix
```

If the shell says `command not found`, see “Troubleshooting”.

## 3b. Everyday use (only 2 commands)

For day-to-day use, **you never need to memorize a single CLI flag**:

- **`pnix-flow`** — search, preview, and install software/profiles using arrow keys and **Enter**.
- **`pnix-list`** — browse local profiles and installed packages, then pick `Install`, `Update`, `Reinstall`, `Edit`, or `Remove` directly from the menu.
- **`pnix`** — reopen the quick guide inside your terminal anytime.

The sections below are for when you want to author your own profiles or explore the full CLI.

## 4. Create your first profile

A profile describes a group of packages. pnix turns it into a metapackage: a
small package whose only job is to pull in the dependencies.

```bash
pnix-init desktop
```

This creates a local profile. It is not enabled yet:

```text
local/cached_profiles/<distro>/desktop/
├── desktop.conf        # metadata + package list
├── desktop-hooks.sh    # optional lifecycle hooks
└── assets/             # optional text-only helper files
./desktop/ -> ...
```

Install it to enable the profile:

```bash
pnix-install desktop
```

The `local/profiles/<distro>/desktop` symlink appears only after the install
succeeds.

A profile is a directory, not a loose `.conf`: `NAME`, the directory name, and
the `.conf` file name must match. Profiles are text-only (no binaries, images,
fonts, archives, base64 blobs, or symlinks). Upstream `cached_profiles/` is
read-only; your files always live under `local/`.

Edit it with:

```bash
pnix-edit desktop
```

If you are new to editors, use micro: `Ctrl+S` saves, `Ctrl+Q` quits, `Ctrl+C/V/X`
copy/paste/cut, `Ctrl+F` searches.

## 4b. Discover profiles

```bash
pnix-list                  # unified picker (profiles + installed state, Ctrl+U/D & Alt+↑↓ scroll preview)
pnix-list brave            # search by name
pnix-list --details vscode # dependencies, comments, hooks
pnix-list --installed      # filter to installed metapackages of your current token
pnix-list --all-tokens     # filter to installed metapackages across all tokens/users
pnix-list --installed --pkg-names # full pnix-<token>-<name> lines for scripts
```

`--details` also prints the hooks script and reminds you to review it before
installing.

Package search data lives in `pnix-profiles/catalog/<distro>-catalog.tsv`
(keywords, package names, descriptions, tags). Validate it with
`scripts/catalog-check.sh` before committing changes.

## 4c. Find packages and build profiles

```bash
pnix-search "gõ tiếng việt"     # profiles first, then catalog/repo
pnix-recommend onlyoffice       # related profiles/packages
pnix-flow                       # multi-search session, cart, install once
pnix-cart list                  # inspect the saved profile cart
pnix-select                     # browse catalog + profile DEPS + installed
pnix-create-profile office libreoffice --desc "Office suite"
pnix-update-profile office zathura
pnix-add-profile office firefox
```

`pnix-search` shows `[profile]`, `[catalog]` and `[repo]` results. Selecting
profiles offers to install them; selecting packages opens create/add/replace
actions. `pnix-recommend` suggests related profiles and packages from
`catalog/recommend.tsv` (with tag/keyword fallback); packages are meant to be
added to a profile, never installed directly. `pnix-flow` keeps a profile-only
cart: search several times, collect packages in a draft, create or update a
profile, then install the cart once. If `PNIX_CART_FILE` is set, the next
`pnix-flow` shows the profiles left from the previous run and asks whether to
reuse or reset them; `pnix-cart` can inspect or prune the file without starting
a session. `pnix-update-profile` merges by default;
use `--replace` to replace the whole `DEPS` block. pnix shows a diff, asks
before writing and keeps a `.bak` backup.

Results open in fzf for filtering and preview; action menus, confirmations and
inputs use gum. `PNIX_UI_PICKER=gum` is a legacy escape hatch. Search caches a
normalized index; use `pnix-search --refresh-index` to rebuild it or
`PNIX_INDEX_CACHE=0` to disable it.
In fzf, `Tab` selects, `Ctrl+A` selects all, `Enter` confirms and `Esc`
cancels. Preview lists profile and package dependencies with a count;
`Shift+↑`/`Shift+↓` scrolls it. The fields and their order come from
`pnix.fzf.conf` (`[profile]`/`[package]`, `fields = ...`); special fields start
with `@` and missing fields are skipped.

## 5. Profile fields

```bash
NAME="desktop"          # required, lowercase, no prefix
VERSION="1.0_1"         # required
DESC="Basic desktop"    # required, short description
DEPS="
  firefox
  vlc
"                        # required, package list
```

Optional fields:

- `REPOS`: external/VUR repositories (Void/xbps only), e.g. `REPOS="https://repo.example.org/x86_64"`.
- `PRE_DEPS`: stages installed before the metapackage; separate stages with `---`.
- `SRC_DEPS`: packages built with `xbps-src` (Void only), e.g. `google-chrome`.
  pnix installs the build tooling for you and marks the built packages as
  dependencies of the profile, so they are not listed as manual installs and
  `pnix-gc` can remove them once the profile is gone.
- `WARNING="..."`: text shown before installing; may span multiple lines.
- `HOOKS=true`: global hook switch (default enabled). `HOOKS=false` skips all.
- `HOOKS_DISABLE="post_remove pre_upgrade"`: disable individual hooks; defined
  hooks run by default.
- `CONFIG_PATHS`/`NOTES`: files the profile owns and notes shown after install.
- `REMOVE_CONFIG_PROMPT=true`: ask before moving `CONFIG_PATHS` to the trash on
  remove (default enabled; the prompt defaults to no).
- Hook lifecycle and the `pnix_hook_*` API: see `docs/hooks-guide.en.md`.

When a profile has `WARNING`, `pnix-install` prints it and asks:

```text
Continue installing 'desktop'? [y/N]
```

Enter means **do not install** (the safe default). Type `y` to continue. In CI or
scripts, use `pnix-install -y desktop` after reading the warning.

## 6. Install, remove and clean up

```bash
pnix-install desktop     # install
pnix-install -f desktop  # force-rebuild and reinstall the metapackage (.meta + snapshot)
pnix-install -a          # install every enabled profile
pnix-remove desktop      # remove the metapackage, keep the definition
pnix-remove -u desktop   # remove and archive a local profile in local/unused/
pnix-gc                  # clean orphan packages and broken symlinks
pnix-recover desktop     # rebuild a missing or broken snapshot
```

`-a` reads only `local/profiles/<distro>/`. A profile that exists only in a
cached directory is not installed in bulk; enable it explicitly with
`pnix-install <name>` first. Removing an upstream profile only removes the
local symlink; the upstream definition stays available.

If an installed snapshot is missing or broken, `pnix-recover <name>`
rebuilds it from the current definition (`--all`, `--dry-run`, `--yes`).
It never runs hooks or changes packages; `pnix-remove` and `pnix-gc` need
the snapshot to clean side effects.

When another user on the same machine shares your `PNIX_TOKEN` (Case D), or
when you simply want a fresh token, `pnix-recover --rotate-token` generates a
collision-free token, stores it in the state file, and reinstalls each of your
packages under the new token without running hooks. Use
`--from-token <HEX>` to move packages that still carry a legacy token, and
`--dry-run` to preview the plan. Other users' packages are never touched.

Useful flags:

- `-f/--force` (install): force-rebuild and reinstall the metapackage (refreshes `.meta` and snapshot, runs `pre_upgrade`/`post_upgrade` with `PNIX_HOOK_REASON=reinstall`, does not overwrite child `DEPS`).
- `-n/--dry-run` (gc): print the plan without deleting anything.
- `-y/--yes`: answer yes (use carefully).
- `--assume-no`: answer no; wins over yes flags.
- `--no-hooks`: skip hooks for this run.
- `--`: forward every following flag to the package manager.

### Updating packages

When a profile did not change, pnix keeps its metapackage version and can refresh
the packages it pulls in instead of rebuilding:

```bash
pnix-install desktop --update      # update the profile's packages
pnix-install -a -y                 # update every enabled profile, no prompts
pnix-install fcitx5-lotus -- -Suf  # xbps-specific full update
```

On an interactive run, an unchanged profile asks
`Update installed packages? [Y/n]`; Enter means yes. Non-interactive runs skip
the update unless `-u`, `-y`, or `PNIX_UPDATE=1` asks for it, and `--assume-no`
always skips. Profiles with `REPOS` (xbps only) pass those repositories to the
update, which is how packages from third-party repositories receive new
versions.

pnix never removes dependencies recursively. Orphan cleanup belongs to
`pnix-gc`, and it asks first by default.

## 6b. Update pnix itself

```bash
pnix-update              # update cores and profiles after confirmation
pnix-update --check      # exit 1 when updates are available
pnix-update --dry-run    # show incoming commits without pulling
pnix-update --no-profiles
```

`pnix-update` supports both installation modes: for **release tarball** installs, it downloads the latest archive, verifies its SHA-256 checksum, and swaps cleanly with automatic rollback without touching your XDG user data; for **git checkouts** (`--link`), it only fast-forwards, refuses repositories with tracked local changes or a diverged history, and never runs `git reset`, `stash`, or `clean`.

Every other pnix command checks for updates at most once per 24 hours. It only
fetches and prints a notice; it asks before pulling.

This automatic check never prompts for git credentials. A machine without a
credential helper therefore skips the check silently instead of asking for a
GitHub username. Turn it off with `PNIX_SELF_UPDATE_CHECK=0` or make it
notice-only with `PNIX_SELF_UPDATE_PROMPT=0`.

## 6c. Reconcile local profile forks

When you edit an upstream profile, pnix copies it into `local/` and records
`.pnix-origin`. After `pnix-update`, compare the two:

```bash
pnix-profile-sync --check          # list local/upstream status
pnix-profile-sync --diff office    # see the differences
pnix-profile-sync --take-upstream office
```

Statuses: `up to date`, `local changes only`, `upstream changes available`,
`both changed`, `upstream removed`, `unknown`. The default never writes.
`--take-upstream` backs up the local profile under `local/backup/` first;
non-interactive runs only overwrite with `--take-upstream -y`.

## 6d. Contribute a profile

```bash
pnix-contribute office
pnix-contribute --all --dry-run
pnix-contribute --all-distro --no-gh
```

`pnix-contribute` clones upstream into `~/.cache/pnix/`, copies only the local
`cached_profiles/<distro>/<name>/` definition, shows the diff, and pushes a
branch named `contrib/profiles` to your fork. The PR targets the upstream
`contrib/review` branch. It never copies `profiles/` symlinks or `.pnix-origin`,
never pushes `main`, and never runs hooks. With `gh` it creates a PR; otherwise
it prints a compare URL. Use `--dry-run` to inspect without pushing, `--keep` to
keep the workspace, and `--no-gh`/`--no-pr` to stay on plain git.

## 7. Log languages

pnix keeps log messages in a catalog per language:

```text
lang/
├── en/     # English
└── vi/     # Vietnamese
```

Each file contains `key|printf-template` lines such as:

```text
msg.skipped_profile|Skipped profile '%s'.
```

Select the language in `~/.config/pnix/config`:

```bash
PNIX_LANG=vi
```

or for one command:

```bash
PNIX_LANG=vi pnix-install desktop
```

A key missing from the active language falls back to English. To add a language,
create `lang/<code>/` with the same keys.

### Interactive UI

pnix uses the bundled `gum` and `fzf` for pickers, confirmations and spinners.
`pnix-install` and `pnix-remove` open a picker when run without arguments on a
terminal.

```bash
PNIX_UI=plain pnix-install      # Bash prompts only
PNIX_UI_HEIGHT=25% pnix-remove  # shorter picker
```

Every command starts with a three-line brand header when stdout is a terminal.
With gum it is a rounded SLS08 box; otherwise it prints as plain text. The
header appears once per pnix run, so commands that call other pnix scripts do
not repeat it. `PNIX_HEADER=off` disables it, `always` prints it even without a
TTY (avoid when piping), and `auto` is the default. Machine-readable flags such
as `--names`, `--plain` and `--tsv` skip it.

Interactive commands print a short banner with the command, query, result
count and sources. `--plain`, `--names` and `PNIX_NO_PROMPT=1` skip it.
Success and failure messages use a styled box; without gum they become
`[OK] ...` and `[ERROR] ...` lines.
Long operations run under a spinner; on failure pnix prints the last log
lines and the log path. Commands that need administrator rights run without
the spinner, so the `sudo`/`doas` password prompt stays visible and accepts
input.
Interactive commands follow one order: banner, pick, action, confirm,
spinner, result.

`PNIX_UI` accepts `auto` (default), `gum`, `fzf`, or `plain`.
`PNIX_UI_HEIGHT` takes a percentage for `fzf`, or lines/percentage for `gum`.
Without a TTY, or with `PNIX_NO_PROMPT=1`, pnix always uses the safe plain
prompts. `FZF_DEFAULT_OPTS` is replaced with the SLS08 palette so fzf and gum
share one look; export your own value after startup to change it.
Binaries come from `vendor/`, never from `PATH`; override them with
`PNIX_GUM_BIN`/`PNIX_FZF_BIN` only when testing.

`-h`/`--help` renders the markdown help files with `gum format` using the
bundled theme (prominent `▌`/`▸` headings and SLS08 colours). Prose is wrapped
at word boundaries, inline code stays intact, fenced code is left alone, and a
rule separates the command help from the backend help. Tables wider than the
terminal become bullet lists; tables that fit stay as tables. When the rendered
text is taller than the terminal, pnix opens `gum pager` (scroll, `/` to search,
`q` to quit); shorter help prints in place. `PNIX_UI_MARKDOWN` accepts `auto`
(default), `pager` (always page), or `plain` (raw text).
`PNIX_UI_MARKDOWN_LINES` overrides the pager threshold (`0` = always page);
`PNIX_UI_MARKDOWN_WIDTH` overrides the wrap width. Without a usable terminal
height pnix assumes 24 rows, and without a width it uses the terminal width
minus the gum indent. Without a TTY or with `PNIX_NO_PROMPT=1`, help is printed
as raw markdown so pipes and logs stay clean; `NO_COLOR` disables the colours.

## 8. Troubleshooting

**`pnix-*: command not found`**

- Check that `echo $PATH` contains `$HOME/.local/bin`; open a new terminal or run `source ~/.bashrc` (or `~/.zshrc`).
- If command symlinks are missing, re-run `~/.local/share/pnix/cores/install.sh` (or see [Getting Started](getting-started.en.md)).

**`Permission denied`**

- Do not use `sudo` for `pnix-init/install/remove/gc`.
- If repository files are owned by root (from an earlier sudo run), fix them:
  `sudo chown -R "$USER":"$USER" /path/to/pnix`.

**`Profile 'x' not found`**

- Check the name with `pnix-list` (or `pnix-list --details <name>`).
- Local profiles live in `~/.config/pnix/local/cached_profiles/<distro>/`; upstream profiles live in `cached_profiles/<distro>/`. Enable one with `pnix-install <name>`.

**No editor found**

- Run `make configure`, install `nano`/`vim`, or place micro in `vendor/micro/`.

**Hooks are disabled**

- `HOOKS=false` or `--no-hooks` disables all hooks; `HOOKS_DISABLE` disables
  only the listed ones. pnix prints `[WARN]` when a defined hook is skipped.

**A `[y/N]` question**

- Enter is always the safe choice (No).
- Cannot answer interactively? Use `-y` after reading the warning, or
  `PNIX_NO_PROMPT=1` (uses the default No) in CI.

## 9. Safety and limits

- pnix does not add system repositories; Void/xbps profiles declare external
  repos in `REPOS`.
- Source builds need `void-packages` and can take several minutes on the first run.
- In `v0.1` / `v1.0`, `.conf` files are Bash and are sourced when read; only use profiles you trust (in `v2.0`, profile metadata moves to zero-execution TOML parsing — see [ROADMAP.md](../ROADMAP.md)).
- Review `WARNING`, `REPOS` and `SRC_DEPS` (the last two are xbps-only) before installing an unknown profile.
- Back up important data before applying profiles that make deep system changes.

## 10. Quick glossary

| Term | Meaning |
| --- | --- |
| Profile | A file describing a group of packages to install. |
| Metapackage | A package with no code that only pulls dependencies. |
| Repo | A package repository. |
| Hook | A function run around install/remove (`pre_*`, `post_*`, `final_cleanup`). |
| VUR | Void User Repository, a community-managed repository. |
| `PNIX_LANG` | Log/help language code (`en`, `vi`, ...). |

## 11. Small desktop utilities

`recent-folders` keeps two bookmarks in GTK file dialogs:

- `00_Recent` opens the folder of the most recently opened or saved file.
- `01_Recent_Folders` lists the five most recent folders.

```sh
pnix-install recent-folders
# log out and back in to start the watcher
pnix-remove recent-folders
```

The watcher reads `~/.local/share/recently-used.xbel` locally and does not
send data anywhere. This version supports GTK dialogs only; KDE support comes
later.

The `copy-image-to-clipboard` profile adds a right-click action to copy image
pixels instead of a file path:

```sh
pnix-install copy-image-to-clipboard
```

The install hook writes the action for every file manager it finds among
Thunar, Nemo and Dolphin; after adding one, remove and install the profile
again. The shared helper copies through GTK, so office suites see `image/bmp`
and `image/tiff` as well as `image/png`, on X11 and Wayland. Restart the file
manager if the menu does not appear immediately.

See also:
- [README](../README.md) & [Roadmap](../ROADMAP.md)
- [Getting Started & XDG Layout](getting-started.en.md)
- [Writing Profile Hooks](hooks-guide.en.md)
- [Full CLI & Scripting Reference](cli-reference.en.md) (or run `<command> -h`)
