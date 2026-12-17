#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/profile-picker.sh - Unified profile picker shared across frontends.

if ! declare -F pnix_list_entries > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "$(dirname "${BASH_SOURCE[0]}")/list.sh"
fi
if ! declare -F pnix_core_bin > /dev/null 2>&1; then
  # shellcheck source=./bootstrap.sh
  . "$(dirname "${BASH_SOURCE[0]}")/bootstrap.sh"
fi
# shellcheck source=./snapshot.sh
. "$(dirname "${BASH_SOURCE[0]}")/snapshot.sh"

# Print names of currently installed pnix profiles (one per line).
_pnix_pick_installed_names() {
  local installed rows name pkg
  installed="$("$PNIX_ROOT/bin/pnix-list.sh" --installed --pkg-names 2> /dev/null)"
  [ -n "$installed" ] || return 1
  rows="$(pnix_list_entries "$PNIX_DISTRO" all 0 "" \
    | awk -F'\t' '$1 == "enabled" || $1 == "local" || $1 == "cached" { print $2 }')"
  [ -n "$rows" ] || return 1
  while IFS= read -r name; do
    [ -n "$name" ] || continue
    pkg="$(pnix_pkg_name "$name" 2> /dev/null)" || continue
    if printf '%s\n' "$installed" | grep -Fxq "$pkg"; then
      printf '%s\n' "$name"
    fi
  done <<< "$rows"
}

# Print installed pnix rows across A, F, B, E for pnix-remove interactive pick:
#   <name>\t<token>\t<badge>
# Rows with a matching valid snapshot appear first; missing-snapshot rows are
# sorted last so the user clearly distinguishes them before confirming removal.
_pnix_pick_installed_remove_rows() {
  local src status name tok has_snap group badge count=0
  local -a raw_rows=()

  while IFS=$'\t' read -r src status _ name tok _ _ _ _ _ _ _; do
    [ -n "$name" ] && [ -n "$tok" ] && [ "$tok" != "-" ] || continue
    case "$status" in
      installed | old-token | legacy-token) ;;
      *) continue ;;
    esac
    has_snap=0
    if [ "$(pnix_snapshot_status "$name" "$tok")" = "valid" ]; then
      has_snap=1
    fi
    if [ "$has_snap" -eq 1 ]; then
      group=0
      badge="$status"
    else
      group=1
      badge="${status}, no-snapshot"
    fi
    if [ "$src" = "orphan" ]; then
      badge="${badge}, orphan"
    fi
    raw_rows+=("${group}"$'\t'"${name}"$'\t'"${tok}"$'\t'"[${badge}]")
    count=$((count + 1))
  done < <(pnix_list_unified_rows "${PNIX_DISTRO:-}" all 0 "" installed 2> /dev/null || true)

  [ "$count" -gt 0 ] || return 1
  printf '%s\n' "${raw_rows[@]}" \
    | LC_ALL=C sort -t $'\t' -k1,1n -k2,2 -k3,3 \
    | cut -f2-4
}

# Extract clean profile/package name from a pnix-core payload (e.g. profile:tmux -> tmux).
_pnix_pick_payload_name() {
  local payload="${1:-}"
  payload="${payload#profile:}"
  payload="${payload#catalog:}"
  payload="${payload#"${PNIX_DISTRO:-void}":}"
  if [[ "$payload" == community:* ]]; then
    payload="${payload#community:}"
    payload="${payload%%:*}"
  fi
  printf '%s\n' "$payload"
}

