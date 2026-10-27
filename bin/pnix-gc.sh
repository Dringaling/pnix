#!/usr/bin/env bash
set -euo pipefail

# ------------------------------------------------------------------------------
# 1. ĐỊNH VỊ THƯ MỤC DỰ ÁN
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
VOIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
PROFILES_DIR="${VOIX_ROOT}/profiles"
UNUSED_DIR="${VOIX_ROOT}/unused"

mkdir -p "$PROFILES_DIR" "$UNUSED_DIR"

# ------------------------------------------------------------------------------
# 2. HÀM TIỆN ÍCH
# ------------------------------------------------------------------------------
usage() {
  cat << EOF
Sử dụng:
  $(basename "$0") [OPTIONS]

Chức năng:
  Quét dọn symlink hỏng trong profiles/, gỡ bỏ các metapackage voix không còn
  file cấu hình, và dọn sạch các thư viện mồ côi (orphans) cùng bộ nhớ đệm.

Tùy chọn:
  -n, --dry-run     Chế độ chạy thử: chỉ in ra các thay đổi dự kiến mà không xóa gì
  --unused          Dọn sạch toàn bộ các file lưu trữ cũ trong thư mục unused/
  -h, --help        Hiển thị trợ giúp này

Ví dụ:
  $(basename "$0") --dry-run
  $(basename "$0") --dry-run --unused
  $(basename "$0")
EOF
  exit 0
}

elevate() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo > /dev/null 2>&1; then
    sudo "$@"
  elif command -v doas > /dev/null 2>&1; then
    doas "$@"
  else
    echo "Lỗi: Cần quyền root để thao tác với XBPS nhưng không tìm thấy sudo/doas." >&2
    exit 1
  fi
}

CLEAN_UNUSED=false
DRY_RUN=false

# ------------------------------------------------------------------------------
# 3. XỬ LÝ THAM SỐ ĐẦU VÀO
# ------------------------------------------------------------------------------
for arg in "$@"; do
  case "$arg" in
    -n | --dry-run)
      DRY_RUN=true
      ;;
    --unused)
      CLEAN_UNUSED=true
      ;;
    -h | --help)
      usage
      ;;
    *)
      echo "Lỗi: Không nhận diện được tùy chọn '$arg'" >&2
      usage
      ;;
  esac
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  echo " [CHẾ ĐỘ DRY-RUN] Chỉ mô phỏng và kiểm tra, không ghi đè hay xóa hệ thống"
  echo "======================================================================"
fi

# ------------------------------------------------------------------------------
# 4. KIỂM TRA SYMLINK HỎNG TRONG PROFILES/
# ------------------------------------------------------------------------------
echo "==> [1/4] Quét symlink hỏng trong profiles/..."
BROKEN_LINKS=()
shopt -s nullglob
for link in "${PROFILES_DIR}"/*.conf; do
  if [ -L "$link" ] && [ ! -e "$link" ]; then
    BROKEN_LINKS+=("$link")
  fi
done
shopt -u nullglob

if [ ${#BROKEN_LINKS[@]} -gt 0 ]; then
  for blink in "${BROKEN_LINKS[@]}"; do
    if [ "$DRY_RUN" = true ]; then
      echo "  [DRY-RUN] Sẽ xóa symlink gãy: $(basename "$blink") -> $(readlink "$blink" || true)"
    else
      echo "--> Xóa symlink gãy: $(basename "$blink")"
      rm -f "$blink"
    fi
  done
else
  echo "--> Không phát hiện symlink gãy nào."
fi

# ------------------------------------------------------------------------------
# 5. ĐỌC DANH SÁCH PACKAGE HỢP LỆ
# ------------------------------------------------------------------------------
echo "==> [2/4] Lập danh sách package hợp lệ từ profiles/..."
declare -A ACTIVE_PACKAGES=()
shopt -s nullglob
profile_files=("${PROFILES_DIR}"/*.conf)
shopt -u nullglob

for conf in "${profile_files[@]}"; do
  # Bỏ qua nếu file là symlink gãy
  [ ! -e "$conf" ] && continue

  NAME=""
  # shellcheck source=/dev/null
  . "$conf"
  if [ -n "${NAME:-}" ]; then
    ACTIVE_PACKAGES["$NAME"]=1
  fi
done

set +u
TOTAL_PROFILES=${#ACTIVE_PACKAGES[@]}
set -u
echo "--> Tìm thấy ${TOTAL_PROFILES} profile đang kích hoạt hợp lệ."

# ------------------------------------------------------------------------------
# 6. ĐỐI CHIẾU VÀ TÌM METAPACKAGE THỪA
# ------------------------------------------------------------------------------
echo "==> [3/4] Đối chiếu với các metapackage đã cài đặt trên hệ thống..."
TO_REMOVE=()

while IFS= read -r pkg; do
  [ -z "$pkg" ] && continue

  # Bóc tách tên gói gốc bỏ phần -version_revision (ví dụ: meta-sys-utilities-1.0_1 -> meta-sys-utilities)
  pkg_name="$(xbps-uhelper getpkgname "$pkg" 2> /dev/null || echo "$pkg" | sed 's/-[0-9].*//')"

  # Đọc metadata tags của package
  tags="$(xbps-query -p tags "$pkg_name" 2> /dev/null || true)"

  # Kiểm tra tag 'voix'
  if [[ "$tags" =~ (^|[[:space:]])voix($|[[:space:]]) ]]; then
    if [[ ! -v ACTIVE_PACKAGES["$pkg_name"] ]]; then
      TO_REMOVE+=("$pkg_name")
    fi
  fi
