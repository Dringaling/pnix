#!/usr/bin/env bash
set -euo pipefail

# ------------------------------------------------------------------------------
# 1. ĐỊNH VỊ THƯ MỤC DỰ ÁN
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" >/dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
VOIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." >/dev/null 2>&1 && pwd)"
PROFILES_DIR="${VOIX_ROOT}/profiles"

mkdir -p "$PROFILES_DIR"

# ------------------------------------------------------------------------------
# 2. HÀM TIỆN ÍCH & TRỢ GIÚP
# ------------------------------------------------------------------------------
usage() {
  cat <<EOF
Sử dụng:
  $(basename "$0") <file.conf>      Tạo symlink vào profiles/ và cài đặt package
  $(basename "$0") -A | --all       Quét và cài đặt toàn bộ profile trong profiles/
  $(basename "$0") -h | --help      Hiển thị trợ giúp này
EOF
  exit 0
}

elevate() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  elif command -v doas >/dev/null 2>&1; then
    doas "$@"
  else
    echo "Lỗi: Cần quyền root nhưng không tìm thấy sudo hoặc doas." >&2
    exit 1
  fi
}

# Biến toàn cục theo dõi để cleanup khi có lỗi đột ngột
CURRENT_WORK_DIR=""
NEWLY_CREATED_SYMLINK=""

cleanup() {
  local exit_code=$?
  # Luôn dọn sạch thư mục tạm dù script thoát ở bất kỳ dòng nào
  if [ -n "$CURRENT_WORK_DIR" ] && [ -d "$CURRENT_WORK_DIR" ]; then
    rm -rf "$CURRENT_WORK_DIR"
  fi
  # Nếu thoát do gặp lỗi và có symlink mới tạo ở lần chạy này, rollback xóa symlink
  if [ $exit_code -ne 0 ] && [ -n "$NEWLY_CREATED_SYMLINK" ] && [ -L "$NEWLY_CREATED_SYMLINK" ]; then
    echo "--> [Rollback] Cài đặt thất bại, đang xóa symlink tạm: $NEWLY_CREATED_SYMLINK"
    rm -f "$NEWLY_CREATED_SYMLINK"
  fi
}

trap cleanup EXIT INT TERM

