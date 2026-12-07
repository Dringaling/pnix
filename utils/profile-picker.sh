#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/profile-picker.sh - Unified profile picker shared across frontends.

if ! declare -F pnix_list_entries > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "$(dirname "${BASH_SOURCE[0]}")/list.sh"
fi
if ! declare -F pnix_search_pick_rows > /dev/null 2>&1; then
  # shellcheck source=./search.sh
  . "$(dirname "${BASH_SOURCE[0]}")/search.sh"
fi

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
  local src status name tok snap_dir snap_tok has_snap group badge count=0
  local -a raw_rows=()

  while IFS=$'\t' read -r src status _ name tok _ _ _ _ _ _ _; do
    [ -n "$name" ] && [ -n "$tok" ] && [ "$tok" != "-" ] || continue
    case "$status" in
      installed | old-token | legacy-token) ;;
      *) continue ;;
    esac
    has_snap=0
    snap_dir="$(pnix_snapshot_installed_dir "$name" 2> /dev/null || true)"
    if [ -n "$snap_dir" ] && [ -d "$snap_dir" ] \
      && pnix_snapshot_validate "$snap_dir" > /dev/null 2>&1; then
      snap_tok="$(pnix_snapshot_meta "$snap_dir" TOKEN 2> /dev/null || true)"
      if [ "$snap_tok" = "$tok" ]; then
        has_snap=1
      fi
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

