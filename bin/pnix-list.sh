#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT (resolve symlinks)
# ------------------------------------------------------------------------------
PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# ------------------------------------------------------------------------------
# 2. LOAD SHARED LIBRARIES
# ------------------------------------------------------------------------------
# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/profile.sh
. "${PNIX_ROOT}/utils/profile.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"

# ------------------------------------------------------------------------------
# 3. DETECT ENVIRONMENT
# ------------------------------------------------------------------------------
pnix_header_show "$@"
pnix_self_update_autocheck "$@"

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
INSTALLED=0
ALL_TOKENS=0
DETAILS=""
SOURCE_FILTER="available"
STATE_FILTER="all"
LONG=0
NAMES=0
ALL=0
PLAIN=0
NO_INSTALL=0
ASSUME_YES=0
ASSUME_NO=0
ACTION=""
PREVIEW_ROW=""
PKG_NAMES=0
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
    --all-tokens)
      INSTALLED=1
      ALL_TOKENS=1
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
    --state)
      need_value "$@"
      STATE_FILTER="$2"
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
    --preview-row | --preview-pick)
      need_value "$@"
      PREVIEW_ROW="$2"
      shift 2
      ;;
    --pkg-names)
      PKG_NAMES=1
      shift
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

pnix_cli_resolve_yes_no ASSUME_YES ASSUME_NO

if [ -n "$PREVIEW_ROW" ]; then
  pnix_list_preview_row "${PREVIEW_ROW%% *}"
  exit $?
fi

pnix_workspace_ensure --best-effort

case "$SOURCE_FILTER" in
  available | all | local | cached | template | unused) ;;
  *)
    log_err_t msg.list_bad_source "$SOURCE_FILTER"
    exit 1
    ;;
esac

case "$STATE_FILTER" in
  all) ;;
  enabled)
    SOURCE_FILTER="enabled"
    ;;
  installed)
    INSTALLED=1
    ;;
  old-token | legacy-token)
    INSTALLED=1
    ALL_TOKENS=1
    ;;
  *)
    log_err_t msg.unknown_option "--state $STATE_FILTER"
    exit 1
    ;;
esac

if [ -n "$ACTION" ]; then
  case "$ACTION" in
    install | update | reinstall | edit | recover | remove | remove-unused | gc-token) ;;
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

if [ -n "$DETAILS" ]; then
  pnix_list_details "$PNIX_DISTRO" "$DETAILS" "$SOURCE_FILTER" "$ALL"
  exit $?
fi

# ------------------------------------------------------------------------------
# 5. UNIFIED ROWS (profiles + installed packages, shared by every mode)
# ------------------------------------------------------------------------------
LIST_MODE="available"
[ "$INSTALLED" -eq 1 ] && LIST_MODE="installed"
[ "$ALL_TOKENS" -eq 1 ] && LIST_MODE="all-tokens"

CUR_TOKEN="$(pnix_token 2> /dev/null || true)"
if [ "$INSTALLED" -eq 1 ] && [ ! -x "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-list.sh" ]; then
  log_err_t msg.backend_driver_not_found_or_not "${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-list.sh"
  exit 1
fi

ROWS_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-list-rows.XXXXXX")"
CAND_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-list-cand.XXXXXX")"
INST_FILE="$(mktemp "${TMPDIR:-/tmp}/pnix-list-inst.XXXXXX")"
trap 'rm -f "$ROWS_FILE" "$CAND_FILE" "$INST_FILE"' EXIT
PNIX_LIST_FOREIGN_COUNT=0
pnix_list_unified_rows "$PNIX_DISTRO" "$SOURCE_FILTER" "$ALL" "$QUERY" "$LIST_MODE" > "$ROWS_FILE"
ROW_COUNT="$(wc -l < "$ROWS_FILE" | tr -d ' ')"

CORE_BIN="$(pnix_core_bin)"
CORE_SOURCE="$SOURCE_FILTER"
CORE_STATE="all"
if [ "$CORE_SOURCE" = "enabled" ]; then
  CORE_SOURCE="available"
  CORE_STATE="enabled"
