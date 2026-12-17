#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/profile-picker.sh - Unified profile/catalog picker gateway (fzf + pnix-core).

if ! declare -F pnix_installed_state_file > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "$(dirname "${BASH_SOURCE[0]}")/list.sh"
fi
if ! declare -F pnix_core_bin > /dev/null 2>&1; then
  # shellcheck source=./bootstrap.sh
  . "$(dirname "${BASH_SOURCE[0]}")/bootstrap.sh"
fi

# Extract clean profile/package name from a pnix-core payload
# (e.g. profile:tmux:abc123 -> tmux, community:librewolf:librewolf -> librewolf).
_pnix_pick_payload_name() {
  local payload="${1:-}"
  case "$payload" in
    profile:* | other:* | community:* | catalog:* | "${PNIX_DISTRO:-void}":*)
      payload="${payload#*:}"
      payload="${payload%%:*}"
      ;;
  esac
  printf '%s\n' "$payload"
}

# Interactive profile/catalog picker backed by pnix-core query + preview + fzf live-reload.
#
# Usage: pnix_pick_profiles [OPTIONS]
#   --frontend <install|remove|edit|recover|recommend|contribute|profile-sync|list|search|flow|select>
#   --scope <profile|<distro>|community|all>
#   --source <available|local|cached|template|unused|all>
#   --state <all|installed|enabled|old-token|legacy-token>
#   --columns <comma-separated columns>
#   --all-tokens
#   --installed-file <path>
#   --candidates-file <path>
#   --sync-state-file <path>
#   --mode <single|multi> | --single | --multi
#   --query <text>
#   --prompt <text>
#   --header <text>
#   --instruction <text>
#   --output <names|payload>
#
# Exit codes:
#   0 - one or more entries selected (printed to stdout)
#   1 - no candidates available (or UI disabled)
#   2 - user cancelled selection (Esc / empty)
pnix_pick_profiles() {
  local source="available" state="all" scope="profile" frontend="" columns="" mode="multi"
  local prompt="" header="" instruction="" query="" output="names"
  local installed_file="" candidates_file="" sync_state_file="" all_tokens=0
  local core_bin q_source eff_cand="" eff_inst="" tmp_inst=""
  local width initial line_count reload_cmd preview_cmd selected
  local -a core_args=() preview_args=() pick_args=()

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
      --all-tokens)
        all_tokens=1
        shift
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
      --instruction)
        instruction="${2:-}"
        shift 2
        ;;
      --query)
        query="${2:-}"
        shift 2
        ;;
      --installed-file)
        installed_file="${2:-}"
        shift 2
        ;;
      --candidates-file)
        candidates_file="${2:-}"
        shift 2
        ;;
      --sync-state-file)
        sync_state_file="${2:-}"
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
    [ -n "$tmp_inst" ] && rm -f "$tmp_inst"
  }

  q_source="$source"
  [ "$scope" = "profiles" ] && scope="profile"

  if [ -n "$candidates_file" ]; then
    [ -f "$candidates_file" ] || return 1
    [ -s "$candidates_file" ] || return 1
    eff_cand="$candidates_file"
    q_source="all"
  fi

  if [ -n "$installed_file" ]; then
    eff_inst="$installed_file"
  else
    tmp_inst="$(mktemp "${TMPDIR:-/tmp}/pnix-pick-inst.XXXXXX")"
    if [ "$all_tokens" -eq 1 ]; then
      pnix_installed_state_file "$tmp_inst" --all-tokens || true
    else
      pnix_installed_state_file "$tmp_inst" || true
    fi
    eff_inst="$tmp_inst"
  fi

  [ -n "$frontend" ] || frontend="list"
  local fe_name="${frontend#pnix-}"

  width="$(pnix_ui_fzf_list_width 1)"
  core_args=(
    query
    --distro "${PNIX_DISTRO:-void}"
    --scope "$scope"
    --source "$q_source"
    --state "$state"
    --format fzf
    --width "$width"
  )
  if [ -n "$columns" ]; then
    core_args+=(--columns "$columns")
  else
    core_args+=(--frontend "$fe_name" --mode fzf_list)
  fi
  [ -n "$eff_cand" ] && core_args+=(--candidates-file "$eff_cand")
  [ -n "$eff_inst" ] && [ -s "$eff_inst" ] && core_args+=(--installed-file "$eff_inst")
  [ -n "$sync_state_file" ] && [ -s "$sync_state_file" ] && core_args+=(--sync-state-file "$sync_state_file")
  [ "$all_tokens" -eq 1 ] && [ "$state" = "installed" ] && core_args+=(--include-other-users)

  if ! initial="$("$core_bin" "${core_args[@]}" --query "$query" 2> /dev/null)"; then
    _pnix_pick_cleanup
    return 1
  fi
  line_count="$(printf '%s\n' "$initial" | awk 'NF { c++ } END { print c + 0 }')"
  if [ "$line_count" -le 1 ]; then
    _pnix_pick_cleanup
    return 1
  fi

  printf -v reload_cmd '%q ' "$core_bin" "${core_args[@]}"
  reload_cmd="${reload_cmd}--query {q}"

  preview_args=(
    preview
    --distro "${PNIX_DISTRO:-void}"
    --frontend "$fe_name"
  )
  [ -n "$eff_inst" ] && [ -s "$eff_inst" ] && preview_args+=(--installed-file "$eff_inst")
  [ -n "$sync_state_file" ] && [ -s "$sync_state_file" ] && preview_args+=(--sync-state-file "$sync_state_file")
  printf -v preview_cmd '%q ' "$core_bin" "${preview_args[@]}"
  preview_cmd="${preview_cmd}--id {1}"

  [ "$mode" = "multi" ] && pick_args+=(--multi)
  [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
  [ -n "$header" ] && pick_args+=(--header "$header")
  [ -n "$instruction" ] && pick_args+=(--instruction "$instruction")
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

  local payloads out_names="" line
  payloads="$(printf '%s\n' "$selected" | cut -f1)"
  _pnix_pick_cleanup

  if [ "$output" = "payload" ]; then
    printf '%s\n' "$payloads"
    return 0
  fi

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
