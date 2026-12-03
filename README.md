<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# pnix-cores

Execution layer of pnix: the `pnix-*` commands, backend drivers, message
catalogues, tests and vendored terminal tools. There is no build step; the
repository is used in place and installed through symlinks.

## Repository split

pnix is split into two published repositories:

| Repository | Contents |
| --- | --- |
| `pnix-cores` | this repository: scripts, messages, tests, docs and `vendor/` |
| `pnix-profiles` | upstream profile data: `cached_profiles/`, `templates/`, `catalog/`; user data lives in the gitignored `local/` |

The profile repository is checked out next to this one (as a git submodule or
sibling directory). pnix resolves it at runtime with `PNIX_PROFILES_ROOT`; set
that variable to override the lookup.

Package search uses `pnix-profiles/catalog/<distro>-catalog.tsv` (keywords,
package names, descriptions, tags). `catalog/recommend.tsv` stores directed
recommendations (tag/profile to profile/package). Validate both with
`scripts/catalog-check.sh`. Search caches a normalized index under the XDG cache
directory; use `pnix-search --refresh-index` or `PNIX_INDEX_CACHE=0` when needed.

## Quick install (release tarball)

Install `pnix` and `pnix-profiles` in user-space (`~/.local/share/pnix` and
`~/.local/bin`, no `sudo` or `git clone` required):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Re-run the same command to upgrade a tarball installation while preserving
`pnix-profiles/local/`, `.pnix.local.config` and `~/.local/pnix/`. (`pnix-update`
is for git checkouts.) See [`pnix-installer`](https://github.com/Dringaling/pnix-installer)
for `--version`, `--system`, `--lang` and `--no-prompt`.

## Install from source and test

```sh
make install            # asks user (~/.local/bin) or system (/usr/local/bin)
make test               # bats tests/
make lint               # shfmt -w . && shellcheck -x
```

`make install` only routes to `install.sh`; the script asks where to install:

- **user** (Enter, default): symlinks in `~/.local/bin`, no sudo. When that
  directory is missing from `PATH`, the installer appends a marked block to the
  rc files that already exist (`.bashrc`, `.zshrc`, `.profile`).
- **system**: symlinks in `/usr/local/bin`, re-running itself through
  `sudo`/`doas` when needed. Non-interactive runs default to system.

Pick a scope without prompting with `./install.sh --user` or
`./install.sh --system`; `make uninstall` / `./uninstall.sh --user` remove the
links and the PATH block again.

`make configure` asks again for the display language and editor. Runtime
settings live in `.pnix.local.config` (created from `.pnix.config`); source
builds reuse `$HOME/void-packages`. Interactive pickers use the bundled
`gum`/`fzf` (`PNIX_UI=auto|gum|fzf|plain`, `PNIX_UI_HEIGHT`). A three-line
brand header prints on a terminal (`PNIX_HEADER=auto|always|off`). Help is
rendered as markdown with `gum format`; long help opens `gum pager`
(`PNIX_UI_MARKDOWN=auto|pager|plain`, `PNIX_UI_MARKDOWN_LINES`,
`PNIX_UI_MARKDOWN_WIDTH`).

## Commands

| Command | Purpose |
| --- | --- |
| `pnix-search <keyword>` | Find profiles/catalog packages and install selected profiles. |
| `pnix-recommend <profile>` | Suggest related profiles/packages from `catalog/recommend.tsv` plus tag similarity. |
| `pnix-flow` | Interactive session: search several times, draft packages, build profiles, install once. |
| `pnix-cart` | Inspect, remove, prune or clear the saved profile cart. |
| `pnix-select` | Browse catalog/profile/installed packages and build a profile. |
| `pnix-create-profile <name> [pkg...]` | Create a profile from packages. |
| `pnix-update-profile <name> [pkg...]` | Merge or replace `DEPS` (default: merge). |
| `pnix-add-profile <name> [pkg...]` | Add packages to an existing profile. |
| `pnix-update` | Fast-forward `pnix-cores` and `pnix-profiles` from git. |
| `pnix-profile-sync` | Compare local profile forks with upstream; diff or take upstream. |
| `pnix-contribute` | Send local profile forks to upstream through a pull request. |
| `pnix-recover <profile>` | Rebuild a missing or damaged installed profile snapshot (`--all`, `--dry-run`, `--yes`). |
| `pnix-init`, `pnix-install`, `pnix-remove`, `pnix-list`, `pnix-gc`, `pnix-why`, `pnix-edit` | Existing profile lifecycle commands. |

## Documentation

- `docs/README.md` - user documentation index
- `docs/user-guide.en.md`, `docs/user-guide.vi.md` - beginner guides
- `docs/hooks-guide.en.md`, `docs/hooks-guide.vi.md` - profile hook API and lifecycle
- `tests/ENVIRONMENT.md` - environment-only switches and test hooks

Vendor documentation is shipped as per-tool zip files under `vendor/`;
`make install` extracts them and verifies `vendor/SHA256SUMS`.
