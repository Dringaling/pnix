#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/cart.sh
. "${PNIX_ROOT}/utils/cart.sh"
# shellcheck source=../utils/search.sh
. "${PNIX_ROOT}/utils/search.sh"
# shellcheck source=../utils/actions.sh
. "${PNIX_ROOT}/utils/actions.sh"

pnix_header_show "$@"
pnix_self_update_autocheck "$@"

NO_RECOMMEND=0
LIMIT=5
QUERY=""

need_value() {
  [ "$#" -ge 2 ] || {
    log_err_t msg.unknown_option "$1"
    exit 1
  }
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --cart)
      need_value "$@"
      export PNIX_CART_FILE="$2"
      shift 2
      ;;
    --no-recommend)
      NO_RECOMMEND=1
      shift
      ;;
    --limit)
      need_value "$@"
      LIMIT="$2"
      shift 2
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

pnix_workspace_ensure --best-effort

case "$LIMIT" in
  '' | *[!0-9]* | 0)
    log_err_t msg.flow_bad_limit "$LIMIT"
    exit 1
    ;;
esac

if ! pnix_ui_enabled; then
  log_err_t msg.flow_needs_ui
  exit 1
fi

SESSION_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-flow-XXXXXX")"
cleanup_flow() {
  case "$(basename "$SESSION_DIR")" in
    pnix-flow-*) rm -rf -- "$SESSION_DIR" ;;
  esac
}
trap cleanup_flow EXIT
PNIX_FLOW_CART_FILE="$SESSION_DIR/cart.list"
PNIX_FLOW_DRAFT_FILE="$SESSION_DIR/draft.list"
export PNIX_FLOW_CART_FILE PNIX_FLOW_DRAFT_FILE
pnix_cart_init
pnix_draft_init
if ! pnix_cart_resume; then
  exit 0
fi

pnix_flow_persist() {
  local target="${PNIX_CART_FILE:-}"
  [ -n "$target" ] && [ "$target" != "none" ] || return 0
  if [ -e "$target" ] && [ "${PNIX_FLOW_CART_LOADED:-0}" != "1" ] \
    && [ "${PNIX_FLOW_CART_SAVED:-0}" != "1" ]; then
    log_warn_t msg.flow_cart_exists "$target"
    return 0
  fi
  if [ "${PNIX_FLOW_CART_LOADED:-0}" = "1" ] || [ "${PNIX_FLOW_CART_SAVED:-0}" = "1" ]; then
    export PNIX_CART_OVERWRITE=1
  fi
  if pnix_cart_save "$target"; then
    PNIX_FLOW_CART_SAVED=1
    export PNIX_FLOW_CART_SAVED
    log_info_t msg.flow_cart_saved "$target"
  else
    log_warn_t msg.flow_cart_save_failed "$target"
  fi
}

pnix_flow_pick_from() {
  local prompt="$1"
  shift
  local rows
  rows="$("$@" 2> /dev/null || true)"
  [ -n "$rows" ] || return 1
  printf '%s\n' "$rows" | pnix_ui_pick --prompt "$prompt"
}

pnix_flow_add_rows() {
  local rows="${1:-}" line source name _c3 _c4 _c5 col6 distro="${PNIX_DISTRO:-void}"
  [ -n "$rows" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [[ "$line" != *$'\t'* ]] && [[ "$line" == *:* ]]; then
      case "$line" in
        profile:*) pnix_cart_add "$line" || true ;;
        *) pnix_draft_add "$line" || true ;;
      esac
      continue
    fi
    IFS=$'\t' read -r source name _c3 _c4 _c5 col6 _ <<< "$line"
    [ -n "$name" ] || continue
    source="${source#[}"
    source="${source%]}"
    case "$source" in
      profile) pnix_cart_add "profile:${name}" || true ;;
      community)
        if [ -n "${col6:-}" ] && [ "$col6" != "-" ]; then
          pnix_draft_add "community:${name}:${col6}" || true
        else
          pnix_draft_add "community:${name}" || true
        fi
        ;;
      catalog)
        if [ -n "${col6:-}" ] && [ "$col6" != "-" ]; then
          pnix_draft_add "${col6}:${name}" || true
        else
          pnix_draft_add "${distro}:${name}" || true
        fi
        ;;
      package)
        pnix_draft_add "${distro}:${name}" || true
        ;;
      *)
        pnix_draft_add "${source}:${name}" || true
        ;;
    esac
  done <<< "$rows"
}

pnix_flow_recommend_for() {
  local name="${1:-}" selected
  [ -n "$name" ] || return 0
  selected="$("${PNIX_ROOT}/bin/pnix-recommend.sh" --select --limit "$LIMIT" "$name")" || return 0
  [ -n "$selected" ] || return 0
  pnix_flow_add_rows "$selected"
  pnix_flow_persist
}