# Interactive profile picker with preview and standardized exit codes.
#
# Usage: pnix_pick_profiles [OPTIONS]
#   --source <available|all|enabled|local|cached|template|unused|installed>
#   --all-distros [0|1]
#   --mode <single|multi> | --single | --multi
#   --prompt <text>
#   --header <text>
#   --query <text>
#   --candidates-file <file>
#   --output <names|tsv>
#
# Exit codes:
#   0 - one or more profiles selected (printed to stdout)
#   1 - no candidates available (or UI disabled)
#   2 - user cancelled selection (Esc / empty)
pnix_pick_profiles() {
  local source="available" mode="multi" prompt="" header="" query=""
  local candidates_file="" output="names" all_distros=0
  local -a pick_args=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --source)
        source="${2:-available}"
        shift 2
        ;;
      --all-distros)
        if [ "$#" -ge 2 ] && { [ "$2" = "0" ] || [ "$2" = "1" ]; }; then
          all_distros="$2"
          shift 2
        else
          all_distros=1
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

  [ "$mode" = "multi" ] && pick_args+=(--multi)

  # Mode 1: explicit candidates file (e.g., pnix-recover).
  if [ -n "$candidates_file" ]; then
    local cands selected
    [ -f "$candidates_file" ] || return 1
    cands="$(awk 'NF' "$candidates_file")"
    [ -n "$cands" ] || return 1
    [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
    [ -n "$header" ] && pick_args+=(--header "$header")
    pick_args+=(--preview "\"${PNIX_ROOT}/bin/pnix-list.sh\" --details {1}")
    if ! selected="$(printf '%s\n' "$cands" | pnix_ui_pick "${pick_args[@]}")"; then
      return 2
    fi
    [ -n "$selected" ] || return 2
    printf '%s\n' "$selected"
    return 0
  fi

  # Mode 2: installed metapackages (e.g., pnix-remove).
  if [ "$source" = "installed" ] && [ "$output" = "remove-rows" ]; then
    local rows selected
    rows="$(_pnix_pick_installed_remove_rows || true)"
    [ -n "$rows" ] || return 1
    [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
    [ -n "$header" ] && pick_args+=(--header "$header")
    pick_args+=(
      --delimiter $'\t'
      --with-nth '1,2,3'
      --preview "\"${PNIX_ROOT}/bin/pnix-list.sh\" --details {1} 2> /dev/null || printf 'Profile: %s\nToken:   %s\nStatus:  %s\n' {1} {2} {3}"
    )
    if ! selected="$(printf '%s\n' "$rows" | pnix_ui_pick "${pick_args[@]}")"; then
      return 2
    fi
    [ -n "$selected" ] || return 2
    printf '%s\n' "$selected"
    return 0
  fi

  if [ "$source" = "installed" ] && [ "$output" = "names" ]; then
    local names selected
    names="$(_pnix_pick_installed_names || true)"
    [ -n "$names" ] || return 1
    [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
    [ -n "$header" ] && pick_args+=(--header "$header")
    pick_args+=(--preview "\"${PNIX_ROOT}/bin/pnix-list.sh\" --details {1}")
    if ! selected="$(printf '%s\n' "$names" | pnix_ui_pick "${pick_args[@]}")"; then
      return 2
    fi
    [ -n "$selected" ] || return 2
    printf '%s\n' "$selected"
    return 0
  fi

  # Mode 3: enabled profiles simple list (e.g., pnix-install).
  if [ "$source" = "enabled" ] && [ "$output" = "names" ] && [ -z "$query" ] && [ "$all_distros" -eq 0 ]; then
    local rows selected
    rows="$(pnix_list_entries "$PNIX_DISTRO" enabled 0 "" \
      | awk -F'\t' '$1 != "template" && $1 != "unused" { print $2 "\t" $1 }')"
    [ -n "$rows" ] || return 1
    [ -n "$prompt" ] && pick_args+=(--prompt "$prompt")
    [ -n "$header" ] && pick_args+=(--header "$header")
    pick_args+=(--delimiter $'\t' --with-nth '1,2' --preview "\"${PNIX_ROOT}/bin/pnix-list.sh\" --details {1}")
    if ! selected="$(printf '%s\n' "$rows" | pnix_ui_pick "${pick_args[@]}")"; then
      return 2
    fi
    [ -n "$selected" ] || return 2
    printf '%s\n' "$selected" | cut -f1
    return 0
  fi

  # Mode 4: rich static-preview picker (pnix-list, available/local/cached pickers).
  local rows_file prev_rows_file picker display selected selected_tsv
  local src name path conf version desc tags deps row_count=0
  local -a display_rows=()

  rows_file="$(mktemp "${TMPDIR:-/tmp}/pnix-list-rows.XXXXXX")"
  prev_rows_file="${PNIX_LIST_ROWS_FILE:-}"
  PNIX_LIST_ROWS_FILE="$rows_file"
  export PNIX_LIST_ROWS_FILE

  # shellcheck disable=SC2034
  while IFS=$'\t' read -r src name path conf; do
    [ -n "$name" ] || continue
    if [ "$source" != "template" ] && [ "$src" = "template" ]; then
      continue
    fi
    if [ "$source" = "available" ] && [ "$src" = "unused" ]; then
      continue
    fi
    row_count=$((row_count + 1))
    IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
    tags="$(pnix_list_field "$conf" TAGS || true)"
    deps="$(pnix_list_dep_count "$conf")"
    version="${version//$'\t'/ }"
    desc="${desc//$'\t'/ }"
    tags="${tags//$'\t'/ }"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$src" "$name" "${desc:--}" "${tags:--}" "${version:--}" "$conf" \
      >> "$rows_file"
    display_rows+=("[${src}]"$'\t'"${name}"$'\t'"${version:--}"$'\t'"${deps:-0}"$'\t'"${desc:--}")
  done < <(pnix_list_entries "$PNIX_DISTRO" "$source" "$all_distros" "$query")

  _pnix_pick_cleanup_rows() {
    rm -f "$1"
    if [ -n "${2:-}" ]; then
      PNIX_LIST_ROWS_FILE="$2"
      export PNIX_LIST_ROWS_FILE
    else
      unset PNIX_LIST_ROWS_FILE
    fi
  }

  if [ "$row_count" -eq 0 ]; then
    _pnix_pick_cleanup_rows "$rows_file" "$prev_rows_file"
    return 1
  fi

  picker="$(pnix_search_choose_picker)" || {
    _pnix_pick_cleanup_rows "$rows_file" "$prev_rows_file"
    return 2
  }
  if [ -z "$picker" ]; then
    _pnix_pick_cleanup_rows "$rows_file" "$prev_rows_file"
    return 2
  fi

  display="$(printf '%s\n' "${display_rows[@]}" | pnix_search_pick_rows)"
  pick_args+=(--tool "$picker")
  [ -n "$prompt" ] && pick_args+=(--instruction "$prompt")
  [ -n "$header" ] && pick_args+=(--header "$header")
  pick_args+=(--preview "${PNIX_ROOT}/bin/pnix-list.sh --preview-pick {}")

  if ! selected="$(printf '%s\n' "$display" | pnix_ui_flow_select "${pick_args[@]}")"; then
    _pnix_pick_cleanup_rows "$rows_file" "$prev_rows_file"
    return 2
  fi

  selected_tsv="$(printf '%s\n' "$selected" | pnix_search_map_selected "$rows_file")"
  _pnix_pick_cleanup_rows "$rows_file" "$prev_rows_file"

  if [ "$output" = "tsv" ]; then
    [ -n "$selected_tsv" ] || return 2
    printf '%s\n' "$selected_tsv"
    return 0
  fi

  local out_names=""
  if [ -n "$selected_tsv" ]; then
    out_names="$(printf '%s\n' "$selected_tsv" | awk -F'\t' '$2 != "" && !seen[$2]++ { print $2 }')"
  elif [ -n "$selected" ]; then
    out_names="$(printf '%s\n' "$selected" | awk -F'\t' '$1 != "" && !seen[$1]++ { print $1 }')"
  fi
  [ -n "$out_names" ] || return 2
  printf '%s\n' "$out_names"
  return 0
}
