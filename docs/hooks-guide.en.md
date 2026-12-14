<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](hooks-guide.vi.md)

# Writing profile hooks

Hooks are Bash functions that run around `pnix-install` and `pnix-remove`.
They live in `<name>-hooks.sh` next to `<name>.conf` (inline hooks in the
`.conf` still work, but the hooks file wins on duplicate names).

## Lifecycle

| Hook | When it runs | Failure |
| --- | --- | --- |
| `pre_install` | before a fresh install builds/installs | aborts; the profile symlink is rolled back |
| `post_install` | after a fresh install | aborts; no build record is written |
| `pre_upgrade` | before an existing package is upgraded | aborts |
| `prune` | after an upgrade build, before `post_upgrade`, only when the profile changed | aborts; the previous snapshot remains |
| `post_upgrade` | after a successful upgrade | aborts; the previous record remains |
| `pre_remove` | before the backend removes the package | aborts; package and record remain |
| `post_remove` | after the backend removes the package | aborts; the frontend keeps the profile entry |
| `final_cleanup` | on every driver exit, including failure and up-to-date skip | warns only; the original exit code is kept |

`prune` sees `PNIX_OLD_PROFILE_DIR` (installed snapshot) and
`PNIX_NEW_PROFILE_DIR` (staging snapshot); it must only remove the
difference and stay idempotent. `OWNED_PATHS` removed from the manifest are
pruned automatically unless they are still in `CONFIG_PATHS` or owned by
another snapshot.

A fresh install and an upgrade are mutually exclusive. A skipped/up-to-date
install runs no pre/post hook, but still runs `final_cleanup`. `pnix-gc`,
`pnix-list` and `pnix-why` never run hooks.

## Enabling and disabling

```sh
HOOKS=true                 # global switch (default: enabled)
HOOKS_DISABLE="post_remove pre_upgrade"
```

- Defined hooks run by default; list the ones you do not want in
  `HOOKS_DISABLE`. Names are case-insensitive and `post_install()` is accepted.
- `HOOKS=false` disables all hooks. `--no-hooks` wins over everything.
- The hooks file cannot change `HOOKS`/`HOOKS_DISABLE`; gating comes from the
  `.conf`.
- A disabled hook is skipped; if its function exists, pnix logs a warning.

## What a hook sees

```text
NAME PKG_NAME PKG_VERSION PKG_TOKEN
PNIX_CONF_FILE PNIX_PROFILE_DIR
PNIX_HOOK PNIX_HOOK_PHASE PNIX_HOOK_REASON
PNIX_HOOK_RESULT          # final_cleanup only: ok | failed:<code>
PNIX_ROOT PNIX_PROFILES_ROOT PNIX_DISTRO PNIX_BACKEND
PNIX_ASSUME_YES PNIX_ASSUME_NO     # 1 when -y / --assume-no is active
PNIX_OWNED_CLEANUP         # 1 during pnix-remove; skip deleting OWNED_PATHS
PNIX_UI PNIX_UI_PICKER PNIX_UI_HEIGHT PNIX_GUM_BIN PNIX_FZF_BIN
```

During `pnix-remove` and `pnix-gc`, `PNIX_PROFILE_DIR` points at the
installed snapshot, not the current definition in `pnix-profiles`.

Use `return 1` to abort. Do not call `exit`: hooks run in the driver process.

## UI API

Hooks call `pnix_hook_*`; never call `pnix_ui_*`, `gum`, `fzf` or `log_*_t`
directly.

| Function | Purpose |
| --- | --- |
| `pnix_hook_banner <title> [subtitle]` | title box; silent when `PNIX_NO_PROMPT=1` |
| `pnix_hook_ok <text>` | success box; `[OK]` fallback |
| `pnix_hook_err <text>` | error box; `[ERROR]` fallback; returns 0 |
| `pnix_hook_confirm <prompt> [--default no]` | yes/no, default no |
| `pnix_hook_assume_yes` | returns 0 when `-y` is active |
| `pnix_hook_assume_no` | returns 0 when `--assume-no` is active |
| `pnix_hook_ask <prompt> [--default TEXT]` | one-line input |
| `pnix_hook_menu [--multi]` | short action menu (gum) |
| `pnix_hook_pick [--multi]` | filter/pick a long list (fzf by default) |
| `pnix_hook_spin <title> -- cmd...` | spinner for a non-interactive command |
| `pnix_hook_info/warn/error <text>` | `[INFO]`/`[WARN]`/`[ERROR]` lines |
| `pnix_hook_msg <key> <default> [args...]` | translated hook text |

Rules:

- `pnix_hook_err` returns `0`; return your own non-zero status to abort.
- `pnix_hook_confirm` answers yes under `-y` and no under `--assume-no`;
  `--assume-no` wins when both are present.
- `pnix_hook_menu`/`pnix_hook_pick` return `1` in non-interactive runs instead
  of reading stdin.
