#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. ĐỊNH VỊ THƯ MỤC DỰ ÁN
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
# 2. NẠP THƯ VIỆN DÙNG CHUNG
# ------------------------------------------------------------------------------
# shellcheck source=/dev/null
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=/dev/null
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors
pnix_require_nonroot || exit 1

PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"
CACHED_DIR="${PNIX_ROOT}/cached_profiles/${PNIX_DISTRO}"
UNUSED_DIR="${PNIX_ROOT}/unused/${PNIX_DISTRO}"

mkdir -p "$PROFILES_DIR" "$CACHED_DIR" "$UNUSED_DIR"

# ------------------------------------------------------------------------------
# 3. XỬ LÝ THAM SỐ ĐẦU VÀO
# ------------------------------------------------------------------------------
CLEAN_UNUSED=false
CLEAN_SRC=false
PURGE_SRC=false
DRY_RUN=false
PASSTHRU_ARGS=()

for arg in "$@"; do
  case "$arg" in
    -n | --dry-run)
      DRY_RUN=true
      PASSTHRU_ARGS+=("$arg")
      ;;
    -f | --force)
      PASSTHRU_ARGS+=("$arg")
      ;;
    -u | --unused)
      CLEAN_UNUSED=true
      ;;
    --src)
      CLEAN_SRC=true
      ;;
    --src-purge)
      CLEAN_SRC=true
      PURGE_SRC=true
      ;;
    -h | --help)
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-gc"
      exit 0
      ;;
    *)
      log_err "Không nhận diện được tùy chọn '$arg'"
      show_help "$(basename "$0")" "" "${PNIX_BACKEND}ix-gc"
      exit 1
      ;;
  esac
done

if [ "$DRY_RUN" = true ]; then
  echo "======================================================================"
  echo " [CHẾ ĐỘ DRY-RUN] Chỉ mô phỏng và kiểm tra, không ghi đè hay xóa hệ thống"
  echo "======================================================================"
fi

# Token sở hữu quyết định tên package của mọi profile. Thiếu token thì không
# thể lập active-list an toàn, nên dừng lại thay vì coi tất cả là rác.
PNIX_TOKEN="$(pnix_token)" || {
  log_err "Không tìm thấy token sở hữu trong $(pnix_state_file); chạy 'pnix-init' trước."
  exit 1
}
export PNIX_TOKEN

