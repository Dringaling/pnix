#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/preview-fields.sh - One resolver per special preview field.
#
# Keep this file under 200 lines and under 12 special fields. When either
# limit is reached, split each field into utils/preview/fields/<name>.sh and
# add a small loader. See AGENTS.md.

pnix_preview_line_source() {
  local -n c="$1"
  printf '%s: %s\n' "$(pnix_preview_label @source)" "${c[source]}"
}

pnix_preview_line_status() {
  local -n c="$1"
  local ver value rc=0
  [ "${c[context]}" = "package" ] || return 0
  ver="$(pnix_search_installed_version "${c[name]}")" || rc=$?
  case "$rc" in
    0) value="$(pnix_msg msg.search_preview_installed "$ver")" ;;
    2) value="$(pnix_msg msg.search_preview_status_unknown)" ;;
    *) value="$(pnix_msg msg.search_preview_not_installed)" ;;
  esac
  printf '%s: %s\n' "$(pnix_preview_label @status)" "$value"
}

pnix_preview_line_hooks() {
  local -n c="$1"
  local hooks
  [ "${c[context]}" = "profile" ] || return 0
  if pnix_conf_has_hooks "${c[conf]}"; then
    hooks="$(pnix_msg msg.search_preview_hooks_yes)"
  else
    hooks="$(pnix_msg msg.search_preview_hooks_no)"
  fi
  printf '%s: %s\n' "$(pnix_preview_label @hooks)" "$hooks"
}

pnix_preview_line_path() {
  local -n c="$1"
  [ "${c[context]}" = "profile" ] || return 0
  [ -n "${c[conf]}" ] || return 0
  printf '%s: %s\n' "$(pnix_preview_label @path)" "${c[conf]}"
}

pnix_preview_line_deps() {
  local -n c="$1"
  local deps count list deps_info
  if [ "${c[context]}" = "profile" ]; then
    deps="$(pnix_profile_read_deps "${c[conf]}" 2> /dev/null || true)"
    if [ -n "$deps" ]; then
      count="$(printf '%s\n' "$deps" | wc -l | tr -d ' ')"
      list="$(printf '%s\n' "$deps" | paste -sd, - | sed 's/,/, /g')"
    else
      count=0
      list="-"
    fi
    pnix_msg msg.search_preview_deps "$count" "$list"
    return 0
  fi
  if deps_info="$(pnix_search_deps_cached "${c[name]}")"; then
    count="${deps_info%%$'\t'*}"
    list="${deps_info#*$'\t'}"
    if [ "$count" = "?" ]; then
      pnix_msg msg.search_preview_deps_unknown
    else
      pnix_msg msg.search_preview_deps "$count" "$list"
    fi
    return 0
  fi
  pnix_msg msg.search_preview_deps_unknown
}

pnix_preview_line_note() {
  local -n c="$1"
  [ "${c[context]}" = "package" ] || return 0
  [ "${c[extra]}" != "-" ] || return 0
  printf '%s: %s\n' "$(pnix_preview_label @note)" "${c[extra]}"
}