fi
awk -F'\t' '$2 == "installed" || $2 == "old-token" || $2 == "legacy-token" || $2 ~ /^other-user:/ { print $4 "\t" $2 "\t" $5 "\t" $3 }' "$ROWS_FILE" \
  | awk -F'\t' 'NF && !seen[$1]++' > "$INST_FILE"
if [ "$LIST_MODE" = "installed" ] || [ "$LIST_MODE" = "all-tokens" ]; then
  cut -f4 "$ROWS_FILE" | awk 'NF && !seen[$0]++' > "$CAND_FILE"
  CORE_SOURCE="all"
fi

# ------------------------------------------------------------------------------
# 6. NON-INTERACTIVE OUTPUT (plain table, --names, --pkg-names, pipes)
# ------------------------------------------------------------------------------
if [ "$NAMES" -eq 1 ] || [ "$PKG_NAMES" -eq 1 ] || [ "$PLAIN" -eq 1 ] \
  || [ "$SOURCE_FILTER" = "template" ] || ! pnix_ui_enabled; then
  if [ "$ROW_COUNT" -eq 0 ] && [ -n "$QUERY" ]; then
    log_err_t msg.list_no_results "$QUERY"
    exit 1
  fi
  if [ "$PKG_NAMES" -eq 1 ]; then
    if [ "$ALL_TOKENS" -eq 1 ]; then
      awk -F'\t' '$10 != "-" && !seen[$10]++ { print $10 }' "$ROWS_FILE"
    else
      awk -F'\t' -v tok="$CUR_TOKEN" \
        '$10 != "-" && $5 == tok && $2 !~ /^other-user:/ && !seen[$10]++ { print $10 }' "$ROWS_FILE"
    fi
  elif [ "$NAMES" -eq 1 ]; then
    cut -f4 "$ROWS_FILE"
  elif [ "$LONG" -eq 1 ]; then
    pnix_list_format_table plain 1 < "$ROWS_FILE"
  else
    CORE_ARGS=(
      query
      --distro "$PNIX_DISTRO"
      --scope profile
      --source "$CORE_SOURCE"
      --state "$CORE_STATE"
      --frontend list
      --mode plain
      --format table
      --width "${COLUMNS:-120}"
      --installed-file "$INST_FILE"
    )
    if [ "$LIST_MODE" = "installed" ] || [ "$LIST_MODE" = "all-tokens" ]; then
      CORE_ARGS+=(--candidates-file "$CAND_FILE")
    fi
    [ -n "$QUERY" ] && CORE_ARGS+=(--query "$QUERY")
    "$CORE_BIN" "${CORE_ARGS[@]}"
  fi
  if [ "$LIST_MODE" = "installed" ] && [ "$NAMES" -eq 0 ] && [ "$PKG_NAMES" -eq 0 ] \
    && [ "${PNIX_LIST_FOREIGN_COUNT:-0}" -gt 0 ]; then
    pnix_msg msg.list_other_tokens_note "$PNIX_LIST_FOREIGN_COUNT" >&2
  fi
  if [ "$NAMES" -eq 0 ] && [ "$PKG_NAMES" -eq 0 ]; then
    pnix_workspace_warn_flat_dirs
  fi
  exit 0
fi

pnix_workspace_warn_flat_dirs

# ------------------------------------------------------------------------------
# 7. INTERACTIVE PICKER
# ------------------------------------------------------------------------------
# Templates are only listed statically (--source template), never picked.
awk -F'\t' '$1 != "template"' "$ROWS_FILE" > "${ROWS_FILE}.f" && mv "${ROWS_FILE}.f" "$ROWS_FILE"
ROW_COUNT="$(wc -l < "$ROWS_FILE" | tr -d ' ')"
if [ "$ROW_COUNT" -eq 0 ]; then
  if [ -n "$QUERY" ]; then
    log_err_t msg.list_no_results "$QUERY"
    exit 1
  fi
  if [ "$INSTALLED" -eq 1 ]; then
    log_info_t msg.list_installed_empty
  else
    log_info_t msg.list_empty
  fi
  exit 0
fi