# ------------------------------------------------------------------------------
# 3. HÀM TẠO VÀ CÀI ĐẶT PACKAGE TỪ FILE .CONF
# ------------------------------------------------------------------------------
build_and_install() {
  local conf_path="$1"

  if [ ! -f "$conf_path" ]; then
    echo "Lỗi: Không tìm thấy file $conf_path" >&2
    return 1
  fi

  echo "==> Đang nạp cấu hình: $conf_path"

  # Hủy hàm hook cũ để tránh rò rỉ từ profile nạp trước đó
  unset -f post_install 2>/dev/null || true

  # Khởi tạo giá trị mặc định cho biến cấu hình
  NAME=""
  VERSION=""
  ARCH="noarch"
  DESC=""
  DEPS=""
  REPOS=""
  TAGS="voix metapackage"
  LONG_DESC=""
  MAINTAINER=""
  HOMEPAGE=""
  LICENSE=""
  CONFLICTS=""
  PROVIDES=""
  REPLACES=""
  BUILT_WITH="xbps-voix"
  COMPRESSION="zstd"

  # shellcheck source=/dev/null
  . "$conf_path"

  if [ -z "$NAME" ] || [ -z "$VERSION" ] || [ -z "$DESC" ]; then
    echo "Lỗi: $conf_path thiếu NAME, VERSION hoặc DESC bắt buộc!" >&2
    return 1
  fi

  # Tạo workspace tạm
  CURRENT_WORK_DIR=$(mktemp -d /tmp/xbps-voix.XXXXXX)
  local empty_destdir="${CURRENT_WORK_DIR}/destdir"
  mkdir -p "$empty_destdir"

  # Chuẩn hóa DEPS: xóa comment, dòng trống, và tự thêm >=0 nếu thiếu toán tử
  local clean_deps=""
  if [ -n "${DEPS:-}" ]; then
    clean_deps=$(printf '%s\n' "$DEPS" \
      | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
      | awk '{
          for (i=1; i<=NF; i++) {
            if ($i !~ /[<>=~]/ && $i !~ /-[0-9]/) {
              $i = $i ">=0"
            }
            printf "%s ", $i
          }
        }')
  fi

  local create_args=()
  create_args+=("-A" "$ARCH")
  create_args+=("-n" "${NAME}-${VERSION}")
  create_args+=("-s" "$DESC")
  create_args+=("--compression" "$COMPRESSION")

  [ -n "$clean_deps" ]        && create_args+=("-D" "$clean_deps")
  [ -n "${TAGS:-}" ]          && create_args+=("-t" "$TAGS")
  [ -n "${LONG_DESC:-}" ]     && create_args+=("-S" "$LONG_DESC")
  [ -n "${MAINTAINER:-}" ]    && create_args+=("-m" "$MAINTAINER")
  [ -n "${HOMEPAGE:-}" ]      && create_args+=("-H" "$HOMEPAGE")
  [ -n "${LICENSE:-}" ]       && create_args+=("-l" "$LICENSE")
  [ -n "${CONFLICTS:-}" ]     && create_args+=("-C" "$CONFLICTS")
  [ -n "${PROVIDES:-}" ]      && create_args+=("-P" "$PROVIDES")
  [ -n "${REPLACES:-}" ]      && create_args+=("-R" "$REPLACES")
  [ -n "${BUILT_WITH:-}" ]    && create_args+=("-B" "$BUILT_WITH")

  echo "--> Đóng gói mồi: ${NAME}-${VERSION}..."
  (
    cd "$CURRENT_WORK_DIR"
    xbps-create "${create_args[@]}" "$empty_destdir"
    echo "--> Tạo local index..."
    xbps-rindex -a ./*.xbps
  )

# Xử lý cờ kho repository bổ sung
  local repo_args=()
  local sync_flag=()
  repo_args+=("--repository=$CURRENT_WORK_DIR")

  if [ -n "${REPOS:-}" ]; then
    sync_flag+=("-S")  # Bắt buộc đồng bộ repodata từ mạng khi có repo ngoài
    for r in $REPOS; do
      repo_args+=("--repository=$r")
    done
  fi

  echo "--> Cài đặt package qua XBPS..."
  elevate xbps-install "${sync_flag[@]}" -y "${repo_args[@]}" -f "$NAME"

  # Dọn dẹp thư mục tạm ngay sau khi cài xong một gói
  rm -rf "$CURRENT_WORK_DIR"
  CURRENT_WORK_DIR=""
  NEWLY_CREATED_SYMLINK="" # Hoàn tất cài đặt an toàn, vô hiệu hóa cờ rollback

  echo "--> Cài đặt package hoàn tất và đã dọn dẹp vùng nhớ tạm."

  # Chạy script post-install nếu profile có định nghĩa
  if declare -f post_install >/dev/null 2>&1; then
    echo "==> [Post-Install] Đang thực thi cấu hình bổ sung cho: ${NAME}..."
    post_install
    unset -f post_install 2>/dev/null || true
  fi

  echo "==> Toàn bộ quá trình triển khai profile '${NAME}' đã thành công."
}

# ------------------------------------------------------------------------------
# 4. ĐIỀU HƯỚNG LỆNH
# ------------------------------------------------------------------------------
if [ $# -eq 0 ]; then
  usage
fi

case "$1" in
  -h|--help)
    usage
    ;;
  -A|--all)
    shopt -s nullglob
    profiles=("${PROFILES_DIR}"/*.conf)
    shopt -u nullglob

    if [ ${#profiles[@]} -eq 0 ]; then
      echo "Không có file .conf nào trong ${PROFILES_DIR}"
      exit 0
    fi

    for prof in "${profiles[@]}"; do
      if [ ! -e "$prof" ]; then
        echo "Bỏ qua symlink gãy: $prof"
        continue
      fi
      build_and_install "$prof"
    done
    ;;
  *)
    INPUT_FILE="$1"
    if [ ! -f "$INPUT_FILE" ]; then
      echo "Lỗi: File '$INPUT_FILE' không tồn tại." >&2
      exit 1
    fi

    ABS_PATH="$(readlink -f "$INPUT_FILE")"
    FILE_NAME="$(basename "$ABS_PATH")"
    TARGET_LINK="${PROFILES_DIR}/${FILE_NAME}"

    if [ -L "$TARGET_LINK" ]; then
      CURRENT_DEST="$(readlink -f "$TARGET_LINK")"
      if [ "$CURRENT_DEST" != "$ABS_PATH" ]; then
        echo "Cập nhật symlink: $TARGET_LINK -> $ABS_PATH"
        ln -sf "$ABS_PATH" "$TARGET_LINK"
      fi
    elif [ -f "$TARGET_LINK" ]; then
      if [ "$TARGET_LINK" != "$ABS_PATH" ]; then
        echo "Cảnh báo: Đã tồn tại file '$FILE_NAME' trong profiles/. Sử dụng file nội bộ này."
        ABS_PATH="$TARGET_LINK"
      fi
    else
      echo "Tạo symlink trong profiles: $TARGET_LINK -> $ABS_PATH"
      ln -s "$ABS_PATH" "$TARGET_LINK"
      NEWLY_CREATED_SYMLINK="$TARGET_LINK" # Đánh dấu để rollback nếu bước install sau đó crash
    fi

    build_and_install "$ABS_PATH"
    ;;
esac
