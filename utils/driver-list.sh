#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared backend-neutral driver logic for *ix-list.sh.

[ -n "${_PNIX_DRIVER_LIST_LOADED:-}" ] && return 0
_PNIX_DRIVER_LIST_LOADED=1

# Print installed "<parent>-rN" stage helper rows (same shape as --tsv).
# Scans manual and automatic packages: a helper can be flagged automatic.
_pnix_list_stage_rows() {
  local helper profile token owner_uid owner_user
  {
    backend_manual_pkg_names
    backend_installed_pkg_names
  } | sort -u | while IFS= read -r helper; do
    [ -n "$helper" ] || continue
    pnix_stage_parent "$helper" > /dev/null 2>&1 || continue
    profile="$(pnix_pkg_meta_get "$helper" PROFILE 2> /dev/null || true)"
    [ -n "$profile" ] || profile="$(pnix_pkg_profile_from_name "$helper" 2> /dev/null || true)"
    token="$(pnix_pkg_token_from_name "$helper" 2> /dev/null || true)"
    owner_uid="$(pnix_pkg_meta_get "$helper" OWNER_UID 2> /dev/null || true)"
    owner_user="$(pnix_pkg_meta_get "$helper" OWNER_USER 2> /dev/null || true)"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$helper" "${profile:--}" "${token:--}" "${owner_uid:--}" "${owner_user:--}" installed
  done
}