pnix_flow_maybe_recommend_for() {
  local name="${1:-}" rows count
  [ -n "$name" ] || return 0
  rows="$("${PNIX_ROOT}/bin/pnix-recommend.sh" --tsv --limit "$LIMIT" "$name" 2> /dev/null || true)"
  [ -n "$rows" ] || return 0
  count="$(printf '%s\n' "$rows" | awk 'NF { c++ } END { print c + 0 }')"
  [ "$count" -gt 0 ] || return 0
  pnix_ui_confirm --default no \
    --prompt "$(pnix_msg msg.flow_recommend_prompt "$count" "$name")" || return 0
  pnix_flow_recommend_for "$name"
}

pnix_flow_draft_packages() {
  PNIX_FLOW_DRAFT_PACKAGES=()
  mapfile -t PNIX_FLOW_DRAFT_PACKAGES < <(pnix_draft_list 2> /dev/null || true)
  if [ ${#PNIX_FLOW_DRAFT_PACKAGES[@]} -eq 0 ]; then
    log_info_t msg.flow_no_packages
    return 1
  fi
}

pnix_flow_after_draft_action() {
  local name="$1" _action="$2" msg_key="$3"
  pnix_cart_add "profile:${name}" || true
  pnix_draft_clear
  pnix_ui_ok "$(pnix_msg "$msg_key" "$name")"
  pnix_flow_persist
  if [ "$NO_RECOMMEND" -eq 0 ]; then
    pnix_flow_maybe_recommend_for "$name"
  fi
}

pnix_flow_create_from_draft() {
  pnix_flow_draft_packages || return 1
  export PNIX_ACTIONS_TAGS=""
  pnix_actions_create 0 1 "${PNIX_FLOW_DRAFT_PACKAGES[@]}" || return $?
  pnix_flow_after_draft_action "$PNIX_ACTIONS_LAST_NAME" create msg.flow_created
}

pnix_flow_update_from_draft() {
  local name choice mode="merge"
  pnix_flow_draft_packages || return 1
  name="$(pnix_actions_pick_profile)" || return 1
  choice="$(pnix_ui_menu --with-desc -- \
    "$(pnix_msg msg.flow_update_merge)"$'\t'"$(pnix_msg msg.flow_update_merge_desc)" \
    "$(pnix_msg msg.flow_update_replace)"$'\t'"$(pnix_msg msg.flow_update_replace_desc)" \
    "$(pnix_msg msg.flow_cancel)"$'\t'"$(pnix_msg msg.flow_cancel_desc)")" || return 1
  [ "$choice" = "$(pnix_msg msg.flow_cancel)" ] && return 0
  [ "$choice" = "$(pnix_msg msg.flow_update_replace)" ] && mode="replace"
  pnix_actions_update_profile "$name" "$mode" 0 1 "${PNIX_FLOW_DRAFT_PACKAGES[@]}" || return $?
  pnix_flow_after_draft_action "$name" update msg.flow_updated
}

pnix_flow_edit() {
  pnix_actions_edit 1 || return 1
  pnix_cart_add "profile:${PNIX_ACTIONS_LAST_NAME}" || true
  pnix_flow_persist
}

pnix_flow_recommend() {
  local name
  name="$(pnix_actions_pick_profile)" || return 1
  pnix_flow_recommend_for "$name"
}

pnix_flow_search() {
  local query="${1:-}" selected choice
  if [ -z "$query" ]; then
    query="$(pnix_ui_ask --prompt "$(pnix_msg msg.flow_query_prompt)")" || return 1
  fi
  [ -n "$query" ] || return 1
  selected="$("${PNIX_ROOT}/bin/pnix-search.sh" --select-tsv "$query")" || return 1
  [ -n "$selected" ] || return 0
  pnix_flow_add_rows "$selected"
  pnix_flow_persist
  if [ "$(pnix_draft_count)" -gt 0 ]; then
    choice="$(pnix_ui_menu --with-desc -- \
      "$(pnix_msg msg.flow_create_now "$(pnix_draft_count)")"$'\t'"$(pnix_msg msg.flow_create_now_desc)" \
      "$(pnix_msg msg.flow_search_more)"$'\t'"$(pnix_msg msg.flow_search_more_desc)" \
      "$(pnix_msg msg.flow_discard_draft)"$'\t'"$(pnix_msg msg.flow_discard_draft_desc)")" || return 0
    case "$choice" in
      "$(pnix_msg msg.flow_create_now "$(pnix_draft_count)")") pnix_flow_create_from_draft || true ;;
      "$(pnix_msg msg.flow_discard_draft)") pnix_draft_clear ;;
    esac
    pnix_flow_persist
  fi
}