# Interactive profile picker with unified pnix-core query + fzf live-reload.
#
# Usage: pnix_pick_profiles [OPTIONS]
#   --source <available|all|local|cached|template|unused>
#   --state <all|installed|enabled|old-token|legacy-token>
#   --scope <profile|<distro>|community|all>
#   --frontend <name>
#   --columns <comma-separated columns>
#   --all-distros [0|1]
#   --mode <single|multi> | --single | --multi
#   --prompt <text>
#   --header <text>
#   --query <text>
#   --candidates-file <file>
#   --output <names|tsv|remove-rows|payload>
#
# Exit codes:
#   0 - one or more profiles selected (printed to stdout)
#   1 - no candidates available (or UI disabled)
#   2 - user cancelled selection (Esc / empty)
pnix_pick_profiles() {
  local source="available" state="all" scope="profile" frontend="" columns="" mode="multi"
  local prompt="" header="" query="" candidates_file="" output="names"
  local core_bin q_source q_state eff_cand="" tmp_cand="" tmp_remove="" tmp_inst=""
  local width initial line_count reload_cmd preview_cmd selected
  local -a core_args=() pick_args=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --source)
        source="${2:-available}"
        shift 2
        ;;
      --state)
        state="${2:-all}"
        shift 2
        ;;
      --scope)
        scope="${2:-profile}"
        shift 2
        ;;
      --frontend)
        frontend="${2:-}"
        shift 2
        ;;
      --columns)
        columns="${2:-}"
        shift 2
        ;;
      --all-distros)
        if [ "$#" -ge 2 ] && { [ "$2" = "0" ] || [ "$2" = "1" ]; }; then
          shift 2
        else
          shift
        fi
        ;;
      --mode)
        mode="${2:-multi}"
        shift 2
        ;;
      --single)
        mode="single"
        shift
        ;;
      --multi)
        mode="multi"
        shift
        ;;
      --prompt)
        prompt="${2:-}"
        shift 2
        ;;
      --header)
        header="${2:-}"
        shift 2
        ;;
      --query)
        query="${2:-}"
        shift 2
        ;;
      --candidates-file)
        candidates_file="${2:-}"
        shift 2
        ;;
      --output)
        output="${2:-names}"
        shift 2
        ;;
      *)
        shift
        ;;
    esac
  done

  pnix_ui_capture_enabled || return 1
  core_bin="$(pnix_core_bin)" || return 1

  _pnix_pick_cleanup() {
    [ -n "$tmp_cand" ] && rm -f "$tmp_cand"
    [ -n "$tmp_remove" ] && rm -f "$tmp_remove"
    [ -n "$tmp_inst" ] && rm -f "$tmp_inst"
  }

  q_source="$source"
  q_state="$state"
  if [ "$q_source" = "installed" ]; then
    q_source="all"
    q_state="installed"
  elif [ "$q_source" = "enabled" ]; then
    q_source="available"
    q_state="enabled"
  fi
  [ "$scope" = "profiles" ] && scope="profile"

  if [ -n "$candidates_file" ]; then
    [ -f "$candidates_file" ] || return 1
    [ -s "$candidates_file" ] || return 1
    eff_cand="$candidates_file"
    q_source="all"
  elif [ "$q_state" = "installed" ]; then
    tmp_cand="$(mktemp "${TMPDIR:-/tmp}/pnix-pick-cand.XXXXXX")"
    if [ "$output" = "remove-rows" ]; then
      tmp_remove="$(mktemp "${TMPDIR:-/tmp}/pnix-pick-rm.XXXXXX")"
      if ! _pnix_pick_installed_remove_rows > "$tmp_remove" || [ ! -s "$tmp_remove" ]; then
        _pnix_pick_cleanup
        return 1
      fi
      cut -f1 "$tmp_remove" | awk 'NF && !seen[$0]++' > "$tmp_cand"
    else
      if ! _pnix_pick_installed_names > "$tmp_cand" || [ ! -s "$tmp_cand" ]; then
        _pnix_pick_cleanup
        return 1
      fi
    fi
    eff_cand="$tmp_cand"
    q_source="all"
  fi

  width="$(pnix_ui_fzf_list_width 1)"
  core_args=(
    query
    --distro "${PNIX_DISTRO:-void}"
    --scope "$scope"
    --source "$q_source"
    --state "$q_state"
    --format fzf
    --width "$width"
  )
  if [ -n "$columns" ]; then
    core_args+=(--columns "$columns")
  else
    if [ -z "$frontend" ]; then
      if [ "$output" = "remove-rows" ]; then
        frontend="remove"
      else
        frontend="list"
      fi
    fi
    core_args+=(--frontend "${frontend#pnix-}" --mode fzf_list)
  fi
  if [ "$scope" = "profile" ]; then
    tmp_inst="$(mktemp "${TMPDIR:-/tmp}/pnix-pick-inst.XXXXXX")"
    pnix_list_unified_rows "${PNIX_DISTRO:-}" all 0 "" installed 2> /dev/null \
      | awk -F'\t' '$2 == "installed" || $2 == "old-token" || $2 == "legacy-token" { print $4 "\t" $2 "\t" $5 "\t" $3 }' \
      | awk -F'\t' 'NF && !seen[$1]++' > "$tmp_inst" || true
  fi
  [ -n "$eff_cand" ] && core_args+=(--candidates-file "$eff_cand")
  [ -n "$tmp_inst" ] && [ -s "$tmp_inst" ] && core_args+=(--installed-file "$tmp_inst")

  initial="$("$core_bin" "${core_args[@]}" --query "$query" 2> /dev/null || true)"
  line_count="$(printf '%s\n' "$initial" | awk 'NF { c++ } END { print c + 0 }')"

  # Fallback for orphan-only installed remove-rows that have no .conf on disk.
  if [ "$line_count" -le 1 ] && [ "$output" = "remove-rows" ] && [ -n "$tmp_remove" ] && [ -s "$tmp_remove" ]; then
    [ "$mode" = "multi" ] && pick_args+=(--multi)
    [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
    [ -n "$header" ] && pick_args+=(--header "$header")
    pick_args+=(
      --delimiter $'\t'
      --with-nth '1,2,3'
      --preview "\"${PNIX_ROOT}/bin/pnix-list.sh\" --details {1} 2> /dev/null || printf 'Profile: %s\nToken:   %s\nStatus:  %s\n' {1} {2} {3}"
    )
    if ! selected="$(pnix_ui_pick "${pick_args[@]}" < "$tmp_remove")"; then
      _pnix_pick_cleanup
      return 2
    fi
    _pnix_pick_cleanup
    [ -n "$selected" ] || return 2
    printf '%s\n' "$selected"
    return 0
  fi

  if [ "$line_count" -le 1 ]; then
    _pnix_pick_cleanup
    return 1
  fi

  printf -v reload_cmd '%q ' "$core_bin" "${core_args[@]}"
  reload_cmd="${reload_cmd}--query {q}"

  preview_cmd="\"${core_bin}\" preview --distro \"${PNIX_DISTRO:-void}\" --id {1}"

  [ "$mode" = "multi" ] && pick_args+=(--multi)
  [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
  [ -n "$header" ] && pick_args+=(--header "$header")
  [ -n "$query" ] && pick_args+=(--query "$query")
  pick_args+=(
    --delimiter $'\t'
    --with-nth '2..'
    --header-lines 1
    --reload-cmd "$reload_cmd"
    --preview "$preview_cmd"
  )

  if ! selected="$(printf '%s\n' "$initial" | pnix_ui_pick "${pick_args[@]}")"; then
    _pnix_pick_cleanup
    return 2
  fi
  [ -n "$selected" ] || {
    _pnix_pick_cleanup
    return 2
  }

  local payloads out_names="" line pname
  payloads="$(printf '%s\n' "$selected" | cut -f1)"

  if [ "$output" = "payload" ]; then
    _pnix_pick_cleanup
    printf '%s\n' "$payloads"
    return 0
  fi

  if [ "$output" = "remove-rows" ] && [ -n "$tmp_remove" ]; then
    local matched=""
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      pname="$(_pnix_pick_payload_name "$line")"
      matched+="$(awk -F'\t' -v n="$pname" '$1 == n { print }' "$tmp_remove")"$'\n'
    done <<< "$payloads"
    _pnix_pick_cleanup
    matched="$(printf '%s' "$matched" | awk 'NF && !seen[$0]++')"
    [ -n "$matched" ] || return 2
    printf '%s\n' "$matched"
    return 0
  fi

  _pnix_pick_cleanup
  out_names="$(
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      _pnix_pick_payload_name "$line"
    done <<< "$payloads" | awk 'NF && !seen[$0]++'
  )"
  [ -n "$out_names" ] || return 2
  printf '%s\n' "$out_names"
  return 0
}
