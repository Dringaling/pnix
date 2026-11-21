#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. ĐỊNH VỊ THƯ MỤC DỰ ÁN & NẠP THƯ VIỆN
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors

# Test hook: record the arguments this driver was invoked with so tests can
# assert on what pnix-gc forwarded (mirrors the xbps-remove mock behavior).
if [ -n "${BATS_TEST_TMPDIR:-}" ]; then
  printf 'xbpsix-gc %s\n' "$*" >> "${BATS_TEST_TMPDIR}/backend-args"
fi

# ------------------------------------------------------------------------------
# 2. XỬ LÝ THAM SỐ ĐẦU VÀO
# ------------------------------------------------------------------------------
ACTIVE_LIST=""
DRY_RUN=false
FORCE=false
ASSUME_YES=false
ASSUME_NO=false

for arg in "$@"; do
  case "$arg" in
    --active-list=*)
      ACTIVE_LIST="${arg#--active-list=}"
      ;;
    -n | --dry-run)
      DRY_RUN=true
      ;;
    -f | --force)
      FORCE=true
      ;;
    -y | --yes | --assume-yes | --no-confirm)
      ASSUME_YES=true
      ;;
    --assume-no)
      ASSUME_NO=true
      ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    *)
      log_err_t msg.unrecognized_option "$arg"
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

# Chuyển danh sách active thành mảng để tra cứu nhanh
declare -A ACTIVE_PACKAGES=()
for pkg in $ACTIVE_LIST; do
  ACTIVE_PACKAGES["$pkg"]=1
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  pnix_msg msg.dry_run_backend_simulation "${PNIX_BACKEND}"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 3. ĐỐI CHIẾU VÀ TÌM METAPACKAGE THỪA
# ------------------------------------------------------------------------------
pnix_msg msg.1_2_comparing_metapackages_pnix_with "${TOKEN}"
TO_REMOVE=()

# One database pass: list manual pkgvers once, strip every version once.
mapfile -t MANUAL_PKGVER < <(xbps-query -m 2> /dev/null || true)
MANUAL_NAMES=()
if [ ${#MANUAL_PKGVER[@]} -gt 0 ]; then
  mapfile -t MANUAL_NAMES < <(xbps-uhelper getpkgname "${MANUAL_PKGVER[@]}" 2> /dev/null || true)
fi

for pkg_name in "${MANUAL_NAMES[@]}"; do
  [ -n "$pkg_name" ] || continue

  # Chỉ gói mang đúng token sở hữu mới thuộc pnix; --force chấp nhận token bất kỳ
  if [ "$FORCE" = true ]; then
    pnix_pkg_name_matches "$pkg_name" any || continue
  elif ! pnix_pkg_name_matches "$pkg_name"; then
    case "$pkg_name" in
      pnix-*) log_warn_t msg.skipping_pnix_like_name_with_a "$pkg_name" ;;
    esac
    continue
  fi

  # Pre-requisite helpers (-rN) belong to the profile they were built for.
  active=0
  if [[ -v ACTIVE_PACKAGES["$pkg_name"] ]]; then
    active=1
  else
    parent="$(pnix_stage_parent "$pkg_name" || true)"
    if [ -n "$parent" ] && [[ -v ACTIVE_PACKAGES["$parent"] ]]; then
      active=1
    fi
  fi
  if [ "$active" -eq 0 ]; then
    TO_REMOVE+=("$pkg_name")
  fi
done

if [ ${#TO_REMOVE[@]} -gt 0 ]; then
  if [ "$DRY_RUN" = true ]; then
    pnix_msg msg.dry_run_would_remove_stale_metapackage_2 "${#TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      echo "    - $pkg"
    done
  else
    pnix_msg msg.removing_unmanaged_metapackage_s "${#TO_REMOVE[@]}"
    pnix_ui_run --title "$(pnix_msg msg.ui_removing_package "${TO_REMOVE[*]}")" -- \
      elevate xbps-remove -y "${TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      pnix_record_del "$pkg" || log_warn_t msg.cannot_drop_the_build_record_for "$pkg"
    done
  fi
else
  pnix_msg msg.system_is_in_sync_no_stale
fi

# ------------------------------------------------------------------------------
# 4. QUÉT VÀ DỌN THƯ VIỆN MỒ CÔI (ORPHANS) & CACHE
# ------------------------------------------------------------------------------
pnix_msg msg.2_2_checking_orphaned_packages_and_2
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(xbps-query -oO 2> /dev/null || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_current_orphan_packages_that
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    pnix_msg msg.dry_run_no_orphaned_packages_currently
  fi

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    pnix_msg msg.dry_run_note_after_the_metapackage "${#TO_REMOVE[@]}"
    echo "            các dependency độc quyền của chúng sẽ xuất hiện thêm trong danh sách orphan này."
  fi
  pnix_msg msg.dry_run_would_clean_the_download
else
  pnix_msg msg.cleaning_orphaned_packages_and_the_package
  pnix_ui_run --title "$(pnix_msg msg.ui_cleaning_orphans)" -- elevate xbps-remove -yoO
fi

# ------------------------------------------------------------------------------
# 5. DỌN WORKSPACE XBPS-SRC (hỏi xác nhận, trừ khi -y/--assume-no được truyền)
# ------------------------------------------------------------------------------
# Returns 0 when the user agrees, 1 otherwise. Precedence:
#   --assume-no (always no) > -y/--yes/--assume-yes/--no-confirm (always yes)
#   > prompt (default no).
# PNIX_NO_PROMPT=1 skips the prompt and answers "no" (safe).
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

SRC_DIR="$(pnix_setting PNIX_SRC_DIR "$HOME/void-packages")"
if [ -x "${SRC_DIR}/xbps-src" ]; then
  if [ "$DRY_RUN" = true ]; then
    pnix_msg msg.3_3_workspace_xbps_src "${SRC_DIR}" "$(du -sh "$SRC_DIR" 2> /dev/null | awk '{print $1}')"
    pnix_msg msg.dry_run_prompt_default_no_clean
    pnix_msg msg.dry_run_prompt_default_no_remove
  else
    do_clean=false
    do_purge=false
    if pnix_gc_confirm "$(pnix_msg msg.ui_gc_clean_src "$SRC_DIR")"; then
      do_clean=true
    fi
    if pnix_gc_confirm "$(pnix_msg msg.ui_gc_purge_src "$SRC_DIR")"; then
      do_purge=true
    fi
    if [ "$do_purge" = true ]; then
      "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" purge --binpkgs || log_warn_t msg.xbps_src_purge_failed
    elif [ "$do_clean" = true ]; then
      "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" clean || log_warn_t msg.xbps_src_clean_failed
    else
      pnix_msg msg.skipping_xbps_src_workspace_cleanup
    fi
  fi
else
  pnix_msg msg.no_xbps_src_at_skipping_workspace "${SRC_DIR}"
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  pnix_msg msg.backend_ix_gc_simulation_complete "${PNIX_BACKEND}"
else
  pnix_msg msg.backend_ix_gc_complete "${PNIX_BACKEND}"
fi