pnix_flow_review() {
  local choice name
  while true; do
    printf '%s\n' "$(pnix_msg msg.flow_review_cart)"
    pnix_cart_list 2> /dev/null | awk 'NF { printf "  - %s\n", $0 }' || true
    printf '%s\n' "$(pnix_msg msg.flow_review_draft)"
    pnix_draft_list 2> /dev/null | awk 'NF { printf "  - %s\n", $0 }' || true
    choice="$(pnix_ui_menu --with-desc -- \
      "$(pnix_msg msg.flow_remove_profile)"$'\t'"$(pnix_msg msg.flow_remove_profile_desc)" \
      "$(pnix_msg msg.flow_remove_draft)"$'\t'"$(pnix_msg msg.flow_remove_draft_desc)" \
      "$(pnix_msg msg.flow_back)"$'\t'"$(pnix_msg msg.flow_back_desc)")" || return 0
    case "$choice" in
      "$(pnix_msg msg.flow_remove_profile)")
        name="$(pnix_flow_pick_from "$(pnix_msg msg.flow_pick_profile)" pnix_cart_list)" || continue
        pnix_cart_remove "$name" || true
        pnix_flow_persist
        ;;
      "$(pnix_msg msg.flow_remove_draft)")
        name="$(pnix_flow_pick_from "$(pnix_msg msg.flow_pick_package)" pnix_draft_list)" || continue
        pnix_draft_remove "$name" || true
        ;;
      *) return 0 ;;
    esac
  done
}

pnix_flow_install() {
  local payload name rc=0
  local -a payloads=() names=()
  mapfile -t payloads < <(pnix_cart_list 2> /dev/null || true)
  if [ ${#payloads[@]} -eq 0 ]; then
    log_info_t msg.flow_no_cart
    return 1
  fi
  for payload in "${payloads[@]}"; do
    [ -n "$payload" ] || continue
    names+=("$(pnix_cart_profile_name "$payload")")
  done
  if [ "$(pnix_draft_count)" -gt 0 ]; then
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.flow_draft_remaining "$(pnix_draft_count)")" || return 1
  fi
  pnix_manual_audit_begin
  pnix_search_install_profiles 0 "${names[@]}" || rc=$?
  for name in "${PNIX_SEARCH_INSTALLED[@]:-}"; do
    [ -n "$name" ] && pnix_cart_remove "profile:${name}" || true
  done
  pnix_flow_persist
  pnix_manual_audit_end
  return "$rc"
}

pnix_flow_clear() {
  pnix_ui_confirm --default no --prompt "$(pnix_msg msg.flow_clear_confirm)" || return 0
  pnix_cart_clear
  pnix_draft_clear
  pnix_flow_persist
}

pnix_flow_exit() {
  if [ "$(pnix_draft_count)" -gt 0 ]; then
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.flow_exit_draft "$(pnix_draft_count)")" || return 1
  fi
  if [ "$(pnix_cart_count)" -gt 0 ] \
    && { [ -z "${PNIX_CART_FILE:-}" ] || [ "$PNIX_CART_FILE" = "none" ]; }; then
    pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.flow_exit_cart "$(pnix_cart_count)")" || return 1
  fi
  pnix_flow_persist
  return 0
}

pnix_ui_banner "pnix-flow" "$(pnix_msg msg.flow_banner)"
if [ -n "$QUERY" ]; then
  pnix_flow_search "$QUERY" || true
fi

while true; do
  printf '%s\n' "$(pnix_msg msg.flow_summary "$(pnix_cart_count)" "$(pnix_draft_count)")"
  CHOICE="$(pnix_ui_menu --with-desc -- \
    "$(pnix_msg msg.flow_menu_search)"$'\t'"$(pnix_msg msg.flow_menu_search_desc)" \
    "$(pnix_msg msg.flow_menu_create)"$'\t'"$(pnix_msg msg.flow_menu_create_desc)" \
    "$(pnix_msg msg.flow_menu_update)"$'\t'"$(pnix_msg msg.flow_menu_update_desc)" \
    "$(pnix_msg msg.flow_menu_edit)"$'\t'"$(pnix_msg msg.flow_menu_edit_desc)" \
    "$(pnix_msg msg.flow_menu_recommend)"$'\t'"$(pnix_msg msg.flow_menu_recommend_desc)" \
    "$(pnix_msg msg.flow_menu_review)"$'\t'"$(pnix_msg msg.flow_menu_review_desc)" \
    "$(pnix_msg msg.flow_menu_install)"$'\t'"$(pnix_msg msg.flow_menu_install_desc)" \
    "$(pnix_msg msg.flow_menu_clear)"$'\t'"$(pnix_msg msg.flow_menu_clear_desc)" \
    "$(pnix_msg msg.flow_menu_exit)"$'\t'"$(pnix_msg msg.flow_menu_exit_desc)")" || exit 0
  case "$CHOICE" in
    "$(pnix_msg msg.flow_menu_search)") pnix_flow_search || true ;;
    "$(pnix_msg msg.flow_menu_create)") pnix_flow_create_from_draft || true ;;
    "$(pnix_msg msg.flow_menu_update)") pnix_flow_update_from_draft || true ;;
    "$(pnix_msg msg.flow_menu_edit)") pnix_flow_edit || true ;;
    "$(pnix_msg msg.flow_menu_recommend)") pnix_flow_recommend || true ;;
    "$(pnix_msg msg.flow_menu_review)") pnix_flow_review || true ;;
    "$(pnix_msg msg.flow_menu_install)") pnix_flow_install || true ;;
    "$(pnix_msg msg.flow_menu_clear)") pnix_flow_clear || true ;;
    "$(pnix_msg msg.flow_menu_exit)") pnix_flow_exit && break ;;
    *) break ;;
  esac
done
