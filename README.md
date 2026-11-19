<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# pnix-cores

Execution layer of pnix: the `pnix-*` commands, backend drivers, message
catalogues, tests and vendored terminal tools. There is no build step; the
repository is used in place and installed through symlinks.

## Repository split

pnix is split into three repositories:

| Repository | Contents |
| --- | --- |
| `pnix` | project documentation: `AGENTS.md`, `plan/`, `discussions/`, submodule links |
| `pnix-cores` | this repository: scripts, messages, tests, docs and `vendor/` |
| `pnix-profiles` | profile data only: `profiles/`, `cached_profiles/`, `unused/`, `templates/` |

The profile repository is checked out next to this one (as a git submodule of
the `pnix` root, or as a sibling directory). pnix resolves it at runtime with
`PNIX_PROFILES_ROOT`; set that variable to override the lookup.

## Install and test

```sh
sudo make install       # symlink bin/pnix-* into /usr/local/bin
make test               # bats tests/
make lint               # shfmt -w . && shellcheck -x
```

`make configure` asks again for the display language and editor. Runtime
settings live in `.pnix.config`; source builds reuse `$HOME/void-packages`.

## Documentation

- `docs/README.md` - user documentation index
- `docs/user-guide.en.md`, `docs/user-guide.vi.md` - beginner guides
- `tests/ENVIRONMENT.md` - environment-only switches and test hooks

Architecture notes and the workflow live in the `pnix` root repository
(`plan/` and `discussions/`).
