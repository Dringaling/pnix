<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](cli-reference.vi.md)

# Full CLI & Scripting Reference

Everyday users only need `pnix-flow` and `pnix-list` (plus `pnix` to view the quick guide). Under the hood, `pnix` ships **20 focused commands** so power users, profile authors, and scripts can compose any step explicitly. Run `<command> -h` for complete per-command help.

---

## 1. Main interactive commands

| Command | Scope | Description |
| --- | --- | --- |
| `pnix` | Local documentation | Render `README.<lang>.md` in your configured language (`PNIX_LANG`, fallback to `README.md`; supports `--lang`, `--plain`). |
| `pnix-flow` | Search, draft & batch-install | Guided interactive session: search profiles/catalogs/repos, collect draft packages, create/update profiles, and install in one batch. |
| `pnix-list` | Local profiles & installed packages | Unified browser for profiles on your machine and installed packages (`SOURCE STATUS REGISTERED NAME TOKEN VERSION` on TTY with 3-part preview, scroll via `Ctrl+U/D` / `Alt+↑↓`, contextual actions `Install`/`Update`/`Reinstall (--force)`/`Edit`/`Recover`/`Remove`/`Archive`/`gc-token`; supports `--installed`, `--all-tokens`, `--pkg-names`, `--action`, `--plain`). |

---

## 2. Core execution commands

Direct commands for running individual lifecycle steps explicitly or inside automation scripts:

| Command | Description |
| --- | --- |
| `pnix-search <query>` | Search profiles, curated catalogs, and backend repositories with `fzf` preview (`--repo`, `--refresh-index`). |
| `pnix-install <name...>` | Validate, build, and install one or more profiles (`-a/--all`, `-u/--update`, `-f/--force`, `--overwrite`, `--no-hooks`). Pass backend flags after `--`. |
| `pnix-remove <name...>` | Remove one or more profile metapackages without recursive dependency removal (`-f/--force`, `-u` archive local to `unused/`, `--gc`, `--token <HEX>`). |
| `pnix-gc` | Clean broken symlinks, orphaned metapackages, stale snapshots (`--prune`), `local/unused/`, and backend package orphans (`--force` same-UID old tokens, `--token <HEX>` explicit cleanup). |
| `pnix-recover <name>` | Rebuild missing or corrupted installed snapshots (`--all`, `--token <HEX>`, `--dry-run`, `--yes`) or rotate your ownership token (`--rotate-token`, `--from-token <HEX>`). |
| `pnix-init [name]` | Initialize workspace and scaffold a profile from a distro template (`--full`, `--min`, `-t`, `-d`, `-v` Python venv scan). |
| `pnix-edit [name]` | Pick (on TTY), fork (if upstream), and edit `<name>.conf` / `<name>-hooks.sh` with syntax validation (`bash -n`) and post-edit install prompt (`--no-install`). |
| `pnix-why <pkg>` | Trace which enabled profiles (or other users/tokens on the machine via `.meta`) hold a package. |

---

## 3. Supporting & standalone commands

Useful for scripting profile edits, recommendations, or cart management:

| Command | Description |
| --- | --- |
| `pnix-add-profile` | Append packages to an existing profile (`pnix-update-profile` merge shorthand). |
| `pnix-create-profile` | Create a profile directly from package names or a file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Merge or `--replace` packages in a profile's `DEPS` (creates a `.bak` backup). |
| `pnix-select` | Browse catalog, profile, or installed packages and turn selections into a profile. |
| `pnix-recommend [name]` | Suggest related profiles and packages from `catalog/recommend.tsv` and tag similarity (opens picker on TTY when omitted). |
| `pnix-cart` | Inspect, prune, remove, or clear the saved `pnix-flow` profile cart. |

---

## 4. Update, sync & contribute

| Command | Description |
| --- | --- |
| `pnix-update` | Update `pnix-cores` and `pnix-profiles` (Git fast-forward or release tarball swap/rollback) and launch `pnix-profile-sync` on upstream fork changes. |
| `pnix-profile-sync` | 3-way compare local profile forks against upstream interactively or via `--check`, `--diff`, `--take-upstream` (with automatic backup). |
| `pnix-contribute` | Validate and submit local profile additions/edits upstream via an interactive 5-step wizard or scripted CLI Pull Request flow (`--no-wizard`). |

---

## 5. Non-interactive scripting & safety contracts

`pnix` is interactive on a TTY and falls back cleanly to predictable plain CLI output in scripts and CI:

- **Safe confirmation defaults:** Prompts use `[y/N]` and default to **no** (except interactive update-only `[Y/n]`). Non-interactive runs (`PNIX_NO_PROMPT=1` or no TTY) take the safe default and never auto-accept.
- **Explicit override flags:** `-y` / `--yes` / `--assume-yes` / `--no-confirm` accept prompts; `--assume-no` always overrides yes.
- **Plain output:** Pass `--plain` (or `PNIX_UI=plain`) to disable `fzf`/`gum` widgets and print plain tab/column output.
- **Snapshots & recovery:** Installed profiles are recorded as hash-verified sealed snapshots under `~/.local/state/pnix/`. If a snapshot is ever missing or damaged, repair it with `pnix-recover --all --dry-run` followed by `pnix-recover --all`.
- **Environment switches:** See [`tests/ENVIRONMENT.md`](../tests/ENVIRONMENT.md) for all environment variables and test hooks.