CORE_FZF_ARGS=(
  query
  --distro "$PNIX_DISTRO"
  --scope profile
  --source "$CORE_SOURCE"
  --state "$CORE_STATE"
  --frontend list
  --mode fzf_list
  --format fzf
  --width "$(pnix_ui_fzf_list_width 1)"
  --installed-file "$INST_FILE"
)
if [ "$LIST_MODE" = "installed" ] || [ "$LIST_MODE" = "all-tokens" ]; then
  CORE_FZF_ARGS+=(--candidates-file "$CAND_FILE")
fi
printf -v LIST_RELOAD_CMD '%q ' "$CORE_BIN" "${CORE_FZF_ARGS[@]}"
LIST_RELOAD_CMD="${LIST_RELOAD_CMD}--query {q}"
LIST_PREVIEW_CMD="\"${CORE_BIN}\" preview --distro \"${PNIX_DISTRO}\" --id {1}"

LIST_INITIAL="$("$CORE_BIN" "${CORE_FZF_ARGS[@]}" --query "$QUERY" 2> /dev/null || true)"
SELECTED=""
if ! SELECTED="$(
  printf '%s\n' "$LIST_INITIAL" | pnix_ui_pick --multi \
    --delimiter $'\t' --with-nth '2..' \
    --header-lines 1 \
    --instruction "$(pnix_msg msg.list_pick_instruction)" \
    --reload-cmd "$LIST_RELOAD_CMD" \
    --preview "$LIST_PREVIEW_CMD"
)"; then
  exit 0
fi
[ -n "$SELECTED" ] || exit 0

CONF_NAMES=()
INSTALLED_CONF_NAMES=()
OWN_NAMES=()
RECOVER_NAMES=()
RECOVER_OLD_ENTRIES=()
MIGRATE_ENTRIES=()
MIGRATE_SKIPPED_PKGS=()
OLD_TOKENS=()
OTHER_USER_PKGS=()
LOCAL_ARCHIVE_NAMES=()
UPSTREAM_ONLY_NAMES=()
PRINT_NAMES=()
ALL_CONF_INSTALLED=1
declare -A SEEN_NAME=() SEEN_OTOK=() SEEN_MIGRATE=() SEEN_RECOVER_OLD=() ENABLED_MAP=() INSTALLED_MAP=() LOCAL_MAP=()
# shellcheck disable=SC2034
while IFS=$'\t' read -r sel _; do
  [ -n "$sel" ] || continue
  sel_name="${sel#profile:}"
  sel_name="${sel_name%%:*}"
  row="$(awk -F'\t' -v n="$sel_name" '$4 == n { print; exit }' "$ROWS_FILE")"
  [ -n "$row" ] || continue
  IFS=$'\t' read -r src status _reg name tok _ _ _ conf pkg _ _ <<< "$row"
  case "$status" in
    other-user:*)
      # Cases C & D: read-only reference rows from another user.
      PRINT_NAMES+=("$pkg")
      OTHER_USER_PKGS+=("$pkg")
      continue
      ;;
    old-token | legacy-token)
      # Cases B & E: same user or legacy without .meta, under an older token.
      PRINT_NAMES+=("$pkg")
      if [ "$tok" != "-" ] && [ -z "${SEEN_OTOK[$tok]:-}" ]; then
        SEEN_OTOK[$tok]=1
        OLD_TOKENS+=("$tok")
      fi
      if [ "$tok" != "-" ] && [ -z "${SEEN_RECOVER_OLD["$tok:$name"]:-}" ] \
        && [ "$(pnix_list_snapshot_state "$name" "$tok")" != "valid" ]; then
        SEEN_RECOVER_OLD["$tok:$name"]=1
        RECOVER_OLD_ENTRIES+=("${tok}"$'\t'"${name}")
      fi
      if [ "$tok" != "-" ] && pnix_resolve_conf "$name" > /dev/null 2>&1; then
        if [ -z "${SEEN_MIGRATE[$pkg]:-}" ]; then
          SEEN_MIGRATE[$pkg]=1
          MIGRATE_ENTRIES+=("${tok}"$'\t'"${name}"$'\t'"${pkg}")
        fi
      else
        MIGRATE_SKIPPED_PKGS+=("$pkg")
      fi
      continue
      ;;
  esac
  PRINT_NAMES+=("$name")
  if [ "$src" = "unused" ]; then
    log_warn_t msg.list_pick_unused_hint "$name"
    continue
  fi
  [ -z "${SEEN_NAME[$name]:-}" ] || continue
  SEEN_NAME[$name]=1
  OWN_NAMES+=("$name")
  is_installed=0
  case "$status" in installed | unregistered) is_installed=1 ;; esac
  if [ "$is_installed" -eq 1 ]; then
    INSTALLED_MAP[$name]=1
    [ "$(pnix_list_snapshot_state "$name" "$CUR_TOKEN")" = "valid" ] || RECOVER_NAMES+=("$name")
  fi
  case "$src" in
    enabled | local | cached)
      CONF_NAMES+=("$name")
      if [ "$is_installed" -eq 1 ]; then
        INSTALLED_CONF_NAMES+=("$name")
      else
        ALL_CONF_INSTALLED=0
      fi
      [ "$src" = "enabled" ] && ENABLED_MAP[$name]=1
      if pnix_list_local_unit "$name" > /dev/null 2>&1; then
        LOCAL_MAP[$name]=1
        LOCAL_ARCHIVE_NAMES+=("$name")
      else
        UPSTREAM_ONLY_NAMES+=("$name")
      fi
      ;;
  esac