- `pnix_hook_spin` is only for commands that do not need the terminal. Never
  wrap `elevate`, an editor or a password prompt; `pnix_ui_run` forces plain
  execution for `elevate`.
- Do not change `PNIX_UI`, `PNIX_UI_PICKER` or `FZF_DEFAULT_OPTS` from a hook.
- Use `pnix_hook_ok` for information that must appear in CI; banners are
  suppressed when `PNIX_NO_PROMPT=1`.

## Example

```sh
pre_install() {
  pnix_hook_info "Preparing ${NAME}..."
}

post_install() {
  pnix_hook_ok "Installed ${PKG_NAME}"
  if pnix_hook_confirm "Enable the example service now?"; then
    systemctl --user enable --now example.service
  fi
}

pre_remove() {
  pnix_hook_confirm "Remove the example data too?" && echo "user chose yes"
}

final_cleanup() {
  [ "${PNIX_HOOK_RESULT}" = "ok" ] && pnix_hook_ok "Cleanup finished"
}
```

## Profile assets

A directory-layout profile may ship helper files in `assets/` next to its
`.conf`:

```text
local/cached_profiles/void/example/
├── example.conf
├── example-hooks.sh
└── assets/
    └── example-tool
```

Assets are text-only regular files; symlinks and binaries are rejected.

Hooks read them through `$PNIX_PROFILE_DIR`:

```sh
post_install() {
  install -Dm755 "${PNIX_PROFILE_DIR}/assets/example-tool" \
    "$HOME/.local/bin/example-tool"
}
```

- Assets are part of the profile digest, so editing one triggers a rebuild.
- Importing an external `.conf` copies a sibling `assets/` directory.
- Only regular files are hashed and copied; symlinks are skipped.
- A flat `<name>.conf` does not own an `assets/` directory.

## Config files and notes

```sh
CONFIG_PATHS="
  $HOME/.config/example
  $HOME/.local/share/example
"
NOTES="
  Log in again to apply the new group.
"
REMOVE_CONFIG_PROMPT=true
```

- Install prints the paths and notes in a result box.
- Remove offers to move the paths to the desktop trash (default no). Only paths
  under `$HOME` are accepted; `..`, globs and symlinks are rejected. Files are
  never deleted in place.
- `REMOVE_CONFIG_PROMPT=false`, `--no-hooks`, `PNIX_NO_PROMPT=1` or a
  non-interactive run skip the prompt.
- `pnix-list --details` shows the paths and notes.

## Generated files

```sh
OWNED_PATHS="
  $HOME/.local/bin/example-tool
  $HOME/.config/autostart/example.desktop
"
```

- `OWNED_PATHS` lists files pnix creates (scripts, desktop entries, autostart
  files). `pnix-remove` deletes them with `-y`, moves them to trash with
  `--assume-no`, or asks `Delete / Trash / Keep` (default trash).
- Only regular files and symlinks under `$HOME` are accepted; directories must
  use `CONFIG_PATHS` (trash).
- `--no-hooks` skips this cleanup; files may remain.
- During `pnix-remove`, hooks see `PNIX_OWNED_CLEANUP=1`; do not `rm -f` these
  files in `post_remove`, let `pnix-remove` apply the policy.

## Manifest rules

- Every persistent side effect must be declared: `OWNED_PATHS` for files under
  `$HOME`, `CONFIG_PATHS` for user files (never deleted), and `post_remove`/
  `prune` for system effects.
- Paths are static: no globs, arbitrary `$VAR`, backticks or `~user`; use `$HOME/...` (avoid `~/...` since quotes do not expand `~` when sourcing `.conf`).
- Never put shared files (`uca.xml`, `tmux.conf`, `.bashrc`) in `OWNED_PATHS`;
  manage them from a hook with a marker block.
- Two installed profiles may not declare the same `OWNED_PATHS` path; the
  install is refused.
- When a resource leaves the manifest, bump `VERSION` so the upgrade prunes it;
  upgrades never delete `CONFIG_PATHS`.
- `scripts/check-profiles.sh` enforces the static/duplicate rules and warns
  about shared paths and hooks without a teardown path.

## Translating hook messages

Add `<name>-hooks.<lang>.log` next to the hooks file:

```text
# myapp-hooks.vi.log
hook.install.done|Đã cài %s
```

- Format: `hook.key|text`; keys start with `hook.`.
- `PNIX_HOOK_LANG` (env > `~/.config/pnix/config` > `PNIX_LANG` > `en`) selects the
  language.
- Missing keys fall back to English, then to the default passed to
  `pnix_hook_msg`.
- Malformed lines are ignored; the last duplicate key wins.

## Checklist before publishing a profile

1. `bash -n <name>-hooks.sh` passes.
2. `pnix-list --details <name>` shows the hooks you expect and no unexpected
   `HOOKS_DISABLE` entry.
3. Test install, upgrade and remove in a throw-away environment.
4. Read every `CONFIG_PATHS` entry; it must be under `$HOME` and owned by the
   profile.
5. Keep `final_cleanup` non-interactive.
