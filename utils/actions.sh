#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/actions.sh - Shared action menu for pnix-search and pnix-select.

if ! declare -F pnix_profile_read_deps > /dev/null 2>&1; then
  # shellcheck source=./profile.sh
  . "$(dirname "${BASH_SOURCE[0]}")/profile.sh"
fi
if ! declare -F pnix_pick_profiles > /dev/null 2>&1; then
  # shellcheck source=./profile-picker.sh
  . "$(dirname "${BASH_SOURCE[0]}")/profile-picker.sh"
fi
if ! declare -F pnix_pick_tags > /dev/null 2>&1; then
  # shellcheck source=./tag-picker.sh
  . "$(dirname "${BASH_SOURCE[0]}")/tag-picker.sh"
fi

pnix_actions_pick_profile() {
  local picked rc=0
  if picked="$(pnix_pick_profiles --source available --frontend edit --single \
    --prompt "$(pnix_msg msg.actions_pick_profile)")"; then
    printf '%s\n' "$picked"
    return 0
  else
    rc=$?
  fi
  [ "$rc" -eq 1 ] && log_err_t msg.actions_no_profiles
  return 1
}

pnix_actions_package_name() {
  local item="${1:-}" rest
  case "$item" in
    *:*)
      rest="${item#*:}"
      printf '%s\n' "${rest%%:*}"
      ;;
    *)
      printf '%s\n' "$item"
      ;;
  esac
}

