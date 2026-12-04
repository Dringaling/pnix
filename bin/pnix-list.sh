#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
INSTALLED=0
DETAILS=""
SOURCE_FILTER="available"
LONG=0
NAMES=0
ALL=0
PLAIN=0
NO_INSTALL=0
ASSUME_YES=0
ASSUME_NO=0
ACTION=""
PREVIEW_PICK=""
QUERY=""

need_value() {
  [ "$#" -ge 2 ] || {
    log_err_t msg.list_missing_value "$1"
    exit 1
  }
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    -i | --installed)
      INSTALLED=1
      shift
      ;;
    -d | --details)
      need_value "$@"
      DETAILS="$2"
      shift 2
      ;;
    -s | --source)
      need_value "$@"
      SOURCE_FILTER="$2"
      shift 2
      ;;
    --long)
      LONG=1
      shift
      ;;
    --names)
      NAMES=1
      shift
      ;;
    --plain)
      PLAIN=1
      shift
      ;;
    --no-install)
      NO_INSTALL=1
      shift
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=1
      shift
      ;;
    --assume-no)
      ASSUME_NO=1
      shift
      ;;
    --action)
      need_value "$@"
      ACTION="$2"
      shift 2
      ;;
    --preview-pick)
      need_value "$@"
      PREVIEW_PICK="$2"
      shift 2
      ;;
    -a | --all)
      ALL=1
      shift
      ;;
    --)
      shift
      QUERY="${QUERY:+$QUERY }$*"
      break
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *)
      QUERY="${QUERY:+$QUERY }$1"
      shift
      ;;
  esac
done

[ "$ASSUME_NO" -eq 1 ] && ASSUME_YES=0

if [ -n "$PREVIEW_PICK" ]; then
  idx="${PREVIEW_PICK%% *}"
  case "$idx" in
    '' | *[!0-9]*) exit 1 ;;
  esac
  row="$(sed -n "${idx}p" "${PNIX_LIST_ROWS_FILE:-/dev/null}" 2> /dev/null || true)"
  [ -n "$row" ] || exit 1
  pnix_preview_render profile "$row"
  # shellcheck disable=SC2034
  IFS=$'\t' read -r psrc pname _ _ _ _ <<< "$row"
  case "$psrc" in
    template)
      printf '\n'
      pnix_msg msg.list_template_hint "$pname"
      ;;
    unused)
      printf '\n'
      pnix_msg msg.list_pick_unused_hint "$pname"
      ;;
  esac
  exit 0
fi

case "$SOURCE_FILTER" in
  available | all | enabled | local | cached | template | unused) ;;
  *)
    log_err_t msg.list_bad_source "$SOURCE_FILTER"
    exit 1
    ;;
esac

if [ -n "$ACTION" ]; then
  case "$ACTION" in
    install | remove | remove-unused) ;;
    *)
      log_err_t msg.list_bad_action "$ACTION"
      exit 1
      ;;
  esac
fi

if [ "$INSTALLED" -eq 1 ] && [ -n "$DETAILS" ]; then
  log_err_t msg.list_mode_conflict
  exit 1
fi

# ------------------------------------------------------------------------------
# 5. INSTALLED MODE (backend driver, existing behaviour)
# ------------------------------------------------------------------------------
if [ "$INSTALLED" -eq 1 ]; then
  DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-list.sh"
  if [ ! -x "$DRIVER" ]; then
    log_err_t msg.backend_driver_not_found_or_not "$DRIVER"
    exit 1
  fi
  exec "$DRIVER"
fi

# ------------------------------------------------------------------------------
# 6. AVAILABLE MODE / DETAILS
# ------------------------------------------------------------------------------
if [ -n "$DETAILS" ]; then
  pnix_list_details "$PNIX_DISTRO" "$DETAILS" "$SOURCE_FILTER" "$ALL"
  exit $?
fi