done <<< "$SELECTED"

if [ "$NO_INSTALL" -eq 1 ]; then
  printf '%s\n' "${PRINT_NAMES[@]}"
  exit 0
fi
[ "$ASSUME_NO" -eq 1 ] && exit 0

if [ "${#OTHER_USER_PKGS[@]}" -gt 0 ]; then
  log_warn_t msg.list_other_user_readonly "${#OTHER_USER_PKGS[@]}"
fi

REMOVE_NAMES=()
for name in "${OWN_NAMES[@]}"; do
  if [ -n "${ENABLED_MAP[$name]:-}" ] || [ -n "${INSTALLED_MAP[$name]:-}" ]; then
    REMOVE_NAMES+=("$name")
  fi
done

HAS_RECOVER=0
[ "${#RECOVER_NAMES[@]}" -gt 0 ] || [ "${#RECOVER_OLD_ENTRIES[@]}" -gt 0 ] && HAS_RECOVER=1
HAS_REINSTALL=0
[ "${#INSTALLED_CONF_NAMES[@]}" -gt 0 ] || [ "${#MIGRATE_ENTRIES[@]}" -gt 0 ] && HAS_REINSTALL=1

if [ "${#CONF_NAMES[@]}" -eq 0 ] && [ "$HAS_RECOVER" -eq 0 ] \
  && [ "${#REMOVE_NAMES[@]}" -eq 0 ] && [ "${#OLD_TOKENS[@]}" -eq 0 ] \
  && [ "${#MIGRATE_ENTRIES[@]}" -eq 0 ] \
  && { [ "$ACTION" != "reinstall" ] || [ "${#MIGRATE_SKIPPED_PKGS[@]}" -eq 0 ]; }; then
  [ "${#OTHER_USER_PKGS[@]}" -gt 0 ] || log_info_t msg.list_action_nothing
  exit 0
fi