done < <(xbps-query -m)

if [ ${#TO_REMOVE[@]} -gt 0 ]; then
  if [ "${DRY_RUN:-false}" = true ]; then
    echo "  [DRY-RUN] Sẽ gỡ bỏ ${#TO_REMOVE[@]} metapackage thừa khỏi hệ thống:"
    for pkg in "${TO_REMOVE[@]}"; do
      echo "    - $pkg"
    done
  else
    echo "--> Đang gỡ bỏ ${#TO_REMOVE[@]} metapackage không còn quản lý..."
    elevate xbps-remove -y "${TO_REMOVE[@]}"
  fi
else
  echo "--> Hệ thống đồng bộ, không có metapackage thừa."
fi

# ------------------------------------------------------------------------------
# 7. QUÉT VÀ DỌN THƯ VIỆN MỒ CÔI (ORPHANS)
# ------------------------------------------------------------------------------
echo "==> [4/4] Kiểm tra thư viện mồ côi (orphans)..."
if [ "$DRY_RUN" = true ]; then
  # xbps-query -O liệt kê danh sách package mồ côi hiện tại (không cần root)
  mapfile -t CURRENT_ORPHANS < <(xbps-query -O 2> /dev/null || true)
  if [ ${#CURRENT_ORPHANS[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Danh sách orphan packages hiện tại sẽ bị xóa bởi 'xbps-remove -o':"
    for orph in "${CURRENT_ORPHANS[@]}"; do
      echo "    - $orph"
    done
  else
    echo "  [DRY-RUN] Hiện chưa có package mồ côi nào trên hệ thống."
  fi

  if [ ${#TO_REMOVE[@]} -gt 0 ]; then
    echo "  [DRY-RUN] Lưu ý: Sau khi ${#TO_REMOVE[@]} metapackage ở bước [3/4] thực sự bị gỡ,"
    echo "            các dependency độc quyền của chúng sẽ xuất hiện thêm trong danh sách orphan này."
  fi
  echo "  [DRY-RUN] Sẽ dọn sạch cache tải về trong /var/cache/xbps (tương đương xbps-remove -O)."
else
  echo "--> Đang dọn thư viện mồ côi và làm sạch cache gói..."
  elevate xbps-remove -yoO
fi

# ------------------------------------------------------------------------------
# 8. XỬ LÝ THƯ MỤC UNUSED/ (NẾU CÓ CỜ --unused)
# ------------------------------------------------------------------------------
if [ "$CLEAN_UNUSED" = true ]; then
  echo "==> [Bổ sung] Kiểm tra thư mục unused/..."
  shopt -s nullglob
  unused_files=("${UNUSED_DIR}"/*)
  shopt -u nullglob

  if [ ${#unused_files[@]} -gt 0 ]; then
    if [ "$DRY_RUN" = true ]; then
      echo "  [DRY-RUN] Sẽ xóa vĩnh viễn ${#unused_files[@]} file lưu trữ trong unused/:"
      for ufile in "${unused_files[@]}"; do
        echo "    - $(basename "$ufile")"
      done
    else
      rm -rf "${UNUSED_DIR:?}"/*
      echo "--> Đã dọn sạch thư mục $UNUSED_DIR."
    fi
  else
    echo "--> Thư mục unused/ hiện đang rỗng."
  fi
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  echo "==> Mô phỏng hoàn tất! Chạy '$(basename "$0")' không có cờ --dry-run để thực thi thật."
else
  echo "==> Chu trình Garbage Collection đã hoàn tất thành công!"
fi
