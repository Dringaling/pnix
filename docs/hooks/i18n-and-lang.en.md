<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Hook Internationalization (`PNIX_HOOK_LANG` & Catalogues)

Profile hooks can be localized independently from the core CLI using per-profile catalogue files and `PNIX_HOOK_LANG`.

---

## 1. Language Resolution (`pnix_hook_lang`)

- **Signature:** `pnix_hook_lang`
- **Priority order (highest to lowest):**
  1. `PNIX_HOOK_LANG` environment variable (e.g. `PNIX_HOOK_LANG=vi pnix-install myprofile`)
  2. `PNIX_HOOK_LANG` in `~/.config/pnix/config` / `.pnix.local.config`
  3. `PNIX_LANG` (env or config)
  4. `en` (fallback default)
- **Exit code & stdout:** Always `0`; prints the resolved language code (e.g. `en` or `vi`).

---

## 2. Catalogue File Convention & Loading (`pnix_hook_catalog_load`)

- **Signature:** `pnix_hook_catalog_load [<conf_file>]`
- **File naming & placement:** Place `<name>-hooks.<lang>.log` right next to `<name>.conf` and `<name>-hooks.sh`:
  ```
  myprofile/
  ├── myprofile.conf
  ├── myprofile-hooks.sh
  ├── myprofile-hooks.en.log
  └── myprofile-hooks.vi.log
  ```
- **Catalogue format & key filter:**
  - UTF-8 text lines in `key|printf-template` format (`#` comments and blank lines are ignored).
  - Only keys starting with `hook.` and containing `[A-Za-z0-9_.-]` are loaded (`_pnix_hook_load_into`).
- `pnix_hook_run` calls `pnix_hook_catalog_load` automatically before each hook; `pnix_hook_msg` also loads it lazily if a hook file is sourced directly.

---

## 3. Formatting Messages (`pnix_hook_msg`)

- **Signature:** `pnix_hook_msg <key> <default> [printf args...]`
- **3-tier fallback:**
  1. `PNIX_HOOK_MSG_CUR[$key]` (`<name>-hooks.<lang>.log`)
  2. `PNIX_HOOK_MSG_EN[$key]` (`<name>-hooks.en.log`)
  3. `<default>` argument passed by the hook
- **Parameters:**
  | Argument | Required | Description |
  | --- | --- | --- |
  | `<key>` | Yes | Key starting with `hook.` (e.g. `hook.ask_enable`). |
  | `<default>` | Yes | Fallback `printf` template if neither catalogue defines `<key>`. |
  | `[printf args...]` | No | Values formatted into `%s` placeholders. |
- **Exit code & stdout:** `0` with the formatted string on stdout (`1` if `<key>` is empty).

---

## 4. Complete Bilingual Example

`myprofile-hooks.en.log`:
```
hook.ask_enable|Enable %s background service?
hook.done|Configured %s for user %s.
```

`myprofile-hooks.vi.log`:
```
hook.ask_enable|Bật dịch vụ nền cho %s?
hook.done|Đã cấu hình %s cho người dùng %s.
```

`myprofile-hooks.sh`:
```bash
post_install() {
  local prompt msg
  prompt="$(pnix_hook_msg hook.ask_enable "Enable %s background service?" "$NAME")"
  if pnix_hook_confirm --default no --prompt "$prompt"; then
    msg="$(pnix_hook_msg hook.done "Configured %s for user %s." "$NAME" "$USER")"
    pnix_hook_info "$msg"
  fi
}
```