CHOSEN_ACTION="$ACTION"
if [ -z "$CHOSEN_ACTION" ]; then
  act_install="$(pnix_msg msg.list_action_install)"
  CONF_ACTION="install"
  if [ "${#CONF_NAMES[@]}" -gt 0 ] && [ "$ALL_CONF_INSTALLED" -eq 1 ]; then
    act_install="$(pnix_msg msg.list_action_update)"
    CONF_ACTION="update"
  fi
  act_reinstall="$(pnix_msg msg.list_action_reinstall)"
  act_edit="$(pnix_msg msg.list_action_edit)"
  act_recover="$(pnix_msg msg.list_action_recover)"
  act_remove="$(pnix_msg msg.list_action_remove)"
  act_remove_unused="$(pnix_msg msg.list_action_remove_unused)"
  act_gc="$(pnix_msg msg.list_installed_action_gc_token "${#OLD_TOKENS[@]}")"
  act_cancel="$(pnix_msg msg.list_action_cancel)"
  menu_items=()
  [ "${#CONF_NAMES[@]}" -gt 0 ] && menu_items+=("$act_install")
  [ "$HAS_REINSTALL" -eq 1 ] && menu_items+=("$act_reinstall")
  [ "${#CONF_NAMES[@]}" -gt 0 ] && menu_items+=("$act_edit")
  [ "$HAS_RECOVER" -eq 1 ] && menu_items+=("$act_recover")
  [ "${#REMOVE_NAMES[@]}" -gt 0 ] && menu_items+=("$act_remove")
  [ "${#LOCAL_ARCHIVE_NAMES[@]}" -gt 0 ] && menu_items+=("$act_remove_unused")
  [ "${#OLD_TOKENS[@]}" -gt 0 ] && menu_items+=("$act_gc")
  menu_items+=("$act_cancel")
  choice="$(pnix_ui_menu \
    --header "$(pnix_msg msg.list_action_header "${#PRINT_NAMES[@]}")" \
    -- "${menu_items[@]}")" || exit 0
  case "$choice" in
    "$act_install") CHOSEN_ACTION="$CONF_ACTION" ;;
    "$act_reinstall") CHOSEN_ACTION="reinstall" ;;
    "$act_edit") CHOSEN_ACTION="edit" ;;
    "$act_recover") CHOSEN_ACTION="recover" ;;
    "$act_remove") CHOSEN_ACTION="remove" ;;
    "$act_remove_unused") CHOSEN_ACTION="remove-unused" ;;
    "$act_gc") CHOSEN_ACTION="gc-token" ;;
    *) exit 0 ;;
  esac
fi

_batch_ok=0
_batch_fail=0
_batch_failed=()

run_batch_step() {
  local label="$1"
  shift
  if "$@"; then
    _batch_ok=$((_batch_ok + 1))
  else
    _batch_fail=$((_batch_fail + 1))
    _batch_failed+=("$label")
  fi
}

print_batch_summary() {
  local summary_key="$1" fail_key="$2" item
  if [ "$_batch_fail" -eq 0 ]; then
    pnix_ui_ok "$(pnix_msg "$summary_key" "$_batch_ok" "$_batch_fail")"
  else
    pnix_ui_err "$(pnix_msg "$summary_key" "$_batch_ok" "$_batch_fail")"
  fi
  for item in "${_batch_failed[@]}"; do
    log_err_t "$fail_key" "$item"
  done
}

_reinstall_migrate_one() {
  local mtok="$1" mname="$2"
  PNIX_TOKEN="$mtok" PNIX_SKIP_GC=1 "$remove_bin" --no-hooks --no-cleanup -y "$mname" \
    && "$install_bin" --force -y "$mname"
}

_remove_one() {
  local name="$1"
  shift
  PNIX_SKIP_GC=1 "$remove_bin" "$@" "$name"
}

_archive_local_one() {
  local name="$1" unit
  unit="$(pnix_list_local_unit "$name")" && pnix_list_archive_local "$unit"
}

require_names() {
  # Usage: require_names <count>; exits 0 with a notice when the set is empty.
  if [ "${1:-0}" -eq 0 ]; then
    log_info_t msg.list_action_nothing
    exit 0
  fi
}

if [ "$CHOSEN_ACTION" = "install" ]; then
  require_names "${#CONF_NAMES[@]}"
  rc=0
  pnix_search_install_profiles "$ASSUME_YES" "${CONF_NAMES[@]}" || rc=$?
  exit "$rc"
fi

