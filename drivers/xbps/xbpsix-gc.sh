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
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    *)
      log_err "Không nhận diện được tùy chọn '$arg'"
      exit 1
      ;;
  esac
done

TOKEN="$(pnix_token)" || {
  log_err "Không tìm thấy token sở hữu trong $(pnix_state_file); chạy 'pnix-init' trước."
  exit 1
}

# Chuyển danh sách active thành mảng để tra cứu nhanh
declare -A ACTIVE_PACKAGES=()
for pkg in $ACTIVE_LIST; do
  ACTIVE_PACKAGES["$pkg"]=1
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  echo " [CHẾ ĐỘ DRY-RUN] Backend ${PNIX_BACKEND}ix-gc: chỉ mô phỏng"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 3. ĐỐI CHIẾU VÀ TÌM METAPACKAGE THỪA
# ------------------------------------------------------------------------------
echo "==> [1/2] Đối chiếu metapackage 'pnix-${TOKEN}-*' với danh sách profile đang kích hoạt..."
TO_REMOVE=()

while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  # Bóc tách tên gói gốc bỏ phần -version_revision
  pkg_name="$(xbps-uhelper getpkgname "$pkg" 2> /dev/null || echo "${pkg%%-[0-9]*}")"

  # Chỉ gói mang đúng token sở hữu mới thuộc pnix; --force chấp nhận token bất kỳ
  if [ "$FORCE" = true ]; then
    pnix_pkg_name_matches "$pkg_name" any || continue
  elif ! pnix_pkg_name_matches "$pkg_name"; then
    case "$pkg_name" in
      pnix-*) log_warn "Bỏ qua '$pkg_name': tên giống của pnix nhưng khác token sở hữu." ;;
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
done < <(xbps-query -m 2> /dev/null || true)

if [ ${#TO_REMOVE[@]} -gt 0 ]; then
  if [ "$DRY_RUN" = true ]; then
    echo "  [DRY-RUN] Sẽ gỡ bỏ ${#TO_REMOVE[@]} metapackage thừa khỏi hệ thống:"
    for pkg in "${TO_REMOVE[@]}"; do
      echo "    - $pkg"
    done
  else
    echo "--> Đang gỡ bỏ ${#TO_REMOVE[@]} metapackage không còn quản lý..."
    elevate xbps-remove -y "${TO_REMOVE[@]}"
    for pkg in "${TO_REMOVE[@]}"; do
      pnix_record_del "$pkg" || log_warn "Cannot drop the build record for $pkg."
    done
  fi
else
  echo "--> Hệ thống đồng bộ, không có metapackage thừa."
fi

# ------------------------------------------------------------------------------
# 4. QUÉT VÀ DỌN THƯ VIỆN MỒ CÔI (ORPHANS) & CACHE
# ------------------------------------------------------------------------------
echo "==> [2/2] Kiểm tra thư viện mồ côi (orphans) và cache gói..."
if [ "$DRY_RUN" = true ]; then
  mapfile -t CURRENT_ORPHANS < <(xbps-query -oO 2> /dev/null || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Danh sách orphan packages hiện tại sẽ bị xóa bởi 'xbps-remove -o':"
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    echo "  [DRY-RUN] Hiện chưa có package mồ côi nào trên hệ thống."
  fi

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Lưu ý: Sau khi ${#TO_REMOVE[@]} metapackage ở bước [1/2] thực sự bị gỡ,"
    echo "            các dependency độc quyền của chúng sẽ xuất hiện thêm trong danh sách orphan này."
  fi
  echo "  [DRY-RUN] Sẽ dọn sạch cache tải về trong /var/cache/xbps (tương đương xbps-remove -O)."
else
  echo "--> Đang dọn thư viện mồ côi và làm sạch cache gói..."
  elevate xbps-remove -yoO
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  echo "==> Backend ${PNIX_BACKEND}ix-gc: mô phỏng hoàn tất."
else
  echo "==> Backend ${PNIX_BACKEND}ix-gc: hoàn tất."
fi
