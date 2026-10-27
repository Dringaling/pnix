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
TEMPLATES_DIR="${VOIX_ROOT}/templates"

# Tên template mặc định nếu không chỉ định
DEFAULT_TEMPLATE_NAME="voix-profile.conf.template"

# ------------------------------------------------------------------------------
# 2. HÀM TRỢ GIÚP & TIỆN ÍCH
# ------------------------------------------------------------------------------
usage() {
  cat << EOF
Sử dụng:
  $(basename "$0") [OPTIONS] [ten-template] [ten-venv] [ten-file-.conf]

Các cờ tùy chọn (Flags):
  -l, --list                  Liệt kê tất cả các file mẫu trong thư mục templates/
  -t, --template <name>       Chỉ định file template muốn dùng
  -v, --venv <path>           Đường dẫn thư mục venv để quét thư viện .so còn thiếu
  -o, --output <file>         Tên file .conf xuất ra (mặc định: <tên-thư-mục-hiện-tại>.conf)
  -h, --help                  Hiển thị trợ giúp này

Ví dụ:
  # Liệt kê các template có sẵn
  $(basename "$0") -l

  # Khởi tạo nhanh trong thư mục project hiện tại (lấy tên thư mục làm tên file)
  $(basename "$0")

  # Dùng tham số vị trí: template mặc định, quét .venv, xuất ra anki.conf
  $(basename "$0") default .venv anki.conf

  # Dùng cờ lệnh:
  $(basename "$0") -v .venv -o my-app.conf
EOF
  exit 0
}

