#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/gc-common.sh - Shared backend-neutral GC logic across xbps/apt/pacman.
#
# Provides common option parsing, per-package Case C/D ownership guards,
# managed-foreign protection checks, --force/--token filtering, and summaries.

# Parse standard GC driver options and populate shared globals:
#   ACTIVE_LIST, MANAGED_FOREIGN_LIST, DRY_RUN, FORCE, TARGET_TOKEN,
#   ASSUME_YES, ASSUME_NO, BACKEND_FLAGS, TOKEN, CURRENT_UID,
#   ACTIVE_PACKAGES (assoc), MANAGED_FOREIGN_PACKAGES (assoc).
# Usage: pnix_gc_driver_parse_args <driver_basename> "$@"
pnix_gc_driver_parse_args() {
  local driver_name="$1"
  shift

  ACTIVE_LIST=""
  MANAGED_FOREIGN_LIST=""
  DRY_RUN=false
  FORCE=false
  TARGET_TOKEN=""
  ASSUME_YES=false
  ASSUME_NO=false
  # shellcheck disable=SC2034 # consumed by calling backend GC drivers
  BACKEND_FLAGS=()

  while [ "$#" -gt 0 ]; do
    case "$1" in
      --active-list=*)
        ACTIVE_LIST="${1#--active-list=}"
        shift
        ;;
      --managed-foreign-list=*)
        MANAGED_FOREIGN_LIST="${1#--managed-foreign-list=}"
        shift
        ;;
      --token=*)
        TARGET_TOKEN="${1#--token=}"
        shift
        ;;
      --token)
        [ "$#" -ge 2 ] || {
          log_err_t msg.gc_token_needs_value
          exit 1
        }
        TARGET_TOKEN="$2"
        shift 2
        ;;
      -n | --dry-run)
        DRY_RUN=true
        shift
        ;;
      -f | --force)
        FORCE=true
        shift
        ;;
      -y | --yes | --assume-yes | --no-confirm)
        ASSUME_YES=true
        shift
        ;;
      --assume-no)
        ASSUME_NO=true
        shift
        ;;
      -h | --help)
        show_help "$driver_name"
        exit 0
        ;;
      --)
        shift
        # shellcheck disable=SC2034 # consumed by calling backend GC drivers
        BACKEND_FLAGS=("$@")
        break
        ;;
      *)
        log_err_t msg.unrecognized_option "$1"
        exit 1
        ;;
    esac
  done

  if [ "$ASSUME_YES" = true ] && [ "$ASSUME_NO" = true ]; then
    log_warn_t msg.y_yes_assume_yes_no_confirm_2
  fi

  TOKEN="$(pnix_token)" || {
    log_err_t msg.no_ownership_token_in_run_pnix "$(pnix_state_file)"
    exit 1
  }

  if [ -n "$TARGET_TOKEN" ]; then
    if [ "$FORCE" = true ]; then
      log_err_t msg.gc_force_token_conflict
      exit 1
    fi
    if ! pnix_token_is_valid "$TARGET_TOKEN"; then
      log_err_t msg.gc_invalid_token "$TARGET_TOKEN"
      exit 1
    fi
    if [ "$TARGET_TOKEN" = "$TOKEN" ]; then
      log_err_t msg.gc_token_is_current "$TARGET_TOKEN"
      exit 1
    fi
  fi

  CURRENT_UID="$(pnix_current_uid)"

  declare -gA ACTIVE_PACKAGES=()
  local pkg
  for pkg in $ACTIVE_LIST; do
    ACTIVE_PACKAGES["$pkg"]=1
  done

  declare -gA MANAGED_FOREIGN_PACKAGES=()
  for pkg in $MANAGED_FOREIGN_LIST; do
    MANAGED_FOREIGN_PACKAGES["$pkg"]=1
  done
}

# Prompt wrapper respecting --assume-no > -y > PNIX_NO_PROMPT=1 > interactive no.
pnix_gc_confirm() {
  local prompt="$1"
  if [ "$ASSUME_NO" = true ]; then
    return 1
  fi
  if [ "$ASSUME_YES" = true ]; then
    return 0
  fi
  if [ "${PNIX_NO_PROMPT:-0}" = "1" ]; then
    return 1
  fi
  pnix_ui_confirm --default no --prompt "$prompt"
}

