<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# UI API Reference: Interactive Prompts & Guards

Every function below lives in `utils/hook.sh`. Hooks **must** call `pnix_hook_*` instead of `pnix_ui_*`, `gum`, or `fzf` directly.

---

## 1. `pnix_hook_interactive`

- **Signature:** `pnix_hook_interactive`
- **What it does:** Checks whether the current session allows interactive prompts or menus.
- **Parameters:** None.
- **Exit code & stdout:** Returns `0` when `PNIX_NO_PROMPT != 1` and either `PNIX_ASSUME_TTY=1` or both stdin and stdout are TTYs (`-t 0 && -t 1`). Returns `1` otherwise. No stdout.
- **Example:**
  ```bash
  if pnix_hook_interactive; then
    choice="$(pnix_hook_menu --header "Select mode:" "fast" "safe" || true)"
  fi
  ```

---

## 2. `pnix_hook_assume_yes` & `pnix_hook_assume_no`

- **Signature:** `pnix_hook_assume_yes` / `pnix_hook_assume_no`
- **What they do:** Inspect the frontend's `-y/--yes/--assume-yes/--no-confirm` (`PNIX_ASSUME_YES=1`) and `--assume-no` (`PNIX_ASSUME_NO=1`) flags.
- **Parameters:** None.
- **Exit code & stdout:** Return `0` when the flag is `1`, `1` otherwise. No stdout.
- **Example:**
  ```bash
  if pnix_hook_assume_no; then
    pnix_hook_info "Skipping optional setup (--assume-no)."
    return 0
  fi
  ```

---

## 3. `pnix_hook_confirm`

- **Signature:** `pnix_hook_confirm [--prompt <text>] [--default yes|no] [--plain] [--] [<prompt>]`
- **What it does:** Prompts for yes/no via `gum confirm` (or `[y/N]` / `[Y/n]` plain fallback). Honors `PNIX_ASSUME_NO=1` (always `1`), then `PNIX_ASSUME_YES=1` (always `0`), then `final_cleanup` (`PNIX_NO_PROMPT=1` guard returns the safe default).
- **Parameters:**
  | Flag / Arg | Default | Required | Description |
  | --- | --- | --- | --- |
  | `--prompt <text>` | `""` | No | Question text (can also be passed positionally). |
  | `--default yes\|no` | `no` | No | Default answer when pressing Enter or in non-interactive mode. |
  | `--plain` | off | No | Force plain `[y/N]` / `[Y/n]` prompt without `gum`. |
- **Exit code & stdout:** `0` = yes, `1` = no. Prompt goes to TTY/stderr, nothing to stdout.
- **Example:**
  ```bash
  if pnix_hook_confirm --default no --prompt "Enable system service?"; then
    sudo ln -sfn /etc/sv/foo /var/service/foo
  fi
  ```

---

## 4. `pnix_hook_ask`

- **Signature:** `pnix_hook_ask [--prompt <text>] [--default <value>] [--plain] [--]`
- **What it does:** Prompts for a single line of text via `gum input` (or plain `read`). Under `final_cleanup`, `PNIX_NO_PROMPT=1` is forced so it never blocks and returns `--default`.
- **Parameters:**
  | Flag | Default | Required | Description |
  | --- | --- | --- | --- |
  | `--prompt <text>` | `""` | No | Input prompt / placeholder. |
  | `--default <value>` | `""` | No | Returned in non-interactive mode or when input is empty (if non-empty). |
  | `--plain` | off | No | Skip `gum input` and read directly from stdin/TTY. |
- **Exit code & stdout:** `0` with the entered string (or `--default`) on stdout; `1` if cancelled or empty in non-interactive mode without `--default`.
- **Example:**
  ```bash
  port="$(pnix_hook_ask --prompt "Listen port:" --default "8080" || true)"
  [ -n "$port" ] || port="8080"
  ```

---

## 5. `pnix_hook_menu`

- **Signature:** `pnix_hook_menu [--multi] [--header <text>] [--height <n>] [--plain] [--tool gum|fzf] [--] <item>...`
- **What it does:** Shows a single- or multi-select menu via `gum choose` (or `fzf` / numbered plain list). Immediately returns `1` when `pnix_hook_interactive` is false. Items can also be piped via stdin if omitted from arguments.
- **Parameters:**
  | Flag / Arg | Default | Required | Description |
  | --- | --- | --- | --- |
  | `--multi` | off | No | Allow selecting multiple items. |
  | `--header <text>` | `""` | No | Header text above the menu. |
  | `--height <n>` | auto | No | Menu height. |
  | `--plain` | off | No | Force numbered terminal menu. |
  | `--tool gum\|fzf` | `gum` | No | Preferred picker tool (overridden by `PNIX_UI=fzf`). |
  | `<item>...` | stdin | No | Menu choices. |
- **Exit code & stdout:** `0` with selected line(s) on stdout; `1` on cancel or non-interactive run (always guard with `|| true` under `set -e`).
- **Example:**
  ```bash
  mode="$(pnix_hook_menu --header "SSH auth mode:" "Tailscale" "OpenSSH" || true)"
  case "$mode" in
    Tailscale) pnix_hook_info "Using Tailscale SSH" ;;
    OpenSSH) pnix_hook_info "Using OpenSSH" ;;
  esac
  ```

---

## 6. `pnix_hook_pick`

- **Signature:** `pnix_hook_pick [--multi] [--prompt <text>] [--query <text>] [--preview <cmd>] [--delimiter <char>] [--with-nth <spec>] [--header <text>] [--height <n>] [--plain] [--] <item>...`
- **What it does:** Opens an `fzf` (or `--plain` when `PNIX_UI=plain`) searchable picker. Immediately returns `1` when `pnix_hook_interactive` is false. Reads items from arguments or stdin.
- **Parameters:**
  | Flag / Arg | Default | Required | Description |
  | --- | --- | --- | --- |
  | `--multi` | off | No | Enable multi-selection (`Tab` / `Ctrl+A`). |
  | `--prompt <text>` | `""` | No | `fzf` prompt string. |
  | `--query <text>` | `""` | No | Initial search query. |
  | `--preview <cmd>` | `""` | No | Preview command for `fzf --preview`. |
  | `--delimiter <char>` | `""` | No | Field delimiter (`fzf -d`). |
  | `--with-nth <spec>` | `""` | No | Visible columns (`fzf --with-nth`). |
  | `--header <text>` | `""` | No | Header line above the list. |
  | `--height <n>` | `40%` | No | Picker height. |
  | `--plain` | off | No | Numbered plain fallback. |
- **Exit code & stdout:** `0` with selected line(s) on stdout; `1` on cancel (`Esc`) or non-interactive run (guard with `|| true`).
- **Example:**
  ```bash
  picked="$(pnix_hook_pick --multi --header "Pick plugins to enable:" "git" "docker" "fzf" || true)"
  for p in $picked; do
    pnix_hook_info "Selected plugin: $p"
  done
  ```