pnix_actions_join_packages() {
  local package pkg_name
  local -a packages=()
  for package in "$@"; do
    [ -n "$package" ] || continue
    pkg_name="$(pnix_actions_package_name "$package")"
    [ -n "$pkg_name" ] && packages+=("$pkg_name")
  done
  [ ${#packages[@]} -gt 0 ] || return 1
  printf '%s\n' "$(
    IFS=,
    printf '%s' "${packages[*]}"
  )"
}

pnix_actions_resolve_repos() {
  local item rest pkg repo_id core_bin out idx url
  local -a comm_ids=() comm_pkgs=() comm_repos=() id_args=() urls=()
  local -A seen_url=()
  for item in "$@"; do
    case "$item" in
      community:*)
        rest="${item#community:}"
        pkg="${rest%%:*}"
        repo_id="${rest#*:}"
        [ "$repo_id" = "$rest" ] && repo_id=""
        comm_ids+=("$item")
        comm_pkgs+=("$pkg")
        comm_repos+=("$repo_id")
        id_args+=(--id "$item")
        ;;
    esac
  done
  [ "${#comm_ids[@]}" -gt 0 ] || return 0
  core_bin="$(pnix_core_bin 2> /dev/null || true)"
  if [ -z "$core_bin" ] || [ ! -x "$core_bin" ]; then
    log_err_t msg.actions_community_repo_missing "${comm_pkgs[0]}" "${comm_repos[0]:--}"
    return 1
  fi
  if ! out="$("$core_bin" field --distro "${PNIX_DISTRO:-void}" "${id_args[@]}" repo_url 2> /dev/null)"; then
    log_err_t msg.actions_community_repo_missing "${comm_pkgs[0]}" "${comm_repos[0]:--}"
    return 1
  fi
  local -a out_lines=()
  mapfile -t out_lines <<< "$out"
  for ((idx = 0; idx < ${#comm_ids[@]}; idx++)); do
    url="${out_lines[$idx]:-}"
    if [ -z "$url" ]; then
      log_err_t msg.actions_community_repo_missing "${comm_pkgs[$idx]}" "${comm_repos[$idx]:--}"
      return 1
    fi
    if [ -z "${seen_url[$url]:-}" ]; then
      seen_url["$url"]=1
      urls+=("$url")
    fi
  done
  printf '%s\n' "$(
    IFS=,
    printf '%s' "${urls[*]}"
  )"
}

pnix_actions_create() {
  local assume_yes="${1:-0}" no_install="${2:-0}"
  shift 2 || true
  local name desc tags packages repos=""
  export PNIX_ACTIONS_LAST_NAME=""
  packages="$(pnix_actions_join_packages "$@")" || return 1
  repos="$(pnix_actions_resolve_repos "$@")" || return 1
  name="$(pnix_ui_ask --prompt "$(pnix_msg msg.actions_create_name)")" || return 1
  [ -n "$name" ] || return 1
  export PNIX_ACTIONS_LAST_NAME="$name"
  desc="$(pnix_ui_ask --prompt "$(pnix_msg msg.actions_create_desc)" --default "Metapackage dependencies for ${name}")" || return 1
  if pnix_is_interactive && pnix_ui_enabled && pnix_taxonomy_file > /dev/null 2>&1; then
    tags="$(pnix_pick_tags --current "${PNIX_ACTIONS_TAGS:-}")" || return 1
  else
    tags="$(pnix_ui_ask --prompt "$(pnix_msg msg.actions_create_tags)" --default "")" || true
    if [ -n "${PNIX_ACTIONS_TAGS:-}" ]; then
      tags="${tags:+$tags,}${PNIX_ACTIONS_TAGS}"
    fi
  fi
  local -a args=("$name" --packages "$packages" --desc "$desc" --no-enable)
  [ -n "$repos" ] && args+=(--repos "$repos")
  [ -n "$tags" ] && args+=(--tags "$tags")
  [ "$assume_yes" -eq 1 ] && args+=(--yes)
  [ "$no_install" -eq 1 ] && args+=(--no-install)
  local rc=0
  "${PNIX_ROOT}/bin/pnix-create-profile.sh" "${args[@]}" || rc=$?
  if [ "$rc" -eq 0 ]; then
    pnix_ui_ok "$(pnix_msg msg.actions_created "$name")"
  else
    pnix_ui_err "$(pnix_msg msg.actions_failed "$name")"
  fi
  return "$rc"
}

pnix_actions_update_profile() {
  local name="${1:-}" mode="${2:-merge}" assume_yes="${3:-0}" no_install="${4:-0}"
  shift 4 || true
  [ -n "$name" ] || return 1
  local packages repos="" conf rc=0
  export PNIX_ACTIONS_LAST_NAME="$name"
  packages="$(pnix_actions_join_packages "$@")" || return 1
  repos="$(pnix_actions_resolve_repos "$@")" || return 1
  conf="$(pnix_profile_resolve_writable "$name" 2> /dev/null || true)"
  if [ -n "$conf" ]; then
    printf '%s\n' "$(pnix_msg msg.actions_current_deps "$(pnix_profile_read_deps "$conf" | paste -sd, -)")"
  fi
  printf '%s\n' "$(pnix_msg msg.actions_selected_packages "$(printf '%s' "$packages" | tr ',' ' ')")"
  local -a args=("$name" --packages "$packages")
  [ -n "$repos" ] && args+=(--repos "$repos")
  [ "$mode" = "replace" ] && args+=(--replace)
  [ "$assume_yes" -eq 1 ] && args+=(--yes)
  [ "$no_install" -eq 1 ] && args+=(--no-install)
  "${PNIX_ROOT}/bin/pnix-update-profile.sh" "${args[@]}" || rc=$?
  if [ "$rc" -eq 0 ]; then
    pnix_ui_ok "$(pnix_msg msg.actions_updated "$name")"
  else
    pnix_ui_err "$(pnix_msg msg.actions_failed "$name")"
  fi
  return "$rc"
}

pnix_actions_modify() {
  local mode="${1:-merge}" assume_yes="${2:-0}" no_install="${3:-0}"
  shift 3 || true
  local name
  export PNIX_ACTIONS_LAST_NAME=""
  pnix_actions_join_packages "$@" > /dev/null || return 1
  name="$(pnix_actions_pick_profile)" || return 1
  pnix_actions_update_profile "$name" "$mode" "$assume_yes" "$no_install" "$@"
}

pnix_actions_view() {
  local name="${1:-}"
  [ -n "$name" ] || return 1
  "${PNIX_VIEW_BIN:-${PNIX_ROOT}/bin/pnix-view.sh}" "$name"
}

pnix_actions_edit() {
  local no_install="${1:-0}" name
  export PNIX_ACTIONS_LAST_NAME=""
  name="$(pnix_actions_pick_profile)" || return 1
  [ -n "$name" ] || return 1
  export PNIX_ACTIONS_LAST_NAME="$name"
  local -a args=("$name")
  [ "$no_install" -eq 1 ] && args=(--no-install "$name")
  "${PNIX_ROOT}/bin/pnix-edit.sh" "${args[@]}"
}

pnix_actions_install() {
  local assume_yes="${1:-0}"
  shift || true
  pnix_search_install_profiles "$assume_yes" "$@"
}

pnix_actions_menu() {
  local assume_yes="${1:-0}" no_install="${2:-0}"
  shift 2 || true
  local row source name _c3 _c4 tags col6 choice
  local -a profile_names=() package_names=() package_tags=() profile_rows=() package_rows=()
  for row in "$@"; do
    [ -n "$row" ] || continue
    IFS=$'\t' read -r source name _c3 _c4 tags col6 _ <<< "$row"
    source="${source#[}"
    source="${source%]}"
    case "$source" in
      profile)
        profile_names+=("$name")
        profile_rows+=("$row")
        ;;
      community)
        if [ -n "${col6:-}" ] && [ "$col6" != "-" ]; then
          package_names+=("community:${name}:${col6}")
        else
          package_names+=("community:${name}")
        fi
        package_rows+=("$row")
        [ -n "$tags" ] && [ "$tags" != "-" ] && package_tags+=("$tags")
        ;;
      *)
        package_names+=("$name")
        package_rows+=("$row")
        [ -n "$tags" ] && [ "$tags" != "-" ] && package_tags+=("$tags")
        ;;
    esac
  done
  PNIX_ACTIONS_TAGS="$(printf '%s\n' "${package_tags[@]}" | tr ',' '\n' | sed '/^$/d' | sort -u | paste -sd, -)"

  if [ ${#profile_names[@]} -gt 0 ] && [ ${#package_names[@]} -gt 0 ]; then
    choice="$(pnix_ui_menu --with-desc -- \
      "$(pnix_msg msg.actions_profiles_first)"$'\t'"$(pnix_msg msg.actions_menu_profiles_first_desc)" \
      "$(pnix_msg msg.actions_packages_first)"$'\t'"$(pnix_msg msg.actions_menu_packages_first_desc)" \
      "$(pnix_msg msg.actions_exit)"$'\t'"$(pnix_msg msg.actions_menu_exit_desc)")" || return 1
    case "$choice" in
      "$(pnix_msg msg.actions_profiles_first)") pnix_actions_install "$assume_yes" "${profile_names[@]}" ;;
      "$(pnix_msg msg.actions_packages_first)") pnix_actions_menu "$assume_yes" "$no_install" "${package_rows[@]}" ;;
      *) return 0 ;;
    esac
    return 0
  fi

  if [ ${#profile_names[@]} -gt 0 ]; then
    local -a recover_entries=() menu_args=()
    local cur_uid pkg prof tok uid meta_file rec_key
    local -A want_prof=() seen_rec=()
    for name in "${profile_names[@]}"; do
      want_prof["$name"]=1
    done
    # shellcheck source=list.sh
    . "${PNIX_ROOT}/utils/list.sh"
    cur_uid="$(pnix_current_uid 2> /dev/null || true)"
    while IFS=$'\t' read -r pkg prof tok uid _ _; do
      [ -n "$pkg" ] || continue
      pnix_uid_is_other_user "${uid:--}" "$cur_uid" && continue
      [ -n "$tok" ] && [ "$tok" != "-" ] || tok="$(pnix_pkg_token_from_name "$pkg" 2> /dev/null || true)"
      [ -n "$tok" ] || continue
      if [ -z "$prof" ] || [ "$prof" = "-" ]; then
        prof="$(pnix_pkg_profile_from_name "$pkg" 2> /dev/null || true)"
      fi
      [ -n "$prof" ] && [ -n "${want_prof[$prof]:-}" ] || continue
      meta_file="$(pnix_pkg_meta_file "$pkg" 2> /dev/null || true)"
      if [ "$(pnix_list_snapshot_state "$prof" "$tok")" != "valid" ] \
        || [ -z "$meta_file" ] || [ ! -f "$meta_file" ]; then
        rec_key="${prof}:${tok}"
        if [ -z "${seen_rec[$rec_key]:-}" ]; then
          seen_rec["$rec_key"]=1
          recover_entries+=("${tok}"$'\t'"${prof}")
        fi
      fi
    done < <(pnix_list_installed_tsv 2> /dev/null || true)

    menu_args+=(
      "$(pnix_msg msg.actions_install_profiles)"$'\t'"$(pnix_msg msg.actions_menu_install_profiles_desc)"
    )
    if [ ${#recover_entries[@]} -gt 0 ]; then
      menu_args+=(
        "$(pnix_msg msg.list_action_recover)"$'\t'"$(pnix_msg msg.list_action_recover_desc)"
      )
    fi
    menu_args+=(
      "$(pnix_msg msg.actions_details)"$'\t'"$(pnix_msg msg.actions_menu_details_desc)"
      "$(pnix_msg msg.actions_exit)"$'\t'"$(pnix_msg msg.actions_menu_exit_desc)"
    )
    choice="$(pnix_ui_menu --with-desc -- "${menu_args[@]}")" || return 1
    case "$choice" in
      "$(pnix_msg msg.actions_install_profiles)") pnix_actions_install "$assume_yes" "${profile_names[@]}" ;;
      "$(pnix_msg msg.list_action_recover)")
        local recover_bin="${PNIX_RECOVER_BIN:-${PNIX_ROOT}/bin/pnix-recover.sh}" entry rtok rname rc=0
        local -a rargs=()
        [ "$assume_yes" -eq 1 ] && rargs+=(-y)
        for entry in "${recover_entries[@]}"; do
          IFS=$'\t' read -r rtok rname <<< "$entry"
          PNIX_TOKEN="$rtok" "$recover_bin" "${rargs[@]}" "$rname" || rc=$?
        done
        return "$rc"
        ;;
      "$(pnix_msg msg.actions_details)")
        local core_bin name
        core_bin="$(pnix_core_bin)"
        for name in "${profile_names[@]}"; do
          "$core_bin" preview --distro "${PNIX_DISTRO:-void}" --id "profile:${name}"
        done
        ;;
      *) return 0 ;;
    esac
    return 0
  fi

  [ ${#package_names[@]} -gt 0 ] || return 0
  choice="$(pnix_ui_menu --with-desc -- \
    "$(pnix_msg msg.actions_create)"$'\t'"$(pnix_msg msg.actions_menu_create_desc)" \
    "$(pnix_msg msg.actions_add)"$'\t'"$(pnix_msg msg.actions_menu_add_desc)" \
    "$(pnix_msg msg.actions_replace)"$'\t'"$(pnix_msg msg.actions_menu_replace_desc)" \
    "$(pnix_msg msg.actions_edit)"$'\t'"$(pnix_msg msg.actions_menu_edit_desc)" \
    "$(pnix_msg msg.actions_exit)"$'\t'"$(pnix_msg msg.actions_menu_exit_desc)")" || return 1
  case "$choice" in
    "$(pnix_msg msg.actions_create)") pnix_actions_create "$assume_yes" "$no_install" "${package_names[@]}" ;;
    "$(pnix_msg msg.actions_add)") pnix_actions_modify merge "$assume_yes" "$no_install" "${package_names[@]}" ;;
    "$(pnix_msg msg.actions_replace)") pnix_actions_modify replace "$assume_yes" "$no_install" "${package_names[@]}" ;;
    "$(pnix_msg msg.actions_edit)") pnix_actions_edit ;;
    *) return 0 ;;
  esac
}
