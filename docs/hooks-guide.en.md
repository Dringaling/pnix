<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Profile Hooks Developer Guide (`-hooks.sh`)

Profiles can include a sibling `<name>-hooks.sh` script next to `<name>.conf` to run lifecycle setup, migration, or cleanup steps. Hooks are sourced inside the driver process and **must** use the stable `pnix_hook_*` facade in `utils/hook.sh` rather than calling `pnix_ui_*`, `gum`, `fzf`, or `log_*_t` directly.

---

## Detailed Reference Guides

- [Lifecycle Hooks, Contract Environment, and Error Handling](hooks/lifecycle-and-errors.en.md)
- [UI API: Interactive Prompts & Guards (`confirm`, `ask`, `menu`, `pick`, `interactive`, `assume_*`)](hooks/api-ui-prompts.en.md)
- [UI API: Output, Banners & Spinners (`banner`, `ok`, `err`, `info`, `warn`, `error`, `spin`)](hooks/api-ui-output.en.md)
- [Hook Internationalization (`PNIX_HOOK_LANG` & `<name>-hooks.<lang>.log`)](hooks/i18n-and-lang.en.md)

---

## 1. Profile Fields & CLI Switches

- `HOOKS=true` (default) / `HOOKS=false`: enable or disable all hooks for the profile (`--no-hooks` overrides `HOOKS=true`).
- `HOOKS_DISABLE="post_install final_cleanup"`: skip specific hooks (case-insensitive).
- `OWNED_PATHS`: regular files or symlinks under `$HOME` owned by the profile (auto-cleaned on remove/upgrade prune).
- `CONFIG_PATHS` & `REMOVE_CONFIG_PROMPT`: user config paths offered to trash on remove.
- `NOTES`: post-install summary notes printed after install.

---

## 2. Lifecycle Timeline & Error Handling (`rc != 0`)

| Hook | When called | Behavior on `rc != 0` | `final_cleanup` runs? |
| --- | --- | --- | --- |
| `pre_install` | Before `PRE_DEPS`, `SRC_DEPS`, and main package | Aborts immediately; no packages installed; rolls back registration & `staging/`; exits `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_upgrade` | Before `PRE_DEPS`, `SRC_DEPS`, and main package (existing install) | Aborts immediately; old package & snapshot untouched; rolls back `staging/`; exits `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `prune` | Upgrade only, after main package & `pnix_record_set`, before `post_upgrade` (requires `PNIX_OLD_PROFILE_DIR`) | Stops before `post_upgrade`; new package installed, new snapshot **not** committed; exits `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_install` | After main package & `pnix_record_set` | Driver exits `$rc`; package stays installed, new snapshot **not** committed. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_upgrade` | After `prune` (if any) | Same as `post_install`: exits `$rc` without committing the new snapshot. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_remove` | Before removing main package & `-rN` | Cancels removal; packages, state, symlinks, and `OWNED_PATHS` stay untouched; exits `$rc`. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_remove` | After removing main package, `-rN`, and `pnix_record_del` | Exits `$rc`; `pnix-remove` stops snapshot/symlink/`OWNED_PATHS` cleanup for that profile. | Yes (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `final_cleanup` | Driver `trap EXIT` (`pnix_hook_exit_trap`) | Runs with `set +e`; non-zero return only warns and **never** changes driver exit code. Prompts are blocked. | Never recurses |

See [Lifecycle & Error Handling](hooks/lifecycle-and-errors.en.md) for the full timeline and exported `PNIX_HOOK_*` variables.

---

## 3. Internationalization (`PNIX_HOOK_LANG`)

Hook language resolves in priority order: `PNIX_HOOK_LANG` (env) > `PNIX_HOOK_LANG` (`~/.config/pnix/config`) > `PNIX_LANG` > `en`. Place `<name>-hooks.<lang>.log` (`hook.<key>|<printf template>`) next to `<name>.conf` and format strings with `pnix_hook_msg <key> <default> [args...]`. See [Hook i18n Guide](hooks/i18n-and-lang.en.md).

---

## 4. Public `pnix_hook_*` API Index

| Function | Purpose | Reference |
| --- | --- | --- |
| `pnix_hook_confirm` | Yes/no prompt honoring `--assume-no` / `-y` | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_ask` | Single-line text input with `--default` | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_menu` | Single/multi menu via `gum choose` / `fzf` | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_pick` | Searchable `fzf` / plain picker | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_interactive` | Check if interactive prompts are allowed | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_assume_yes` | Check `PNIX_ASSUME_YES=1` | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_assume_no` | Check `PNIX_ASSUME_NO=1` | [Prompts](hooks/api-ui-prompts.en.md) |
| `pnix_hook_banner` | Styled banner box | [Output](hooks/api-ui-output.en.md) |
| `pnix_hook_ok` / `pnix_hook_err` | Styled `OK` / `ERROR` status box | [Output](hooks/api-ui-output.en.md) |
| `pnix_hook_info` / `pnix_hook_warn` / `pnix_hook_error` | Consistent `[INFO]` / `[WARN]` / `[ERROR]` logs | [Output](hooks/api-ui-output.en.md) |
| `pnix_hook_spin` | Spinner + live log tail (**never** wrap `sudo`/`doas`) | [Output](hooks/api-ui-output.en.md) |
| `pnix_hook_lang` | Resolve active hook language | [i18n](hooks/i18n-and-lang.en.md) |
| `pnix_hook_catalog_load` | Load `<name>-hooks.<lang>.log` | [i18n](hooks/i18n-and-lang.en.md) |
| `pnix_hook_msg` | Format localized message with 3-tier fallback | [i18n](hooks/i18n-and-lang.en.md) |

---

## 5. End-to-End Example (`myapp-hooks.sh`)

```bash
post_install() {
  pnix_hook_banner "myapp" "Finalizing user setup"
  if pnix_hook_confirm --default no --prompt "$(pnix_hook_msg hook.enable "Enable %s?" "$NAME")"; then
    pnix_hook_spin "Refreshing desktop database..." -- update-desktop-database "$HOME/.local/share/applications"
    pnix_hook_ok "myapp setup complete."
  fi
}

final_cleanup() {
  pnix_hook_info "Finished with result: ${PNIX_HOOK_RESULT:-ok}"
}
```
