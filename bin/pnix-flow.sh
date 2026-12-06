#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"
# shellcheck source=../utils/cart.sh
. "${PNIX_ROOT}/utils/cart.sh"

pnix_detect_env
pnix_trap_errors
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
PNIX_FLOW_CART_FILE="$SESSION_DIR/cart.tsv"
PNIX_FLOW_DRAFT_FILE="$SESSION_DIR/draft.tsv"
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

pnix_flow_pick_profile() {
  local rows
  rows="$(pnix_list_entries "$PNIX_DISTRO" available 0 "" | awk -F'\t' '{ print $2 }')"
  [ -n "$rows" ] || return 1
  printf '%s\n' "$rows" | pnix_ui_flow_select --prompt "$(pnix_msg msg.flow_pick_profile)"
}

pnix_flow_pick_cart() {
  local rows
  rows="$(pnix_cart_list 2> /dev/null | cut -f1 || true)"
  [ -n "$rows" ] || return 1
  printf '%s\n' "$rows" | pnix_ui_flow_select --prompt "$(pnix_msg msg.flow_pick_profile)"
}

pnix_flow_pick_draft() {
  local rows
  rows="$(pnix_draft_list 2> /dev/null | cut -f1 || true)"
  [ -n "$rows" ] || return 1
  printf '%s\n' "$rows" | pnix_ui_flow_select --prompt "$(pnix_msg msg.flow_pick_package)"
}

pnix_flow_add_rows() {
  local rows="${1:-}" source name desc tags
  [ -n "$rows" ] || return 0
  while IFS=$'\t' read -r source name desc tags _ _; do
    [ -n "$name" ] || continue
    source="${source#[}"
    source="${source%]}"
    case "$source" in
      profile) pnix_cart_add "$name" search || true ;;
      *) pnix_draft_add "$name" search || true ;;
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
  pnix_ui_flow_confirm --default no \
    --prompt "$(pnix_msg msg.flow_recommend_prompt "$count" "$name")" || return 0
  pnix_flow_recommend_for "$name"
}

pnix_flow_create_from_draft() {
  local packages name desc tags rc=0
  packages="$(pnix_draft_list 2> /dev/null | cut -f1 | paste -sd, - || true)"
  if [ -z "$packages" ]; then
    log_info_t msg.flow_no_packages
    return 1
  fi
  name="$(pnix_ui_ask --prompt "$(pnix_msg msg.flow_create_name)")" || return 1
  [ -n "$name" ] || return 1
  desc="$(pnix_ui_ask --prompt "$(pnix_msg msg.flow_create_desc)" --default "Metapackage dependencies for ${name}")" || return 1
  tags="$(pnix_ui_ask --prompt "$(pnix_msg msg.flow_create_tags)" --default "")" || true
  local -a args=("$name" --packages "$packages" --desc "$desc" --no-install --no-enable)
  [ -n "$tags" ] && args+=(--tags "$tags")
  "${PNIX_ROOT}/bin/pnix-create-profile.sh" "${args[@]}" || rc=$?
  if [ "$rc" -eq 0 ]; then
    pnix_cart_add "$name" create || true
    pnix_draft_clear
    pnix_ui_flow_done "$(pnix_msg msg.flow_created "$name")"
    pnix_flow_persist
    [ "$NO_RECOMMEND" -eq 0 ] && pnix_flow_maybe_recommend_for "$name"
    return 0
  fi
  pnix_ui_flow_fail "$(pnix_msg msg.flow_failed "$name")"
  return "$rc"
}

pnix_flow_update_from_draft() {
  local packages name choice rc=0
  packages="$(pnix_draft_list 2> /dev/null | cut -f1 | paste -sd, - || true)"
  if [ -z "$packages" ]; then
    log_info_t msg.flow_no_packages
    return 1
  fi
  name="$(pnix_flow_pick_profile)" || return 1
  choice="$(pnix_ui_flow_action -- \
    "$(pnix_msg msg.flow_update_merge)" \
    "$(pnix_msg msg.flow_update_replace)" \
    "$(pnix_msg msg.flow_cancel)")" || return 1
  [ "$choice" = "$(pnix_msg msg.flow_cancel)" ] && return 0
  local -a args=("$name" --packages "$packages" --no-install)
  [ "$choice" = "$(pnix_msg msg.flow_update_replace)" ] && args+=(--replace)
  "${PNIX_ROOT}/bin/pnix-update-profile.sh" "${args[@]}" || rc=$?
  if [ "$rc" -eq 0 ]; then
    pnix_cart_add "$name" update || true
    pnix_draft_clear
    pnix_ui_flow_done "$(pnix_msg msg.flow_updated "$name")"
    pnix_flow_persist
    [ "$NO_RECOMMEND" -eq 0 ] && pnix_flow_maybe_recommend_for "$name"
    return 0
  fi
  pnix_ui_flow_fail "$(pnix_msg msg.flow_failed "$name")"
  return "$rc"
}

pnix_flow_edit() {
  local name
  name="$(pnix_flow_pick_profile)" || return 1
  "${PNIX_ROOT}/bin/pnix-edit.sh" --no-install "$name" || return 1
  pnix_cart_add "$name" update || true
  pnix_flow_persist
}