# Return 0 when <pkg> or its stage parent is protected by --managed-foreign-list.
pnix_gc_is_managed_foreign() {
  local pkg="${1:-}" parent=""
  [ -n "$pkg" ] || return 1
  if [[ -v MANAGED_FOREIGN_PACKAGES["$pkg"] ]]; then
    return 0
  fi
  parent="$(pnix_stage_parent "$pkg" 2> /dev/null || true)"
  if [ -n "$parent" ] && [[ -v MANAGED_FOREIGN_PACKAGES["$parent"] ]]; then
    return 0
  fi
  return 1
}

# Print grouped summary lines of skipped foreign-token packages.
# Each arg is formatted: "<sort_key>\t<count>\t<ftok>\t<kind>\t<uid>\t<user>\t<created>"
_pnix_gc_print_foreign_summary() {
  local gkey count ftok gkind uid user created
  while IFS=$'\t' read -r gkey count ftok gkind uid user created; do
    [ -n "$gkey" ] || continue
    case "$gkind" in
      same) pnix_msg msg.gc_foreign_same_user_item "$ftok" "$created" "$count" ;;
      other) pnix_msg msg.gc_foreign_other_user_item "${user:-?}" "${uid:-?}" "$ftok" "$count" ;;
      *) pnix_msg msg.gc_foreign_unknown_item "$ftok" "$count" ;;
    esac
  done < <(printf '%s\n' "$@" | LC_ALL=C sort)
}

