<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Lifecycle Hooks, Contract Environment, and Error Handling

This reference documents all 8 lifecycle hooks executed via `pnix_hook_run`, their exact execution order, exported environment variables, and how `pnix` handles non-zero exit codes (`rc != 0`).

---

## 1. Execution Timelines

### Install & Upgrade (`pnix-install` -> `<backend>ix-install.sh`)

1. Validate `.conf` (text-only, required fields, `HOOKS` setting, hook syntax) and `pnix_state_lock`.
2. Create staging snapshot (`$PNIX_STATE_DIR/<distro>/staging/<name>/`).
3. If `HOOK_PHASE=install`: run **`pre_install`** (`PNIX_HOOK_PHASE=install`, `PNIX_HOOK_REASON=fresh`).
   If `HOOK_PHASE=upgrade`: run **`pre_upgrade`** (`PNIX_HOOK_PHASE=upgrade`, `PNIX_HOOK_REASON=upgrade|reinstall`).
4. Install `PRE_DEPS` stages (`-rN`), `SRC_DEPS` (xbps only), and main metapackage (`pnix-<token>-<NAME>`).
5. Record state (`pnix_record_set`).
6. If upgrade with `PNIX_OLD_PROFILE_DIR`: run **`prune`** (`PNIX_HOOK_PHASE=prune`, `PNIX_HOOK_REASON=prune`).
7. Run **`post_install`** (fresh) or **`post_upgrade`** (upgrade/reinstall).
8. Prune old `OWNED_PATHS` (on upgrade) and commit sealed snapshot (`installed/<name>/`).
9. On `EXIT` (success or failure): `pnix_hook_exit_trap` runs **`final_cleanup`**, then removes `$TMP_DIR`.

### Remove (`pnix-remove` -> `utils/driver-remove.sh`)

1. Check ownership (`Case A–F`), snapshot integrity, and `--no-hooks`.
2. Run **`pre_remove`** (`PNIX_HOOK_PHASE=remove`, `PNIX_HOOK_REASON=remove`).
3. Remove main metapackage and `-rN` stages (descending order).
4. Delete state record (`pnix_record_del`).
5. Run **`post_remove`** (`PNIX_HOOK_PHASE=remove`, `PNIX_HOOK_REASON=remove`).
6. Clean up `OWNED_PATHS`, offer `CONFIG_PATHS` trash, remove snapshot and symlink (when no other owned token remains).
7. On `EXIT`: `pnix_hook_exit_trap` runs **`final_cleanup`**, then removes `$TMP_DIR`.

---

## 2. Exported Contract Variables

| Variable | Available in | Values / Purpose |
| --- | --- | --- |
| `PNIX_HOOK` | All hooks | Current hook name (`pre_install`, `post_install`, `pre_upgrade`, `prune`, `post_upgrade`, `pre_remove`, `post_remove`, `final_cleanup`). |
| `PNIX_HOOK_PHASE` | All hooks | `install`, `upgrade`, `prune`, `remove`, or `cleanup`. |
| `PNIX_HOOK_REASON` | All hooks | `fresh`, `upgrade`, `reinstall`, `prune`, `remove`, or `cleanup`. |
| `PNIX_HOOK_RESULT` | `final_cleanup` | `ok` when the driver exited `0`, or `failed:<rc>` on failure. |
| `PNIX_CONF_FILE` | All hooks | Absolute path to the profile `.conf` (inside `staging/` during install, `installed/` during remove). |
| `PNIX_PROFILE_DIR` | All hooks | Directory containing `PNIX_CONF_FILE` (place helper scripts, assets, and `-hooks.<lang>.log` here). |
| `PNIX_OLD_PROFILE_DIR` | `pre_upgrade`, `prune`, `post_upgrade` | Previous `installed/<name>/` snapshot directory during an upgrade (empty on fresh install). |
| `PNIX_ASSUME_YES` | All hooks | `1` when `-y/--yes/--assume-yes/--no-confirm` (or batch auto-yes) is active, else `0`. |
| `PNIX_ASSUME_NO` | All hooks | `1` when `--assume-no` is active, else `0`. |
| `PNIX_NO_PROMPT` | All hooks | `1` in non-interactive runs (`pnix_hook_interactive` returns `1`). |

---

## 3. Non-Zero Exit Code (`rc != 0`) Matrix

| Hook | When called | Behavior on `rc != 0` | `final_cleanup` runs? |
| --- | --- | --- | --- |
| `pre_install` | Before `PRE_DEPS`, `SRC_DEPS`, and main package | Aborts immediately (`set -e`); **no** packages are installed; `pnix-install` rolls back profile registration and `staging/`; exits with `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_upgrade` | Before `PRE_DEPS`, `SRC_DEPS`, and main package (existing install) | Aborts immediately; old package and sealed snapshot remain untouched; rolls back `staging/`; exits with `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `prune` | Upgrade only, after main package & `pnix_record_set`, before `post_upgrade` | Stops before `post_upgrade`; new package is in the package manager, but `pnix-install` does **not** commit the new snapshot; exits with `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_install` | After main package & `pnix_record_set` | Driver exits `$rc`; package stays installed, but `pnix-install` reports error and does **not** commit the new snapshot (detectable via `pnix-list` / `pnix-recover`). | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_upgrade` | After `prune` (if any) | Same as `post_install`: exits `$rc` without committing the new snapshot. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_remove` | In `driver-remove.sh`, before removing main package & `-rN` | Cancels removal immediately; packages, state, symlinks, and `OWNED_PATHS` stay untouched; exits with `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_remove` | After removing main package, `-rN`, and `pnix_record_del` | Exits `$rc`; `pnix-remove` stops snapshot/symlink/`OWNED_PATHS` cleanup for that failed profile. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `final_cleanup` | In driver `trap EXIT` (`pnix_hook_exit_trap`) | Runs under `set +e`; a non-zero return only logs a warning (`log_warn_t`) and **never** alters the driver's exit code. Interactive prompts are blocked by `pnix_hook_no_prompt_guard`. | Never recurses (`PNIX_HOOK_EXITING=1`) |

---

## 4. Disabling & Overriding Hooks

- `HOOKS=false` in `.conf` disables all hooks for that profile.
- `HOOKS_DISABLE="post_install final_cleanup"` in `.conf` skips specific hooks (case-insensitive; `post_install()` is accepted).
- `--no-hooks` on `pnix-install` or `pnix-remove` overrides `HOOKS=true` for that run.