# ------------------------------------------------------------------------------
# 4. KIỂM TRA SYMLINK HỎNG TRONG PROFILES/
# ------------------------------------------------------------------------------
echo "==> [1/3] Quét symlink hỏng trong ${PROFILES_DIR}..."
BROKEN_LINKS=()
shopt -s nullglob
for link in "${PROFILES_DIR}"/*; do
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

# profiles/ chỉ nên chứa symlink: thư mục/file thật được đưa về
# cached_profiles/<distro>/<name>/ rồi link ngược lại. Trùng tên thì chỉ cảnh
# báo, không xoá.
echo "==> [1b/3] Chuẩn hoá entry không phải symlink trong ${PROFILES_DIR}..."
REAL_ENTRIES=()
shopt -s nullglob
for entry in "${PROFILES_DIR}"/*; do
  if { [ -d "$entry" ] || [ -f "$entry" ]; } && [ ! -L "$entry" ]; then
    REAL_ENTRIES+=("$entry")
  fi
done
shopt -u nullglob

if [ ${#REAL_ENTRIES[@]} -gt 0 ]; then
  for real in "${REAL_ENTRIES[@]}"; do
    stem="$(pnix_conf_stem "$real")"
    dest="${CACHED_DIR}/${stem}"
    if [ -e "$dest" ] || [ -L "$dest" ]; then
      log_warn "Bỏ qua '${stem}': đã có trong ${CACHED_DIR}. (${real})"
      continue
    fi
    if [ "$DRY_RUN" = true ]; then
      echo "  [DRY-RUN] Sẽ chuyển '${stem}' vào ${dest} và tạo symlink."
      continue
    fi
    mkdir -p "$dest"
    if [ -d "$real" ]; then
      # A real directory: merge its conf/hooks into the cached profile dir.
      cp -a "$real"/. "$dest"/
      rm -rf "$real"
    else
      mv "$real" "${dest}/${stem}.conf"
    fi
    ln -sfn "$dest" "${PROFILES_DIR}/${stem}"
    echo "--> Đã chuẩn hoá '${stem}': ${dest} + symlink."
  done
else
  echo "--> Mọi entry trong profiles/ đều là symlink."
fi

# ------------------------------------------------------------------------------
# 5. ĐỌC DANH SÁCH PACKAGE HỢP LỆ
# ------------------------------------------------------------------------------
echo "==> [2/3] Lập danh sách package hợp lệ từ profiles/..."
declare -A ACTIVE_PACKAGES=()
while IFS= read -r conf; do
  [ -n "$conf" ] || continue
  # Bỏ qua nếu file là symlink gãy
  [ -e "$conf" ] || continue

  NAME=""
  # shellcheck source=/dev/null
  . "$conf"
  if [ -n "${NAME:-}" ]; then
    pkg="$(pnix_pkg_name "$NAME" 2> /dev/null || true)"
    if [ -n "$pkg" ]; then
      ACTIVE_PACKAGES["$pkg"]=1
    fi
  fi
done < <(pnix_profile_confs "$PROFILES_DIR")

set +u
TOTAL_PROFILES=${#ACTIVE_PACKAGES[@]}
set -u
echo "--> Tìm thấy ${TOTAL_PROFILES} profile đang kích hoạt hợp lệ."

ACTIVE_LIST=""
if [ "$TOTAL_PROFILES" -gt 0 ]; then
  ACTIVE_LIST="$(printf '%s\n' "${!ACTIVE_PACKAGES[@]}" | sort | tr '\n' ' ')"
  ACTIVE_LIST="${ACTIVE_LIST% }"
fi

# ------------------------------------------------------------------------------
# 6. CHUYỂN GIAO CHO DRIVER BACKEND
# ------------------------------------------------------------------------------
echo "==> [3/3] Chuyển giao cho backend '${PNIX_BACKEND}'..."
DRIVER="${PNIX_ROOT}/drivers/${PNIX_BACKEND}/${PNIX_BACKEND}ix-gc.sh"
if [ ! -x "$DRIVER" ]; then
  log_err "Không tìm thấy driver backend: $DRIVER"
  exit 1
fi

BACKEND_RC=0
"$DRIVER" --active-list="$ACTIVE_LIST" "${PASSTHRU_ARGS[@]}" || BACKEND_RC=$?

if [ "$BACKEND_RC" -ne 0 ]; then
  log_err "Backend '${PNIX_BACKEND}ix-gc' kết thúc với mã lỗi ${BACKEND_RC}."
  exit "$BACKEND_RC"
fi

# ------------------------------------------------------------------------------
# 7. XỬ LÝ THƯ MỤC UNUSED/ (NẾU CÓ CỜ --unused)
# ------------------------------------------------------------------------------
if [ "$CLEAN_UNUSED" = true ]; then
  echo "==> [Bổ sung] Kiểm tra thư mục ${UNUSED_DIR}..."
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

# ------------------------------------------------------------------------------
# 8. DỌN WORKSPACE XBPS-SRC (NẾU CÓ CỜ --src / --src-purge)
# ------------------------------------------------------------------------------
if [ "$CLEAN_SRC" = true ]; then
  SRC_DIR="${PNIX_SRC_DIR:-$(pnix_config_get PNIX_SRC_DIR || true)}"
  SRC_DIR="${SRC_DIR:-$HOME/void-packages}"
  if [ "$PNIX_BACKEND" != "xbps" ]; then
    log_warn "Bỏ qua --src: chỉ backend xbps (Void) hỗ trợ build từ source."
  elif [ ! -x "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" ]; then
    log_warn "Không tìm thấy driver xbpsix-src.sh; bỏ qua --src."
  elif [ ! -x "${SRC_DIR}/xbps-src" ]; then
    echo "--> Không có xbps-src tại ${SRC_DIR}; bỏ qua."
  elif [ "$DRY_RUN" = true ]; then
    echo "==> [Bổ sung] Workspace xbps-src: ${SRC_DIR} ($(du -sh "$SRC_DIR" 2> /dev/null | awk '{print $1}'))"
    if [ "$PURGE_SRC" = true ]; then
      echo "  [DRY-RUN] Sẽ chạy 'xbps-src zap' + 'purge-distfiles' và xoá hostdir/binpkgs, etc/conf.pnix."
    else
      echo "  [DRY-RUN] Sẽ chạy 'xbps-src clean' + 'clean-repocache'."
    fi
  elif [ "$PURGE_SRC" = true ]; then
    if [ "${PNIX_NO_PROMPT:-0}" != "1" ]; then
      printf "[?] Xoá masterdir, distfiles cũ và binpkgs của xbps-src tại %s? [y/N] " "$SRC_DIR"
      read -r answer || answer=""
      case "$answer" in
        y | Y | yes | YES) ;;
        *)
          echo "--> Bỏ qua --src-purge."
          PURGE_SRC=false
          ;;
      esac
    fi
    if [ "$PURGE_SRC" = true ]; then
      "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" purge --binpkgs || log_warn "xbps-src purge gặp lỗi."
    fi
  else
    "${PNIX_ROOT}/drivers/xbps/xbpsix-src.sh" clean || log_warn "xbps-src clean gặp lỗi."
  fi
fi

echo ""
if [ "$DRY_RUN" = true ]; then
  echo "==> Mô phỏng hoàn tất! Chạy '$(basename "$0")' không có cờ --dry-run để thực thi thật."
else
  echo "==> Chu trình Garbage Collection đã hoàn tất thành công!"
fi