list_templates() {
  echo "Các template có sẵn trong: $TEMPLATES_DIR"
  echo "--------------------------------------------------"
  shopt -s nullglob
  templates=("${TEMPLATES_DIR}"/*)
  shopt -u nullglob

  if [ ${#templates[@]} -eq 0 ]; then
    echo "(Thư mục templates/ hiện đang trống)"
    exit 0
  fi

  for t in "${templates[@]}"; do
    echo "  - $(basename "$t")"
  done
  exit 0
}

# ------------------------------------------------------------------------------
# 3. PHÂN TÍCH THAM SỐ (FLAGS & POSITIONAL ARGS)
# ------------------------------------------------------------------------------
ARG_TEMPLATE=""
ARG_VENV=""
ARG_OUTPUT=""
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -l | --list)
      list_templates
      ;;
    -t | --template)
      ARG_TEMPLATE="$2"
      shift 2
      ;;
    -v | --venv)
      ARG_VENV="$2"
      shift 2
      ;;
    -o | --output)
      ARG_OUTPUT="$2"
      shift 2
      ;;
    -h | --help)
      usage
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

# Đọc tham số vị trí nếu không dùng cờ
[ -z "$ARG_TEMPLATE" ] && [ ${#POSITIONAL[@]} -ge 1 ] && ARG_TEMPLATE="${POSITIONAL[0]}"
[ -z "$ARG_VENV" ] && [ ${#POSITIONAL[@]} -ge 2 ] && ARG_VENV="${POSITIONAL[1]}"
[ -z "$ARG_OUTPUT" ] && [ ${#POSITIONAL[@]} -ge 3 ] && ARG_OUTPUT="${POSITIONAL[2]}"

# ------------------------------------------------------------------------------
# 4. XÁC ĐỊNH FILE TEMPLATE NGUỒN
# ------------------------------------------------------------------------------
SELECTED_TEMPLATE=""

if [ -n "$ARG_TEMPLATE" ] && [ "$ARG_TEMPLATE" != "default" ]; then
  # Tìm chính xác hoặc thêm đuôi nếu người dùng gõ thiếu
  if [ -f "${TEMPLATES_DIR}/${ARG_TEMPLATE}" ]; then
    SELECTED_TEMPLATE="${TEMPLATES_DIR}/${ARG_TEMPLATE}"
  elif [ -f "${TEMPLATES_DIR}/${ARG_TEMPLATE}.conf" ]; then
    SELECTED_TEMPLATE="${TEMPLATES_DIR}/${ARG_TEMPLATE}.conf"
  elif [ -f "${TEMPLATES_DIR}/${ARG_TEMPLATE}.template" ]; then
    SELECTED_TEMPLATE="${TEMPLATES_DIR}/${ARG_TEMPLATE}.template"
  else
    echo "Lỗi: Không tìm thấy template '$ARG_TEMPLATE' trong $TEMPLATES_DIR" >&2
    exit 1
  fi
else
  # Chọn template mặc định hoặc lấy file đầu tiên trong thư mục
  if [ -f "${TEMPLATES_DIR}/${DEFAULT_TEMPLATE_NAME}" ]; then
    SELECTED_TEMPLATE="${TEMPLATES_DIR}/${DEFAULT_TEMPLATE_NAME}"
  else
    shopt -s nullglob
    first_file=("${TEMPLATES_DIR}"/*)
    shopt -u nullglob
    if [ ${#first_file[@]} -gt 0 ]; then
      SELECTED_TEMPLATE="${first_file[0]}"
    else
      echo "Lỗi: Không có bất kỳ file nào trong $TEMPLATES_DIR để làm mẫu." >&2
      exit 1
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 5. XÁC ĐỊNH TÊN FILE XUẤT RA VÀ TÊN PACKAGE
# ------------------------------------------------------------------------------
CURRENT_DIR_NAME="$(basename "$(pwd)")"

if [ -n "$ARG_OUTPUT" ]; then
  CONF_FILENAME="$ARG_OUTPUT"
else
  CONF_FILENAME="${CURRENT_DIR_NAME}.conf"
fi

# Đảm bảo file có đuôi .conf
[[ "$CONF_FILENAME" != *.conf ]] && CONF_FILENAME="${CONF_FILENAME}.conf"

if [ -e "$CONF_FILENAME" ]; then
  echo "Lỗi: File '$CONF_FILENAME' đã tồn tại trong thư mục hiện tại. Hủy bỏ để tránh ghi đè." >&2
  exit 1
fi

BASE_NAME="$(basename "$CONF_FILENAME" .conf)"
PKG_NAME="meta-${BASE_NAME}"

# ------------------------------------------------------------------------------
# 6. QUÉT VENV ĐỂ PHÁT HIỆN THƯ VIỆN CÒN THIẾU (NẾU CÓ)
# ------------------------------------------------------------------------------
SUGGESTIONS=""

if [ -n "$ARG_VENV" ]; then
  if [ ! -d "$ARG_VENV" ]; then
    echo "Cảnh báo: Thư mục venv '$ARG_VENV' không tồn tại. Bỏ qua bước quét venv."
  else
    echo "==> Đang quét các file .so trong '$ARG_VENV'..."

    # Tìm các thư viện động (.so) còn thiếu thông qua ldd
    mapfile -t MISSING_LIBS < <(
      find "$ARG_VENV" -type f \( -name "*.so" -o -name "*.so.*" \) -exec ldd {} + 2> /dev/null \
        | grep "not found" \
        | awk '{print $1}' \
        | sort -u
    )

    if [ ${#MISSING_LIBS[@]} -gt 0 ]; then
      echo "--> Phát hiện ${#MISSING_LIBS[@]} thư viện liên kết động (.so) còn thiếu."
      SUGGESTIONS+=$'\n  # --- [Voix Scan] Thư viện C/C++ gợi ý từ venv: '"$ARG_VENV"$'\n'

      HAS_XLOCATE=false
      if command -v xlocate > /dev/null 2>&1; then
        HAS_XLOCATE=true
      fi

      for lib in "${MISSING_LIBS[@]}"; do
        PKG_HINT=""
        if [ "$HAS_XLOCATE" = true ]; then
          # Tìm gói cung cấp file thư viện đó trên Void Linux
          PKG_HINT="$(xlocate "/${lib}" 2> /dev/null | awk '{print $1}' | sort -u | head -n 1 || true)"
        fi

        if [ -n "$PKG_HINT" ]; then
          SUGGESTIONS+="  # ${PKG_HINT}>=0    # Gợi ý cho: ${lib}"$'\n'
        else
          SUGGESTIONS+="  # ???>=0           # Cần file: ${lib}"$'\n'
        fi
      done
    else
      echo "--> Mọi thư viện trong '$ARG_VENV' đều đã thỏa mãn (không thiếu .so nào)."
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 7. TẠO FILE .CONF VÀ BƠM DỮ LIỆU
# ------------------------------------------------------------------------------
echo "==> Đang khởi tạo '$CONF_FILENAME' từ template '$(basename "$SELECTED_TEMPLATE")'..."

# Sao chép template
cp "$SELECTED_TEMPLATE" "$CONF_FILENAME"

# Thay thế biến NAME bằng tên suy luận
sed -i "s|^NAME=.*|NAME=\"${PKG_NAME}\"|" "$CONF_FILENAME"

# Cập nhật mô tả mặc định nếu có
sed -i "s|^DESC=.*|DESC=\"Metapackage dependencies for ${BASE_NAME}\"|" "$CONF_FILENAME"

# Nếu có danh sách gợi ý từ venv, chèn vào ngay sau dòng DEPS="
if [ -n "$SUGGESTIONS" ]; then
  # Dùng awk để chèn khối ghi chú ngay sau dòng mở DEPS="
  awk -v inject="$SUGGESTIONS" '
    BEGIN { done = 0 }
    /^DEPS="/ && !done {
      print $0 inject
      done = 1
      next
    }
    { print }
  ' "$CONF_FILENAME" > "${CONF_FILENAME}.tmp" && mv "${CONF_FILENAME}.tmp" "$CONF_FILENAME"
fi

echo "--> Khởi tạo thành công: $CONF_FILENAME"
echo "--> Bạn có thể mở file ra chỉnh sửa trước khi chạy: voix-install $CONF_FILENAME"
