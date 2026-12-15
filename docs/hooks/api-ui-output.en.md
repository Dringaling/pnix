<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# UI API Reference: Output, Banners & Spinners

Every function below lives in `utils/hook.sh`.

---

## 1. `pnix_hook_banner`

- **Signature:** `pnix_hook_banner <title> [<subtitle>]`
- **What it does:** Renders a bordered banner with `gum style` (SLS08 theme) on interactive TTYs, or prints `<title>: <subtitle>` in plain mode. No-op when `PNIX_NO_PROMPT=1` or `<title>` is empty.
- **Parameters:**
  | Argument | Default | Required | Description |
  | --- | --- | --- | --- |
  | `<title>` | `""` | Yes | Main banner heading. |
  | `<subtitle>` | `""` | No | Optional second line. |
- **Exit code & stdout:** `0`.
- **Example:**
  ```bash
  pnix_hook_banner "WPS Office Setup" "Configuring MIME overrides"
  ```

---

## 2. `pnix_hook_ok` & `pnix_hook_err`

- **Signature:** `pnix_hook_ok <message>` / `pnix_hook_err <message>`
- **What they do:** Print a styled `OK` or `ERROR` status box via `gum style` (or plain `[OK]`/`[ERROR]` when `PNIX_NO_PROMPT=1` or `PNIX_UI=plain`).
- **Parameters:**
  | Argument | Default | Required | Description |
  | --- | --- | --- | --- |
  | `<message>` | `""` | Yes | Status message text. |
- **Exit code & stdout:** `0`.
- **Example:**
  ```bash
  pnix_hook_ok "MIME overrides applied."
  pnix_hook_err "Failed to update desktop database."
  ```

---

## 3. `pnix_hook_info`, `pnix_hook_warn` & `pnix_hook_error`

- **Signature:** `pnix_hook_info <text...>` / `pnix_hook_warn <text...>` / `pnix_hook_error <text...>`
- **What they do:** Emit `[INFO]`, `[WARN]`, or `[ERROR]` log lines through `utils/msg.sh` (`msg.hook_text`), preserving consistent prefixes and streams (`[WARN]`/`[ERROR]` to stderr).
- **Parameters:**
  | Argument | Default | Required | Description |
  | --- | --- | --- | --- |
  | `<text...>` | `""` | Yes | Message text (usually produced by `pnix_hook_msg`). |
- **Exit code & stdout:** `0`.
- **Example:**
  ```bash
  pnix_hook_info "$(pnix_hook_msg hook.done "Configured %s." "$NAME")"
  pnix_hook_warn "Optional tool not found; skipping."
  ```

---

## 4. `pnix_hook_spin`

- **Signature:** `pnix_hook_spin [--log <path>] [--tail <lines>] [--plain] [--title <text>] [--] <cmd> [args...]`
- **What it does:** Wraps a long-running non-interactive command in `pnix_ui_spin` (`gum spin` + live log tail on TTY, or plain runner otherwise), returning the wrapped command's exit code.
- **CRITICAL RULE:** Hooks should use `sudo` (not internal `elevate`), and must **never** wrap `sudo`/`doas` inside `pnix_hook_spin` — `gum spin` consumes stdin and breaks password prompts! Call `sudo ...` directly.
- **Parameters:**
  | Flag / Arg | Default | Required | Description |
  | --- | --- | --- | --- |
  | `--log <path>` | auto | No | Log file path for captured command output. |
  | `--tail <lines>` | auto | No | Number of lines for live tail (`Ctrl+O`). |
  | `--plain` | off | No | Disable spinner and stream output directly. |
  | `<title>` | `""` | No | First non-flag word (or `--title`) shown next to the spinner. |
  | `<cmd> [args...]` | — | Yes | Command to execute. |
- **Exit code & stdout:** Returns the exit code of `<cmd>` (`1` if `<cmd>` is omitted).
- **Example:**
  ```bash
  pnix_hook_spin "Updating font cache..." -- fc-cache -f
  ```