if [ "$NAMES" -eq 0 ] && [ "$PLAIN" -eq 0 ] && [ "$SOURCE_FILTER" != "template" ] && pnix_ui_enabled; then
  PNIX_LIST_ROWS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-list-rows.XXXXXX")"
  export PNIX_LIST_ROWS_FILE
  trap 'rm -f "$PNIX_LIST_ROWS_FILE"' EXIT

  DISPLAY_ROWS=()
  ROW_COUNT=0
  # shellcheck disable=SC2034
  while IFS=$'\t' read -r src name path conf; do
    [ -n "$name" ] || continue
    [ "$src" = "template" ] && continue
    ROW_COUNT=$((ROW_COUNT + 1))
    IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
    tags="$(pnix_list_field "$conf" TAGS || true)"
    deps="$(pnix_list_dep_count "$conf")"
    version="${version//$'\t'/ }"
    desc="${desc//$'\t'/ }"
    tags="${tags//$'\t'/ }"
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$src" "$name" "${desc:--}" "${tags:--}" "${version:--}" "$conf" \
      >> "$PNIX_LIST_ROWS_FILE"
    DISPLAY_ROWS+=("[${src}]"$'\t'"${name}"$'\t'"${version:--}"$'\t'"${deps:-0}"$'\t'"${desc:--}")
  done < <(pnix_list_entries "$PNIX_DISTRO" "$SOURCE_FILTER" "$ALL" "$QUERY")

  if [ "$ROW_COUNT" -eq 0 ]; then
    if [ -n "$QUERY" ]; then
      log_err_t msg.list_no_results "$QUERY"
      exit 1
    fi
    log_info_t msg.list_empty
    exit 0
  fi

  PICKER="$(pnix_search_choose_picker)" || exit 0
  [ -n "$PICKER" ] || exit 0
  DISPLAY="$(printf '%s\n' "${DISPLAY_ROWS[@]}" | pnix_search_pick_rows)"
  SELECTED="$(printf '%s\n' "$DISPLAY" | pnix_ui_flow_select --multi --tool "$PICKER" \
    --instruction "$(pnix_msg msg.list_pick_instruction)" \
    --header "$(pnix_msg msg.list_pick_header)" \
    --preview "${PNIX_ROOT}/bin/pnix-list.sh --preview-pick {}")" || exit 0
  SELECTED_TSV="$(printf '%s\n' "$SELECTED" | pnix_search_map_selected "$PNIX_LIST_ROWS_FILE")"
  [ -n "$SELECTED_TSV" ] || exit 0

  TARGET_NAMES=()
  LOCAL_ARCHIVE_NAMES=()
  UPSTREAM_ONLY_NAMES=()
  declare -A SEEN_TARGET=()
  declare -A ENABLED_MAP=()
  declare -A LOCAL_MAP=()
  # shellcheck disable=SC2034
  while IFS=$'\t' read -r src name _ _ _ _; do
    [ -n "$name" ] || continue
    case "$src" in
      enabled | local | cached)
        if [ -z "${SEEN_TARGET[$name]:-}" ]; then
          SEEN_TARGET["$name"]=1
          TARGET_NAMES+=("$name")
          if pnix_list_local_unit "$name" > /dev/null 2>&1; then
            LOCAL_MAP["$name"]=1
            LOCAL_ARCHIVE_NAMES+=("$name")
          else
            UPSTREAM_ONLY_NAMES+=("$name")
          fi
        fi
        [ "$src" = "enabled" ] && ENABLED_MAP["$name"]=1
        ;;
      unused)
        log_warn_t msg.list_pick_unused_hint "$name"
        ;;
    esac
  done <<< "$SELECTED_TSV"

  [ ${#TARGET_NAMES[@]} -gt 0 ] || exit 0
  if [ "$NO_INSTALL" -eq 1 ]; then
    printf '%s\n' "${TARGET_NAMES[@]}"
    exit 0
  fi
  if [ "$ASSUME_NO" -eq 1 ]; then
    exit 0
  fi

  CHOSEN_ACTION="$ACTION"
  if [ -z "$CHOSEN_ACTION" ]; then
    act_install="$(pnix_msg msg.list_action_install)"
    act_remove="$(pnix_msg msg.list_action_remove)"
    act_remove_unused="$(pnix_msg msg.list_action_remove_unused)"
    act_cancel="$(pnix_msg msg.list_action_cancel)"
    menu_items=("$act_install" "$act_remove")
    if [ ${#LOCAL_ARCHIVE_NAMES[@]} -gt 0 ]; then
      menu_items+=("$act_remove_unused")
    fi
    menu_items+=("$act_cancel")
    choice="$(pnix_ui_flow_action \
      --header "$(pnix_msg msg.list_action_header "${#TARGET_NAMES[@]}")" \
      -- "${menu_items[@]}")" || exit 0
    case "$choice" in
      "$act_install") CHOSEN_ACTION="install" ;;
      "$act_remove") CHOSEN_ACTION="remove" ;;
      "$act_remove_unused") CHOSEN_ACTION="remove-unused" ;;
      *) exit 0 ;;
    esac
  fi

  if [ "$CHOSEN_ACTION" = "install" ]; then
    rc=0
    pnix_search_install_profiles "$ASSUME_YES" "${TARGET_NAMES[@]}" || rc=$?
    exit "$rc"
  fi

  ARCHIVE_LOCAL=0
  if [ "$CHOSEN_ACTION" = "remove-unused" ]; then
    if [ ${#LOCAL_ARCHIVE_NAMES[@]} -gt 0 ]; then
      ARCHIVE_LOCAL=1
    else
      log_info_t msg.list_no_local_to_archive
    fi
  fi

  REMOVE_NAMES=()
  LOCAL_UNENABLED_NAMES=()
  for name in "${TARGET_NAMES[@]}"; do
    if [ -n "${ENABLED_MAP[$name]:-}" ]; then
      REMOVE_NAMES+=("$name")
    elif [ "$ARCHIVE_LOCAL" -eq 1 ] && [ -n "${LOCAL_MAP[$name]:-}" ]; then
      LOCAL_UNENABLED_NAMES+=("$name")
    else
      log_warn_t msg.list_remove_skip_not_enabled "$name"
    fi
  done

  if [ ${#REMOVE_NAMES[@]} -eq 0 ] && [ ${#LOCAL_UNENABLED_NAMES[@]} -eq 0 ]; then
    log_info_t msg.list_remove_nothing
    exit 0
  fi

  if [ "$ARCHIVE_LOCAL" -eq 1 ]; then
    log_warn_t msg.list_archive_only_local_notice
    for name in "${LOCAL_ARCHIVE_NAMES[@]}"; do
      printf '  - %s\n' "$name"
    done
    if [ ${#UPSTREAM_ONLY_NAMES[@]} -gt 0 ]; then
      upstream_csv="$(printf '%s\n' "${UPSTREAM_ONLY_NAMES[@]}" | paste -sd, - | sed 's/,/, /g')"
      log_info_t msg.list_archive_upstream_kept "$upstream_csv"
    fi
    if [ "$ASSUME_YES" -ne 1 ]; then
      pnix_ui_flow_confirm --default no \
        --prompt "$(pnix_msg msg.list_remove_unused_confirm "${#LOCAL_ARCHIVE_NAMES[@]}")" || exit 0
    fi
  else
    if [ "$ASSUME_YES" -ne 1 ]; then
      pnix_ui_flow_confirm --default no \
        --prompt "$(pnix_msg msg.list_remove_confirm "${#REMOVE_NAMES[@]}")" || exit 0
    fi
  fi

  remove_bin="${PNIX_REMOVE_BIN:-${PNIX_ROOT}/bin/pnix-remove.sh}"
  ok=0
  fail=0
  failed=()
  for name in "${REMOVE_NAMES[@]}"; do
    rargs=()
    [ "$ASSUME_YES" -eq 1 ] && rargs+=(-y)
    if [ "$ARCHIVE_LOCAL" -eq 1 ] && [ -n "${LOCAL_MAP[$name]:-}" ]; then
      rargs+=(-u)
    fi
    if PNIX_SKIP_GC=1 "$remove_bin" "${rargs[@]}" "$name"; then
      ok=$((ok + 1))
    else
      fail=$((fail + 1))
      failed+=("$name")
    fi
  done

  if [ "$ARCHIVE_LOCAL" -eq 1 ]; then
    for name in "${LOCAL_UNENABLED_NAMES[@]}"; do
      if unit="$(pnix_list_local_unit "$name")" && pnix_list_archive_local "$unit"; then
        ok=$((ok + 1))
      else
        fail=$((fail + 1))
        failed+=("$name")
      fi
    done
  fi

  if [ "$fail" -eq 0 ]; then
    pnix_ui_flow_done "$(pnix_msg msg.list_remove_summary "$ok" "$fail")"
  else
    pnix_ui_flow_fail "$(pnix_msg msg.list_remove_summary "$ok" "$fail")"
  fi
  for name in "${failed[@]}"; do
    log_err_t msg.list_remove_failed "$name"
  done

  if [ "$ok" -gt 0 ] && [ "${PNIX_SKIP_GC:-0}" != "1" ]; then
    [ "$ARCHIVE_LOCAL" -eq 1 ] && log_info_t msg.list_gc_after_unused_hint
    if [ "$ASSUME_YES" -eq 1 ] \
      || pnix_ui_flow_confirm --default no --prompt "$(pnix_msg msg.list_run_gc_confirm)"; then
      gc_bin="${PNIX_GC_BIN:-${PNIX_ROOT}/bin/pnix-gc.sh}"
      if [ -x "$gc_bin" ]; then
        "$gc_bin" || true
      fi
    fi
  fi

  [ "$fail" -eq 0 ]
  exit $?
fi

if [ "$NAMES" -eq 0 ]; then
  if [ "$LONG" -eq 1 ]; then
    printf "%-24s %-10s %-10s %-6s %-40s %s\n" "NAME" "SOURCE" "VERSION" "DEPS" "DESC" "PATH"
    printf "%-24s %-10s %-10s %-6s %-40s %s\n" "----" "------" "-------" "----" "----" "----"
  else
    printf "%-24s %-10s %-10s %-6s %-40s\n" "NAME" "SOURCE" "VERSION" "DEPS" "DESC"
    printf "%-24s %-10s %-10s %-6s %-40s\n" "----" "------" "-------" "----" "----"
  fi
fi

pnix_list_table "$PNIX_DISTRO" "$SOURCE_FILTER" "$ALL" "$QUERY" "$LONG" "$NAMES"
