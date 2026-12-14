<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Contributing to pnix

> Keep the `pnix` core stupidly simple — all the real power and value belong in the profiles.

If you want to contribute to `pnix`, don't make the core smarter or heavier — share a profile that already works well on your own machine. A clever core feature helps a few; a solid profile saves everyone else from repeating the exact setup headache you already solved.

Whether you are sharing a clean profile for your favorite Linux distro or improving a backend driver, this guide explains the repository layout, coding standards, and test workflow. See [Technical Architecture](docs/architecture.en.md) for deeper core design notes.

---

## Ways to contribute

1. **Share profiles for your distro (`pnix-profiles`):**
   You do not need to touch the core engine to help hundreds of users. Use `pnix-init`, `pnix-edit`, test locally, and submit upstream with `pnix-contribute` (see [User Guide](docs/user-guide.en.md) and [Hooks Guide](docs/hooks-guide.en.md)).
2. **Test & polish backend drivers (`pnix` / `pnix-cores`):**
   Real-machine testing on `apt` (Debian, Ubuntu, Linux Mint, antiX) and `pacman` (Arch, Artix, CachyOS, EndeavourOS), bug reports, and driver fixes are especially welcome.
3. **Improve documentation & translations:**
   Message catalogs and help files live centrally under `lang/<lang>/{log,help}` (English and Vietnamese are included).

---

## Repository architecture

`pnix` is published across three focused repositories (all Git SHA-256):

| Repository | Role |
| --- | --- |
| [`pnix`](https://github.com/Dringaling/pnix) *(this repo / `pnix-cores`)* | CLI frontends (`bin/`), backend drivers (`drivers/`), shared helpers (`utils/`), centralized i18n (`lang/<lang>/{log,help}`), tests, docs, and checksum-pinned `vendor/` assets. |
| [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) | Read-only upstream profiles (`cached_profiles/`), full/minimal templates (`templates/`), localized template comments (`templates/lang/`), and search/recommendation catalogs (`catalog/`). User state lives in `~/.config/pnix/local/`. |
| [`pnix-installer`](https://github.com/Dringaling/pnix-installer) | Reproducible release tarball builder (`build-release.sh`), changelog merger (`build-release-notes.sh`), `vendor-lock.tsv`, and the one-line user installer (`pnix-install.sh`). |

---

## Core rules & style conventions

- **Never remove packages recursively:** `pnix-remove` must only remove the profile metapackage (`pnix-<token>-<NAME>`) and its `-rN` stage helpers — never pass `-R`/`-Rs`/`-Rns` or `autoremove`. Orphan cleanup belongs exclusively to `pnix-gc`.
- **Keep frontends strictly backend-neutral:** `bin/pnix-*` and shared `utils/` must never hard-code `xbps`, `apt`, or `pacman` flags. Backend specifics belong in `drivers/<backend>/`.
- **Centralized i18n:** Never hard-code user-facing log strings or scatter `.help` files outside `lang/<lang>/{log,help}`. Validate parity with `scripts/msg-tool.sh check`.
- **Safe prompt defaults:** Confirmations default to **no** (`[y/N]`) and non-interactive runs (`PNIX_NO_PROMPT=1` or no TTY) take the safe default.
- **Formatting & licenses:** 2-space shell indentation (`shfmt -d .` clean, `shellcheck -x` clean), English comments outside `lang/vi/`. Scripts/tests/Makefiles use **MPL-2.0** SPDX headers; profile data in `pnix-profiles` uses **CC0-1.0**.

---

## Development & testing commands

Run from the `pnix` (`pnix-cores`) repository root:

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

Before opening a Pull Request, please ensure relevant tests, `make lint`, `scripts/msg-tool.sh check`, and `tests/cleanup.sh --dry-run` (reporting `0`) all pass.