# Run package classification and stale metapackage cleanup via <remove_cb>.
# Sets PNIX_GC_REMOVED_COUNT to the number of metapackages removed (or previewed).
# Usage: pnix_gc_driver_run <remove_callback> [manual_pkg...]
pnix_gc_driver_run() {
  local remove_cb="$1"
  shift
  local -a manual_pkgs=("$@")
  local pkg ftok owner_uid owner_user created parent active
  local token_total=0 same_cnt=0 same_created="?" legacy_cnt=0
  local -a TARGET_TO_REMOVE=() TO_REMOVE=() SAME_USER_FOREIGN=() summary_lines=()
  local -A F_COUNT=() F_INFO=()
  local foreign_total=0 gkey gkind p_tok p_kind p_uid p_user p_cre

  # shellcheck disable=SC2034 # consumed by backend orphan/cache summary step
  PNIX_GC_REMOVED_COUNT=0

  if [ -n "$TARGET_TOKEN" ]; then
    pnix_msg msg.gc_token_target_header "$TARGET_TOKEN"
    for pkg in "${manual_pkgs[@]}"; do
      [ -n "$pkg" ] || continue
      ftok="$(pnix_pkg_token_from_name "$pkg" 2> /dev/null || true)"
      [ "$ftok" = "$TARGET_TOKEN" ] || continue
      token_total=$((token_total + 1))

      # Filter OWNER_UID per package individually (never sample-based).
      if pnix_pkg_is_other_user "$pkg" "$CURRENT_UID"; then
        log_warn_t msg.gc_token_pkg_other_user_skipped "$pkg" "$TARGET_TOKEN" "$(pnix_pkg_owner_label "$pkg")"
        _pnix_log_other_user_native_hint "$pkg"
        continue
      fi

      if pnix_gc_is_managed_foreign "$pkg"; then
        log_warn_t msg.gc_managed_foreign_skipped "$pkg"
        continue
      fi

      TARGET_TO_REMOVE+=("$pkg")
      owner_uid="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_UID 2> /dev/null || true)"
      if [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
        same_cnt=$((same_cnt + 1))
        if [ "$same_created" = "?" ]; then
          created="$(pnix_pkg_meta_get_with_parent "$pkg" TOKEN_CREATED 2> /dev/null || true)"
          [ -n "$created" ] && same_created="$created"
        fi
      else
        legacy_cnt=$((legacy_cnt + 1))
      fi
    done

    if [ "$token_total" -eq 0 ]; then
      pnix_msg msg.gc_token_target_none "$TARGET_TOKEN"
      return 0
    fi
    if [ ${#TARGET_TO_REMOVE[@]} -eq 0 ]; then
      pnix_msg msg.gc_token_target_mixed_none "$TARGET_TOKEN"
      return 0
    fi

    if [ "$same_cnt" -gt 0 ]; then
      log_info_t msg.gc_token_target_same_user_info "$TARGET_TOKEN" "$same_created"
    fi
    if [ "$legacy_cnt" -gt 0 ]; then
      log_warn_t msg.gc_token_target_unknown_warn "$TARGET_TOKEN"
    fi

    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.gc_token_target_dry_run "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN"
      for pkg in "${TARGET_TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      PNIX_GC_REMOVED_COUNT=${#TARGET_TO_REMOVE[@]}
    else
      for pkg in "${TARGET_TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      if pnix_gc_confirm "$(pnix_msg msg.gc_token_target_confirm "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN")"; then
        pnix_msg msg.gc_token_target_removing "${#TARGET_TO_REMOVE[@]}" "$TARGET_TOKEN"
        "$remove_cb" "${TARGET_TO_REMOVE[@]}"
        for pkg in "${TARGET_TO_REMOVE[@]}"; do
          pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
        done
        PNIX_GC_REMOVED_COUNT=${#TARGET_TO_REMOVE[@]}
      else
        pnix_msg msg.gc_token_target_skipped "$TARGET_TOKEN"
      fi
    fi
    return 0
  fi

  pnix_msg msg.1_2_comparing_metapackages_pnix_with "${TOKEN}"
  for pkg in "${manual_pkgs[@]}"; do
    [ -n "$pkg" ] || continue

    if pnix_pkg_name_matches "$pkg"; then
      # Refuse Case D even when PNIX_TOKEN matches.
      if pnix_pkg_is_other_user "$pkg" "$CURRENT_UID"; then
        log_warn_t msg.gc_current_token_other_user_skipped "$pkg" "$TOKEN" "$(pnix_pkg_owner_label "$pkg")"
        _pnix_log_other_user_native_hint "$pkg"
        continue
      fi

      # Pre-requisite helpers (-rN) stay active while their parent profile is active.
      active=0
      if [[ -v ACTIVE_PACKAGES["$pkg"] ]]; then
        active=1
      else
        parent="$(pnix_stage_parent "$pkg" 2> /dev/null || true)"
        if [ -n "$parent" ] && [[ -v ACTIVE_PACKAGES["$parent"] ]]; then
          active=1
        fi
      fi
      if [ "$active" -eq 0 ]; then
        TO_REMOVE+=("$pkg")
      fi
      continue
    fi

    if pnix_pkg_name_matches "$pkg" any; then
      ftok="$(pnix_pkg_token_from_name "$pkg" 2> /dev/null || true)"
      [ -n "$ftok" ] || continue
      owner_uid="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_UID 2> /dev/null || true)"
      owner_user="$(pnix_pkg_meta_get_with_parent "$pkg" OWNER_USER 2> /dev/null || true)"
      created="$(pnix_pkg_meta_get_with_parent "$pkg" TOKEN_CREATED 2> /dev/null || true)"
      [ -n "$created" ] || created="?"

      if [ "$FORCE" = true ] && [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
        if pnix_gc_is_managed_foreign "$pkg"; then
          log_warn_t msg.gc_managed_foreign_skipped "$pkg"
          continue
        fi
        SAME_USER_FOREIGN+=("$pkg")
        continue
      fi

      if pnix_uid_is_other_user "$owner_uid" "$CURRENT_UID"; then
        gkind="other"
        gkey="${ftok}|other|${owner_uid}"
      elif [ -n "$owner_uid" ] && [ "$owner_uid" = "$CURRENT_UID" ]; then
        gkind="same"
        gkey="${ftok}|same"
      else
        gkind="legacy"
        gkey="${ftok}|legacy"
      fi
      F_COUNT["$gkey"]=$((${F_COUNT[$gkey]:-0} + 1))
      if [ -z "${F_INFO[$gkey]:-}" ]; then
        F_INFO["$gkey"]="${ftok}"$'\t'"${gkind}"$'\t'"${owner_uid:--}"$'\t'"${owner_user:-?}"$'\t'"${created}"
      else
        IFS=$'\t' read -r p_tok p_kind p_uid p_user p_cre <<< "${F_INFO[$gkey]}"
        if [ "$p_cre" = "?" ] && [ "$created" != "?" ]; then
          F_INFO["$gkey"]="${p_tok}"$'\t'"${p_kind}"$'\t'"${p_uid}"$'\t'"${p_user}"$'\t'"${created}"
        fi
      fi
      foreign_total=$((foreign_total + 1))
      continue
    fi

    case "$pkg" in
      pnix-*) log_warn_t msg.skipping_pnix_like_name_with_a "$pkg" ;;
    esac
  done

  for gkey in "${!F_COUNT[@]}"; do
    summary_lines+=("${gkey}"$'\t'"${F_COUNT[$gkey]}"$'\t'"${F_INFO[$gkey]}")
  done

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    if [ "$DRY_RUN" = true ]; then
      pnix_msg msg.dry_run_would_remove_stale_metapackage_2 "${#TO_REMOVE[@]}"
      for pkg in "${TO_REMOVE[@]}"; do
        echo "    - $pkg"
      done
      PNIX_GC_REMOVED_COUNT=$((PNIX_GC_REMOVED_COUNT + ${#TO_REMOVE[@]}))
    else
      pnix_msg msg.removing_unmanaged_metapackage_s "${#TO_REMOVE[@]}"
      "$remove_cb" "${TO_REMOVE[@]}"
      for pkg in "${TO_REMOVE[@]}"; do
        pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
      done
      PNIX_GC_REMOVED_COUNT=$((PNIX_GC_REMOVED_COUNT + ${#TO_REMOVE[@]}))
    fi
  else
    pnix_msg msg.system_is_in_sync_no_stale
  fi

  if [ "$FORCE" = true ]; then
    if [ ${#SAME_USER_FOREIGN[@]} -gt 0 ]; then
      if [ "$DRY_RUN" = true ]; then
        pnix_msg msg.gc_force_same_user_dry_run "${#SAME_USER_FOREIGN[@]}"
        for pkg in "${SAME_USER_FOREIGN[@]}"; do
          echo "    - $pkg"
        done
        PNIX_GC_REMOVED_COUNT=$((PNIX_GC_REMOVED_COUNT + ${#SAME_USER_FOREIGN[@]}))
      else
        log_info_t msg.gc_force_same_user_header "${#SAME_USER_FOREIGN[@]}"
        for pkg in "${SAME_USER_FOREIGN[@]}"; do
          echo "    - $pkg"
        done
        if pnix_gc_confirm "$(pnix_msg msg.gc_force_same_user_confirm "${#SAME_USER_FOREIGN[@]}")"; then
          pnix_msg msg.removing_unmanaged_metapackage_s "${#SAME_USER_FOREIGN[@]}"
          "$remove_cb" "${SAME_USER_FOREIGN[@]}"
          for pkg in "${SAME_USER_FOREIGN[@]}"; do
            pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
          done
          PNIX_GC_REMOVED_COUNT=$((PNIX_GC_REMOVED_COUNT + ${#SAME_USER_FOREIGN[@]}))
        else
          pnix_msg msg.gc_force_same_user_skipped
        fi
      fi
    fi

    if [ "$foreign_total" -gt 0 ]; then
      log_warn_t msg.gc_force_other_user_skipped "$foreign_total"
      _pnix_gc_print_foreign_summary "${summary_lines[@]}"
    fi
  elif [ "$foreign_total" -gt 0 ]; then
    log_warn_t msg.gc_foreign_summary_header "$foreign_total"
    _pnix_gc_print_foreign_summary "${summary_lines[@]}"
    log_info_t msg.gc_foreign_clean_hint
  fi
}
