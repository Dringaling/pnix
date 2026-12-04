#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/header.sh - Brand header shown once at the start of a pnix command.

# Print the pnix brand header once per pnix session.
# Usage: pnix_header_show [command arguments...]
# Arguments are scanned for machine-readable flags; flags after `--` belong to
# the backend and are ignored. Always returns 0 so a failed render never aborts
# the caller.
pnix_header_show() {
  local mode arg line1 line2 line3 gum
  mode="$(pnix_setting PNIX_HEADER auto)"

  [ "$mode" = "off" ] && return 0
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 0
  [ "${PNIX_HEADER_SHOWN:-0}" = "1" ] && return 0

  if [ "$mode" != "always" ] && [ ! -t 1 ]; then
    return 0
  fi

  for arg in "$@"; do
    [ "$arg" = "--" ] && break
    case "$arg" in
      --names | --plain | --tsv | --select-tsv | --quiet | -q | \
        --preview-pick | --preview-row)
        return 0
        ;;
    esac
  done

  export PNIX_HEADER_SHOWN=1

  # Brand header always stays in English regardless of PNIX_LANG.
  line1="$(PNIX_LANG=en pnix_msg msg.header_title)"
  line2="$(PNIX_LANG=en pnix_msg msg.header_tagline)"
  line3="$(PNIX_LANG=en pnix_msg msg.header_plain)"

  if [ "$(pnix_ui_mode)" != "plain" ] && gum="$(pnix_ui_tool gum)"; then
    if "$gum" style --border rounded --padding '0 2' --margin '1 1' \
      --foreground "$PNIX_GUM_SLS08_7" \
      --border-foreground "$PNIX_GUM_SLS08_4" \
      -- "$line1" "$line2" "$line3"; then
      return 0
    fi
  fi

  printf '%s\n%s\n%s\n\n' "$line1" "$line2" "$line3"
}