pnix_driver_list_main() {
  local profiles_dir
  profiles_dir="$(pnix_local_profiles_dir)"

  local all_tokens=0
  local tsv=0
  local tsv_stages=0
  local arg
  for arg in "$@"; do
    case "$arg" in
      -h | --help)
        show_help "$(basename "$0")"
        exit 0
        ;;
      --all-tokens)
        all_tokens=1
        ;;
      --tsv)
        # Machine-readable rows for pnix-list; always spans every token.
        tsv=1
        all_tokens=1
        ;;
      --tsv-stages)
        # Machine-readable stage helper rows for orphan detection.
        tsv=1
        tsv_stages=1
        all_tokens=1
        ;;
      *)
        log_err_t msg.unknown_option "$arg"
        exit 1
        ;;
    esac
  done

  if [ "$tsv_stages" -eq 1 ]; then
    _pnix_list_stage_rows
    return 0
  fi

  local cur_token=""
  if [ "$all_tokens" -eq 1 ]; then
    cur_token="$(pnix_token 2> /dev/null || true)"
  else
    cur_token="$(pnix_token)" || {
      log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
      exit 1
    }
  fi

  # Index profiles once, then match against the installed database.
  local -A profile_version=() profile_desc=() profile_deps=()
  local conf pkg_name
  if [ -n "$cur_token" ]; then
    while IFS= read -r conf; do
      [ -n "$conf" ] || continue
      [ -e "$conf" ] || continue
      NAME=""
      VERSION=""
      DESC=""
      DEPS=""
      # shellcheck disable=SC1090
      . "$conf" 2> /dev/null || true
      [ -n "${NAME:-}" ] || continue
      pkg_name="$(pnix_pkg_name "$NAME" "$cur_token" 2> /dev/null || true)"
      [ -n "$pkg_name" ] || continue
      profile_version["$pkg_name"]="${VERSION:-1.0}"
      profile_desc["$pkg_name"]="${DESC:-}"
      if [ -n "${DEPS:-}" ]; then
        profile_deps["$pkg_name"]="$(printf '%s\n' "$DEPS" \
          | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
          | wc -w)"
      else
        profile_deps["$pkg_name"]=0
      fi
    done < <(pnix_profile_confs "$profiles_dir")
  fi

  local -A installed=()
  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] && installed["$pkg_name"]=1
  done < <(backend_installed_pkg_names)

  local other_token_count=0
  local -a row_names=() row_profiles=() row_owner_uids=() row_owner_users=() row_owners=()
  local -a row_tokens=() row_status=() row_ver=() row_deps=() row_desc=()
  local max_name_w=20
  [ "$all_tokens" -eq 1 ] && max_name_w=24
  local max_owner_w=12
  local tok owner_uid owner_user owner_label status

  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] || continue
    pnix_stage_parent "$pkg_name" > /dev/null && continue

    if [ "$all_tokens" -eq 1 ]; then
      pnix_pkg_name_matches "$pkg_name" any || continue
      tok="$(pnix_pkg_token_from_name "$pkg_name" 2> /dev/null || printf '?')"
      owner_uid="$(pnix_pkg_meta_get "$pkg_name" OWNER_UID 2> /dev/null || true)"
      owner_user="$(pnix_pkg_meta_get "$pkg_name" OWNER_USER 2> /dev/null || true)"
      if [ -n "$owner_uid" ]; then
        owner_label="${owner_user:-?}(${owner_uid})"
      else
        owner_label="?"
      fi
      if [[ -v installed["$pkg_name"] ]]; then
        status="Active"
      else
        status="Unregistered"
      fi
      row_names+=("$pkg_name")
      row_profiles+=("$(pnix_pkg_meta_get "$pkg_name" PROFILE 2> /dev/null || pnix_pkg_profile_from_name "$pkg_name" 2> /dev/null || true)")
      row_owner_uids+=("$owner_uid")
      row_owner_users+=("$owner_user")
      row_owners+=("$owner_label")
      row_tokens+=("$tok")
      row_status+=("$status")
      row_ver+=("${profile_version[$pkg_name]:-?}")
      row_deps+=("${profile_deps[$pkg_name]:--}")
      row_desc+=("${profile_desc[$pkg_name]:-}")
      [ "${#pkg_name}" -gt "$max_name_w" ] && max_name_w="${#pkg_name}"
      [ "${#owner_label}" -gt "$max_owner_w" ] && max_owner_w="${#owner_label}"
    elif pnix_pkg_name_matches "$pkg_name"; then
      if [[ -v installed["$pkg_name"] ]]; then
        status="Active"
      else
        status="Unregistered"
      fi
      row_names+=("$pkg_name")
      row_status+=("$status")
      row_ver+=("${profile_version[$pkg_name]:-?}")
      row_deps+=("${profile_deps[$pkg_name]:-0}")
      row_desc+=("${profile_desc[$pkg_name]:-}")
      [ "${#pkg_name}" -gt "$max_name_w" ] && max_name_w="${#pkg_name}"
    elif pnix_pkg_name_matches "$pkg_name" any; then
      other_token_count=$((other_token_count + 1))
    fi
  done < <(backend_manual_pkg_names)

  local i tsv_status
  if [ "$tsv" -eq 1 ]; then
    # pkg<TAB>profile<TAB>token<TAB>owner_uid<TAB>owner_user<TAB>status
    for i in "${!row_names[@]}"; do
      if [ "${row_status[$i]}" = "Active" ]; then
        tsv_status="installed"
      else
        tsv_status="unregistered"
      fi
      printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        "${row_names[$i]}" "${row_profiles[$i]:--}" "${row_tokens[$i]:--}" \
        "${row_owner_uids[$i]:--}" "${row_owner_users[$i]:--}" "$tsv_status"
    done
    return 0
  fi

  if [ "$all_tokens" -eq 1 ]; then
    printf "%-${max_name_w}s  %-${max_owner_w}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
      "NAME" "OWNER" "TOKEN" "STATUS" "VERSION" "DEPS" "DESC"
    printf "%-${max_name_w}s  %-${max_owner_w}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
      "----" "-----" "-----" "------" "-------" "----" "----"
    for i in "${!row_names[@]}"; do
      printf "%-${max_name_w}s  %-${max_owner_w}s  %-10s  %-12s  %-10s  %-4s  %s\n" \
        "${row_names[$i]}" "${row_owners[$i]}" "${row_tokens[$i]}" \
        "${row_status[$i]}" "${row_ver[$i]}" "${row_deps[$i]}" "${row_desc[$i]}"
    done
  else
    printf "%-${max_name_w}s  %-12s  %-10s  %-6s  %s\n" "NAME" "STATUS" "VERSION" "DEPS" "DESC"
    printf "%-${max_name_w}s  %-12s  %-10s  %-6s  %s\n" "----" "------" "-------" "----" "----"
    for i in "${!row_names[@]}"; do
      printf "%-${max_name_w}s  %-12s  %-10s  %-6s  %s\n" \
        "${row_names[$i]}" "${row_status[$i]}" "${row_ver[$i]}" "${row_deps[$i]}" "${row_desc[$i]}"
    done
  fi

  if [ "$all_tokens" -eq 0 ] && [ "$other_token_count" -gt 0 ]; then
    pnix_msg msg.list_other_tokens_note "$other_token_count" >&2
  fi
}