pnix_flow_recommend() {
  local name
  name="$(pnix_flow_pick_profile)" || return 1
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
    choice="$(pnix_ui_flow_action -- \
      "$(pnix_msg msg.flow_create_now "$(pnix_draft_count)")" \
      "$(pnix_msg msg.flow_search_more)" \
      "$(pnix_msg msg.flow_discard_draft)")" || return 0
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
    pnix_cart_list 2> /dev/null | awk -F'\t' '{ printf "  - %s (%s)\n", $1, $2 }' || true
    printf '%s\n' "$(pnix_msg msg.flow_review_draft)"
    pnix_draft_list 2> /dev/null | awk -F'\t' '{ printf "  - %s (%s)\n", $1, $2 }' || true
    choice="$(pnix_ui_flow_action -- \
      "$(pnix_msg msg.flow_remove_profile)" \
      "$(pnix_msg msg.flow_remove_draft)" \
      "$(pnix_msg msg.flow_back)")" || return 0
    case "$choice" in
      "$(pnix_msg msg.flow_remove_profile)")
        name="$(pnix_flow_pick_cart)" || continue
        pnix_cart_remove "$name" || true
        pnix_flow_persist
        ;;
      "$(pnix_msg msg.flow_remove_draft)")
        name="$(pnix_flow_pick_draft)" || continue
        pnix_draft_remove "$name" || true
        ;;
      *) return 0 ;;
    esac
  done
}

pnix_flow_install() {
  local name warning conf ok=0 fail=0 install_bin
  local -a names=() failed=()
  mapfile -t names < <(pnix_cart_list 2> /dev/null | cut -f1 || true)
  if [ ${#names[@]} -eq 0 ]; then
    log_info_t msg.flow_no_cart
    return 1
  fi
  if [ "$(pnix_draft_count)" -gt 0 ]; then
    pnix_ui_flow_confirm --default no \
      --prompt "$(pnix_msg msg.flow_draft_remaining "$(pnix_draft_count)")" || return 1
  fi
  for name in "${names[@]}"; do
    conf="$(pnix_resolve_conf "$name" 2> /dev/null || true)"
    [ -n "$conf" ] || continue
    warning="$(pnix_list_field "$conf" WARNING || true)"
    [ -n "$warning" ] && pnix_print_warning "$warning"
  done
  pnix_ui_flow_confirm --default no \
    --prompt "$(pnix_msg msg.flow_install_confirm "${#names[@]}")" || return 1
  install_bin="${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}"
  for name in "${names[@]}"; do
    if "$install_bin" -y "$name"; then
      pnix_cart_remove "$name" || true
      ok=$((ok + 1))
    else
      fail=$((fail + 1))
      failed+=("$name")
    fi
  done
  pnix_flow_persist
  if [ "$fail" -eq 0 ]; then
    pnix_ui_flow_done "$(pnix_msg msg.flow_install_summary "$ok" "$fail")"
  else
    pnix_ui_flow_fail "$(pnix_msg msg.flow_install_summary "$ok" "$fail")"
  fi
  for name in "${failed[@]}"; do
    log_err_t msg.flow_install_failed "$name"
  done
  [ "$fail" -eq 0 ]
}

pnix_flow_clear() {
  pnix_ui_flow_confirm --default no --prompt "$(pnix_msg msg.flow_clear_confirm)" || return 0
  pnix_cart_clear
  pnix_draft_clear
  pnix_flow_persist
}

pnix_flow_exit() {
  if [ "$(pnix_draft_count)" -gt 0 ]; then
    pnix_ui_flow_confirm --default no \
      --prompt "$(pnix_msg msg.flow_exit_draft "$(pnix_draft_count)")" || return 1
  fi
  if [ "$(pnix_cart_count)" -gt 0 ] \
    && { [ -z "${PNIX_CART_FILE:-}" ] || [ "$PNIX_CART_FILE" = "none" ]; }; then
    pnix_ui_flow_confirm --default no \
      --prompt "$(pnix_msg msg.flow_exit_cart "$(pnix_cart_count)")" || return 1
  fi
  pnix_flow_persist
  return 0
}

pnix_ui_flow_begin "pnix-flow" "$(pnix_msg msg.flow_banner)"
if [ -n "$QUERY" ]; then
  pnix_flow_search "$QUERY" || true
fi

while true; do
  printf '%s\n' "$(pnix_msg msg.flow_summary "$(pnix_cart_count)" "$(pnix_draft_count)")"
  CHOICE="$(pnix_ui_flow_action -- \
    "$(pnix_msg msg.flow_menu_search)" \
    "$(pnix_msg msg.flow_menu_create)" \
    "$(pnix_msg msg.flow_menu_update)" \
    "$(pnix_msg msg.flow_menu_edit)" \
    "$(pnix_msg msg.flow_menu_recommend)" \
    "$(pnix_msg msg.flow_menu_review)" \
    "$(pnix_msg msg.flow_menu_install)" \
    "$(pnix_msg msg.flow_menu_clear)" \
    "$(pnix_msg msg.flow_menu_exit)")" || exit 0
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
