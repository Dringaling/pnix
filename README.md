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
| `pnix-profiles` | profile data only: `profiles/`, `cached_profiles/`, `unused/`, `templates/`, `catalog/` |

The profile repository is checked out next to this one (as a git submodule or
sibling directory). pnix resolves it at runtime with `PNIX_PROFILES_ROOT`; set
that variable to override the lookup.

Package search uses `pnix-profiles/catalog/<distro>-catalog.tsv` (keywords,
package names, descriptions, tags). Validate catalog data with
`scripts/catalog-check.sh`.

## Install and test

```sh
sudo make install       # symlink bin/pnix-* into /usr/local/bin
make test               # bats tests/
make lint               # shfmt -w . && shellcheck -x
```

`make configure` asks again for the display language and editor. Runtime
settings live in `.pnix.local.config` (created from `.pnix.config`); source
builds reuse `$HOME/void-packages`. Interactive pickers use the bundled
`gum`/`fzf` (`PNIX_UI=auto|gum|fzf|plain`, `PNIX_UI_HEIGHT`).

## Commands

| Command | Purpose |
| --- | --- |
| `pnix-search <keyword>` | Find profiles/catalog packages and install selected profiles. |
| `pnix-select` | Browse catalog/profile/installed packages and build a profile. |
| `pnix-create-profile <name> [pkg...]` | Create a profile from packages. |
| `pnix-update-profile <name> [pkg...]` | Merge or replace `DEPS` (default: merge). |
| `pnix-add-profile <name> [pkg...]` | Add packages to an existing profile. |
| `pnix-init`, `pnix-install`, `pnix-remove`, `pnix-list`, `pnix-gc`, `pnix-why`, `pnix-edit` | Existing profile lifecycle commands. |

## Documentation

- `docs/README.md` - user documentation index
- `docs/user-guide.en.md`, `docs/user-guide.vi.md` - beginner guides
- `tests/ENVIRONMENT.md` - environment-only switches and test hooks

Vendor documentation is shipped as per-tool zip files under `vendor/`;
`make install` extracts them and verifies `vendor/SHA256SUMS`.
