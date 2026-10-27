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
  $(basename "$0") <file.conf>      Hủy kích hoạt profile và gỡ package mồi
  $(basename "$0") -h | --help      Hiển thị trợ giúp này

Ví dụ:
  $(basename "$0") ~/projects/anki/anki-deps.conf
  $(basename "$0") meta-anki-deps.conf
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
    echo "Lỗi: Cần quyền root để gỡ package nhưng không tìm thấy sudo hoặc doas." >&2
    exit 1
  fi
}

# ------------------------------------------------------------------------------
# 3. KIỂM TRA ĐẦU VÀO
# ------------------------------------------------------------------------------
if [ $# -eq 0 ] || [ "$1" = "-h" ] || [ "$1" = "--help" ]; then
  usage
fi

INPUT_ARG="$1"
CONF_FILE=""

# Hỗ trợ truyền đường dẫn file đầy đủ hoặc chỉ truyền tên file trong profiles/
if [ -f "$INPUT_ARG" ]; then
  CONF_FILE="$(readlink -f "$INPUT_ARG")"
elif [ -f "${PROFILES_DIR}/${INPUT_ARG}" ] || [ -L "${PROFILES_DIR}/${INPUT_ARG}" ]; then
  CONF_FILE="${PROFILES_DIR}/${INPUT_ARG}"
else
  echo "Lỗi: Không tìm thấy file cấu hình '$INPUT_ARG'." >&2
  exit 1
fi

# ------------------------------------------------------------------------------
# 4. ĐỌC TÊN PACKAGE TỪ FILE CẤU HÌNH
# ------------------------------------------------------------------------------
NAME=""
unset -f post_remove 2> /dev/null || true
# shellcheck source=/dev/null
. "$CONF_FILE"

if [ -z "${NAME:-}" ]; then
  echo "Lỗi: Không tìm thấy biến NAME trong '$CONF_FILE'!" >&2
  exit 1
fi

echo "==> Profile: $(basename "$CONF_FILE") | Package mồi: $NAME"

# ------------------------------------------------------------------------------
# 5. XỬ LÝ TRONG THƯ MỤC PROFILES/
# ------------------------------------------------------------------------------
FILE_NAME="$(basename "$CONF_FILE")"
PROFILE_ENTRY="${PROFILES_DIR}/${FILE_NAME}"

# Nếu người dùng truyền file bên ngoài dự án, tìm entry tương ứng trong profiles/
if [ ! -e "$PROFILE_ENTRY" ] && [ ! -L "$PROFILE_ENTRY" ]; then
  # Quét xem có symlink nào trong profiles/ đang trỏ tới file này không
  for link in "${PROFILES_DIR}"/*.conf; do
    if [ -L "$link" ] && [ "$(readlink -f "$link")" = "$CONF_FILE" ]; then
      PROFILE_ENTRY="$link"
      break
    fi
  done
fi

if [ -L "$PROFILE_ENTRY" ]; then
  echo "--> Đã phát hiện symlink: $PROFILE_ENTRY"
  rm -f "$PROFILE_ENTRY"
  echo "--> Đã xóa symlink khỏi profiles/."
elif [ -f "$PROFILE_ENTRY" ]; then
  echo "--> Đã phát hiện file thật trong profiles/. Chuyển vào: $UNUSED_DIR/"
  # Nếu trùng tên trong unused, thêm timestamp để tránh ghi đè mất dữ liệu cũ
  DEST_UNUSED="${UNUSED_DIR}/${FILE_NAME}"
  if [ -e "$DEST_UNUSED" ]; then
    DEST_UNUSED="${UNUSED_DIR}/${FILE_NAME}.$(date +%s)"
  fi
  mv "$PROFILE_ENTRY" "$DEST_UNUSED"
  echo "--> Đã lưu trữ profile vào $DEST_UNUSED"
else
  echo "--> Không tìm thấy liên kết của file này trong profiles/ (đã được dọn dẹp trước đó)."
fi

# ------------------------------------------------------------------------------
# 6. GỠ PACKAGE MỒI
# ------------------------------------------------------------------------------
# Kiểm tra package có đang được cài đặt trên hệ thống hay không
if xbps-query "$NAME" > /dev/null 2>&1; then
  echo "--> Đang gỡ bỏ package mồi: $NAME..."
  elevate xbps-remove -y "$NAME"
  echo "--> Gỡ thành công gói $NAME."
else
  echo "--> Gói $NAME hiện không có trên hệ thống, bỏ qua bước gỡ."
fi

# ------------------------------------------------------------------------------
# 7. CHẠY HOOK POST-REMOVE (NẾU CÓ)
# ------------------------------------------------------------------------------
if declare -f post_remove > /dev/null 2>&1; then
  echo "==> [Post-Remove] Đang thực thi dọn dẹp cấu hình cho: $NAME..."
  post_remove
  unset -f post_remove 2> /dev/null || true
fi

echo "==> Hoàn tất! Chạy 'voix-gc' nếu bạn muốn dọn sạch các thư viện không còn dùng."