if [ "$CHOSEN_ACTION" = "reinstall" ]; then
  for pkg in "${MIGRATE_SKIPPED_PKGS[@]}"; do
    log_warn_t msg.list_reinstall_skip_no_conf "$pkg"
  done
  declare -A MIGRATED_MAP=()
  REINSTALL_NAMES=()
  for entry in "${MIGRATE_ENTRIES[@]}"; do
    IFS=$'\t' read -r _ mname _ <<< "$entry"
    MIGRATED_MAP["$mname"]=1
    REINSTALL_NAMES+=("$mname")
  done
  REMAINING_CONF=()
  for name in "${CONF_NAMES[@]}"; do
    [ -z "${MIGRATED_MAP[$name]:-}" ] && REMAINING_CONF+=("$name")
  done
  REINSTALL_NAMES+=("${REMAINING_CONF[@]}")
  reinstall_total="${#REINSTALL_NAMES[@]}"
  if [ "$reinstall_total" -eq 0 ]; then
    [ "${#MIGRATE_SKIPPED_PKGS[@]}" -gt 0 ] || log_info_t msg.list_action_nothing
    exit 0
  fi
  for name in "${REINSTALL_NAMES[@]}"; do
    conf="$(pnix_resolve_conf "$name" 2> /dev/null || true)"
    [ -n "$conf" ] || continue
    warning="$(pnix_list_field "$conf" WARNING || true)"
    [ -n "$warning" ] && pnix_print_warning "$warning"
  done
  remove_bin="${PNIX_REMOVE_BIN:-${PNIX_ROOT}/bin/pnix-remove.sh}"
  install_bin="${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}"
  iargs=()
  [ "$ASSUME_YES" -eq 1 ] && iargs+=(-y)
  for entry in "${MIGRATE_ENTRIES[@]}"; do
    IFS=$'\t' read -r mtok mname mpkg <<< "$entry"
    run_batch_step "$mpkg" _reinstall_migrate_one "$mtok" "$mname"
  done
  if [ "${#REMAINING_CONF[@]}" -gt 0 ]; then
    if "$install_bin" --force "${iargs[@]}" "${REMAINING_CONF[@]}"; then
      for name in "${REMAINING_CONF[@]}"; do
        _batch_ok=$((_batch_ok + 1))
      done
    else
      for name in "${REMAINING_CONF[@]}"; do
        _batch_fail=$((_batch_fail + 1))
        _batch_failed+=("$name")
      done
    fi
  fi
  print_batch_summary msg.search_install_summary msg.search_install_failed
  [ "$_batch_fail" -eq 0 ]
  exit $?
fi

if [ "$CHOSEN_ACTION" = "update" ]; then
  require_names "${#CONF_NAMES[@]}"
  install_bin="${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}"
  iargs=()
  [ "$ASSUME_YES" -eq 1 ] && iargs+=(-y)
  "$install_bin" -u "${iargs[@]}" "${CONF_NAMES[@]}"
  exit $?
fi

if [ "$CHOSEN_ACTION" = "edit" ]; then
  require_names "${#CONF_NAMES[@]}"
  edit_bin="${PNIX_EDIT_BIN:-${PNIX_ROOT}/bin/pnix-edit.sh}"
  rc=0
  if [ "${#CONF_NAMES[@]}" -eq 1 ]; then
    "$edit_bin" "${CONF_NAMES[0]}" || rc=$?
  else
    for name in "${CONF_NAMES[@]}"; do
      "$edit_bin" --no-install "$name" || rc=1
    done
    if [ "$rc" -eq 0 ] && pnix_is_interactive; then
      if [ "$ASSUME_YES" -eq 1 ] \
        || pnix_ui_confirm --default no \
          --prompt "$(pnix_msg msg.search_install_profiles "${#CONF_NAMES[@]}")"; then
        pnix_search_install_profiles 1 "${CONF_NAMES[@]}" || rc=$?
      fi
    fi
  fi
  exit "$rc"
fi

if [ "$CHOSEN_ACTION" = "recover" ]; then
  recover_total=$((${#RECOVER_NAMES[@]} + ${#RECOVER_OLD_ENTRIES[@]}))
  require_names "$recover_total"
  recover_bin="${PNIX_RECOVER_BIN:-${PNIX_ROOT}/bin/pnix-recover.sh}"
  for name in "${RECOVER_NAMES[@]}"; do
    printf '  - %s\n' "$name"
  done
  for entry in "${RECOVER_OLD_ENTRIES[@]}"; do
    IFS=$'\t' read -r rtok rname <<< "$entry"
    printf '  - %s (token %s)\n' "$rname" "$rtok"
  done
  if [ "$ASSUME_YES" -ne 1 ]; then
    if ! pnix_is_interactive; then
      log_err_t msg.recover_needs_yes
      exit 1
    fi
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.list_recover_confirm "$recover_total")" || exit 0
  fi
  rargs=(-y)
  rc=0
  if [ "${#RECOVER_NAMES[@]}" -gt 0 ]; then
    "$recover_bin" "${rargs[@]}" "${RECOVER_NAMES[@]}" || rc=$?
  fi
  for entry in "${RECOVER_OLD_ENTRIES[@]}"; do
    IFS=$'\t' read -r rtok rname <<< "$entry"
    PNIX_TOKEN="$rtok" "$recover_bin" "${rargs[@]}" "$rname" || rc=$?
  done
  exit "$rc"
fi

if [ "$CHOSEN_ACTION" = "gc-token" ]; then
  require_names "${#OLD_TOKENS[@]}"
  gc_bin="${PNIX_GC_BIN:-${PNIX_ROOT}/bin/pnix-gc.sh}"
  gargs=()
  [ "$ASSUME_YES" -eq 1 ] && gargs+=(-y)
  rc=0
  for ftok in "${OLD_TOKENS[@]}"; do
    "$gc_bin" --token "$ftok" "${gargs[@]}" || rc=$?
  done
  exit "$rc"
fi

# remove / remove-unused
ARCHIVE_LOCAL=0
if [ "$CHOSEN_ACTION" = "remove-unused" ]; then
  if [ "${#LOCAL_ARCHIVE_NAMES[@]}" -gt 0 ]; then
    ARCHIVE_LOCAL=1
  else
    log_info_t msg.list_no_local_to_archive
  fi
fi

LOCAL_UNENABLED_NAMES=()
for name in "${OWN_NAMES[@]}"; do
  if [ -n "${ENABLED_MAP[$name]:-}" ] || [ -n "${INSTALLED_MAP[$name]:-}" ]; then
    continue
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
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.list_remove_unused_confirm "${#LOCAL_ARCHIVE_NAMES[@]}")" || exit 0
  fi
else
  if [ "$ASSUME_YES" -ne 1 ]; then
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.list_remove_confirm "${#REMOVE_NAMES[@]}")" || exit 0
  fi
fi

REMOVE_AUTO_YES="$ASSUME_YES"
if [ "$ASSUME_YES" -ne 1 ] && pnix_is_interactive; then
  log_warn_t msg.list_remove_auto_yes_warn
  if pnix_ui_confirm --default no \
    --prompt "$(pnix_msg msg.list_remove_auto_yes_confirm)"; then
    REMOVE_AUTO_YES=1
  fi
fi

remove_bin="${PNIX_REMOVE_BIN:-${PNIX_ROOT}/bin/pnix-remove.sh}"
for name in "${REMOVE_NAMES[@]}"; do
  rargs=()
  [ "$REMOVE_AUTO_YES" -eq 1 ] && rargs+=(-y)
  if [ "$ARCHIVE_LOCAL" -eq 1 ] && [ -n "${LOCAL_MAP[$name]:-}" ]; then
    rargs+=(-u)
  fi
  run_batch_step "$name" _remove_one "$name" "${rargs[@]}"
done

if [ "$ARCHIVE_LOCAL" -eq 1 ]; then
  for name in "${LOCAL_UNENABLED_NAMES[@]}"; do
    run_batch_step "$name" _archive_local_one "$name"
  done
fi

print_batch_summary msg.list_remove_summary msg.list_remove_failed

if [ "$_batch_ok" -gt 0 ] && [ "${PNIX_SKIP_GC:-0}" != "1" ]; then
  [ "$ARCHIVE_LOCAL" -eq 1 ] && log_info_t msg.list_gc_after_unused_hint
  if [ "$ASSUME_YES" -eq 1 ] \
    || pnix_ui_confirm --default no --prompt "$(pnix_msg msg.list_run_gc_confirm)"; then
    gc_bin="${PNIX_GC_BIN:-${PNIX_ROOT}/bin/pnix-gc.sh}"
    if [ -x "$gc_bin" ]; then
      "$gc_bin" || true
    fi
  fi
fi

[ "$_batch_fail" -eq 0 ]
