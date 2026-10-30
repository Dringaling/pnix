#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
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
pnix_require_nonroot || exit 1

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" || $# -eq 0 ]]; then
  show_help "$(basename "$0")"
  [ $# -eq 0 ] && exit 1
  exit 0
fi

if [ "${PNIX_BACKEND}" != "xbps" ]; then
  src_err "Tính năng build từ source (SRC_DEPS) chỉ hỗ trợ backend xbps (Void)."
  exit 1
fi

# ------------------------------------------------------------------------------
# 3. SETTINGS
# ------------------------------------------------------------------------------
SRC_DIR="$(pnix_setting PNIX_SRC_DIR "$HOME/void-packages")"
SRC_DIR="${SRC_DIR%/}"
SRC_REPO="$(pnix_setting PNIX_SRC_REPO "https://github.com/void-linux/void-packages")"
SRC_UPDATE="${SRC_UPDATE:-$(pnix_setting PNIX_SRC_UPDATE false)}"
SRC_ALLOW_RESTRICTED="${SRC_ALLOW_RESTRICTED:-$(pnix_setting PNIX_SRC_ALLOW_RESTRICTED true)}"
SRC_KEEP_BINPKGS="${SRC_KEEP_BINPKGS:-$(pnix_setting PNIX_SRC_KEEP_BINPKGS true)}"
SRC_CLEAN="${SRC_CLEAN:-$(pnix_setting PNIX_SRC_CLEAN build)}"
SRC_FORCE="$(pnix_setting PNIX_SRC_FORCE 0)"
MIN_FREE_MB="$(pnix_setting PNIX_SRC_MIN_FREE_MB 5120)"

src_info() { printf '[INFO][pnix:src] %s\n' "$*"; }
src_warn() { printf '[WARN][pnix:src] %s\n' "$*" >&2; }
src_err() { printf '[ERROR][pnix:src] %s\n' "$*" >&2; }

CONF_PNIX="${SRC_DIR}/etc/conf.pnix"
CONF_BAK="${CONF_PNIX}.pnix-bak"
LOCK_PATH="${SRC_DIR}.pnix-lock"
CONF_BACKED_UP=0
CONF_PREPARED=0
CONF_DONE=0
LOCKED=0

# ------------------------------------------------------------------------------
# 4. HOOKS (restore etc/conf.pnix + release the lock)
# ------------------------------------------------------------------------------
_pnix_src_conf_restore() {
  [ "$CONF_DONE" -eq 1 ] && return 0
  CONF_DONE=1
  [ "$CONF_PREPARED" -eq 1 ] || return 0
  [ -n "$SRC_DIR" ] || return 0
  if [ "$CONF_BACKED_UP" -eq 1 ] && [ -f "$CONF_BAK" ]; then
    mv -f "$CONF_BAK" "$CONF_PNIX"
    src_info "Đã khôi phục ${CONF_PNIX} về trạng thái ban đầu."
  else
    rm -f "$CONF_PNIX"
  fi
}

_pnix_src_cleanup() {
  _pnix_src_conf_restore
  if [ "$LOCKED" -eq 1 ]; then
    rmdir "$LOCK_PATH" 2> /dev/null || true
    LOCKED=0
  fi
}

_pnix_src_conf_prepare() {
  [ "$SRC_ALLOW_RESTRICTED" = "true" ] || return 0
  mkdir -p "$(dirname "$CONF_PNIX")" || return 1
  if [ -e "$CONF_PNIX" ]; then
    mv -f "$CONF_PNIX" "$CONF_BAK"
    CONF_BACKED_UP=1
  fi
  printf 'XBPS_ALLOW_RESTRICTED=yes\n' > "$CONF_PNIX"
  CONF_PREPARED=1
}

_pnix_src_lock() {
  if ! mkdir "$LOCK_PATH" 2> /dev/null; then
    src_err "Một tiến trình build source khác đang chạy (lock: $LOCK_PATH)."
    src_err "Nếu chắc chắn không có build nào, xoá lock rồi chạy lại."
    return 1
  fi
  LOCKED=1
}

_check_free_space() {
  local path="$1" avail
  [ "${MIN_FREE_MB:-0}" -gt 0 ] || return 0
  avail="$(df -Pk "$path" 2> /dev/null | awk 'NR==2 {print $4}')"
  [ -n "$avail" ] || return 0
  if [ "$avail" -lt $((MIN_FREE_MB * 1024)) ]; then
    src_warn "Dung lượng trống thấp ở $(dirname "$path"): còn ${avail} KiB, cần $((MIN_FREE_MB * 1024)) KiB."
  fi
}

_xbps_src() {
  local -a extra=()
  [ -f "$CONF_PNIX" ] && extra=("-c" "pnix")
  (
    cd "$SRC_DIR" || exit 1
    if [ ${#extra[@]} -gt 0 ]; then
      ./xbps-src "${extra[@]}" "$@"
    else
      ./xbps-src "$@"
    fi
  )
}

_ensure_repo() {
  if [ -x "$SRC_DIR/xbps-src" ]; then
    src_info "Dùng lại void-packages: $SRC_DIR"
  elif [ -e "$SRC_DIR" ]; then
    src_err "$SRC_DIR tồn tại nhưng không có xbps-src; đặt PNIX_SRC_DIR tới checkout hợp lệ."
    return 1
  else
    mkdir -p "$(dirname "$SRC_DIR")" || return 1
    _check_free_space "$(dirname "$SRC_DIR")"
    src_info "Chưa có void-packages; đang clone --depth=1 (lần đầu có thể mất vài phút)..."
    src_info "  $SRC_REPO -> $SRC_DIR"
    if ! git clone --depth=1 "$SRC_REPO" "$SRC_DIR"; then
      src_err "Clone void-packages thất bại."
      src_err "Gợi ý: kiểm tra kết nối mạng hoặc đặt PNIX_SRC_REPO tới một checkout có sẵn."
      return 1
    fi
  fi
  if [ ! -w "$SRC_DIR" ] || [ ! -O "$SRC_DIR" ]; then
    src_err "$SRC_DIR không ghi được bởi $(id -un); sửa quyền (vd: sudo chown -R $(id -un) \"$SRC_DIR\")."
    return 1
  fi
  if [ -d "$SRC_DIR/.git" ]; then
    local commit
    commit="$(git -C "$SRC_DIR" rev-parse --short HEAD 2> /dev/null || true)"
    [ -n "$commit" ] && src_info "void-packages commit: $commit"
  fi
  if [ "$SRC_UPDATE" = "true" ]; then
    if [ -n "$(git -C "$SRC_DIR" status --porcelain 2> /dev/null || true)" ]; then
      src_warn "Bỏ qua git pull: $SRC_DIR có thay đổi cục bộ."
    else
      src_info "Đang cập nhật void-packages: git pull --ff-only"
      git -C "$SRC_DIR" pull --ff-only || src_warn "git pull thất bại; tiếp tục với checkout hiện tại."
    fi
  fi
}

_ensure_masterdir() {
  local found
  found="$(compgen -G "$SRC_DIR/masterdir-*" | head -n 1 || true)"
  if [ -n "$found" ]; then
    return 0
  fi
  src_info "Đang khởi tạo môi trường chroot (lần đầu tiên có thể mất vài phút)..."
  if ! _xbps_src binary-bootstrap; then
    src_err "Khởi tạo masterdir thất bại (binary-bootstrap)."
    src_err "Gợi ý: kiểm tra kết nối mạng và quyền sudo/doas, sau đó chạy lại."
    return 1
  fi
}

_template_version() {
  local pkg="$1" out ver rev
  out="$(_xbps_src show "$pkg" 2> /dev/null)" || return 1
  ver="$(printf '%s\n' "$out" | sed -n 's/^version:[[:space:]]*//p' | head -n 1)"
  rev="$(printf '%s\n' "$out" | sed -n 's/^revision:[[:space:]]*//p' | head -n 1)"
  [ -n "$ver" ] || return 1
  printf '%s_%s\n' "$ver" "${rev:-1}"
}

_installed_version() {
  xbps-query -p pkgver "$1" 2> /dev/null || true
}

# Build + install one source package. Skips when the installed/recorded version
# matches the template version (unless PNIX_SRC_FORCE=1).
_build_one() {
  local pkg="$1" ver inst rec rec_ver pkgfile repo
  if ! [[ "$pkg" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    src_err "Tên gói source không hợp lệ: $pkg"
    return 1
  fi
  src_info "Đang chuẩn bị gói: $pkg"
  ver="$(_template_version "$pkg")" || {
    src_err "Không có template cho '$pkg' trong $SRC_DIR."
    src_err "Gợi ý: kiểm tra tên gói hoặc xem: $SRC_DIR/srcpkgs/$pkg/template"
    return 1
  }
  [ -n "$ver" ] || {
    src_err "Không đọc được version từ template của '$pkg'."
    return 1
  }
  inst="$(_installed_version "$pkg")"
  rec="$(pnix_src_record_get "$pkg" || true)"
  rec_ver="${rec%% *}"

  if [ "$SRC_FORCE" != "1" ] && [ "$inst" = "$ver" ] && [ "$rec_ver" = "$ver" ]; then
    src_info "Gói source '$pkg' đã up to date (${ver}); bỏ qua."
    return 0
  fi
  if [ -n "$inst" ] && [ "$inst" != "$ver" ] && [ -z "$rec" ]; then
    src_warn "'$pkg' ${inst} đã được cài từ repo; pnix sẽ build ${ver} từ source."
  fi

  src_info "Đang build gói: $pkg (${ver})..."
  _xbps_src pkg "$pkg" || {
    src_err "Build $pkg thất bại."
    src_err "Gợi ý: kiểm tra kết nối mạng hoặc xem template tại: $SRC_DIR/srcpkgs/$pkg/template"
    return 1
  }

  pkgfile="$(find "$SRC_DIR/hostdir/binpkgs" -maxdepth 2 -type f -name "${pkg}-${ver}.*.xbps" 2> /dev/null | sort | head -n 1)"
  if [ -z "$pkgfile" ]; then
    pkgfile="$(find "$SRC_DIR/hostdir/binpkgs" -maxdepth 2 -type f -name "${pkg}-*.xbps" 2> /dev/null | sort | head -n 1)"
  fi
  [ -n "$pkgfile" ] || {
    src_err "Không tìm thấy gói đã build cho '$pkg' trong $SRC_DIR/hostdir/binpkgs."
    src_err "Gợi ý: xem log build phía trên hoặc chạy: cd $SRC_DIR && ./xbps-src pkg $pkg"
    return 1
  }
  repo="$(dirname "$pkgfile")"

  src_info "Đang cài gói: $pkg từ $repo"
  elevate xbps-install -y --repository="$repo" "$pkg" || {
    src_err "Cài $pkg thất bại (xbps-install)."
    src_err "Gợi ý: kiểm tra quyền sudo/doas và log phía trên."
    return 1
  }
  pnix_src_record_set "$pkg" "$ver" "$repo" || src_warn "Không ghi được record source của '$pkg'."

  if [ "$SRC_KEEP_BINPKGS" != "true" ]; then
    rm -f "$pkgfile"
    xbps-rindex -c "$repo" > /dev/null 2>&1 || true
  fi
}

# Build a package without installing it. Prints the artifact path.
_build_only() {
  local pkg="$1" ver pkgfile
  if ! [[ "$pkg" =~ ^[a-z0-9][a-z0-9+._-]*$ ]]; then
    src_err "Tên gói source không hợp lệ: $pkg"
    return 1
  fi
  src_info "Đang chuẩn bị gói: $pkg"
  ver="$(_template_version "$pkg")" || {
    src_err "Không có template cho '$pkg' trong $SRC_DIR."
    src_err "Gợi ý: kiểm tra tên gói hoặc xem: $SRC_DIR/srcpkgs/$pkg/template"
    return 1
  }
  pkgfile="$(find "$SRC_DIR/hostdir/binpkgs" -maxdepth 2 -type f -name "${pkg}-${ver}.*.xbps" 2> /dev/null | sort | head -n 1)"
  if [ -n "$pkgfile" ] && [ "$SRC_FORCE" != "1" ]; then
    src_info "Đã có sẵn $pkg ${ver}: $pkgfile"
    return 0
  fi
  src_info "Đang build gói: $pkg (${ver})..."
  if ! _xbps_src pkg "$pkg"; then
    src_err "Build $pkg thất bại."
    src_err "Gợi ý: kiểm tra kết nối mạng hoặc xem template tại: $SRC_DIR/srcpkgs/$pkg/template"
    return 1
  fi
  pkgfile="$(find "$SRC_DIR/hostdir/binpkgs" -maxdepth 2 -type f -name "${pkg}-${ver}.*.xbps" 2> /dev/null | sort | head -n 1)"
  if [ -z "$pkgfile" ]; then
    pkgfile="$(find "$SRC_DIR/hostdir/binpkgs" -maxdepth 2 -type f -name "${pkg}-*.xbps" 2> /dev/null | sort | head -n 1)"
  fi
  [ -n "$pkgfile" ] || {
    src_err "Không tìm thấy artifact cho '$pkg' trong $SRC_DIR/hostdir/binpkgs."
    return 1
  }
  src_info "Artifact: $pkgfile"
}

_clean_workspace() {
  case "$SRC_CLEAN" in
    none) ;;
    build)
      _xbps_src clean || src_warn "xbps-src clean thất bại."
      _xbps_src clean-repocache || src_warn "xbps-src clean-repocache thất bại."
      ;;
    zap)
      src_info "SRC_CLEAN=zap: xoá masterdir (lần build sau sẽ bootstrap lại)."
      _xbps_src zap || src_warn "xbps-src zap thất bại."
      ;;
    *)
      src_warn "SRC_CLEAN='$SRC_CLEAN' không hợp lệ; dùng 'build'."
      _xbps_src clean || src_warn "xbps-src clean thất bại."
      ;;
  esac
}

# ------------------------------------------------------------------------------
# 5. COMMANDS
# ------------------------------------------------------------------------------
cmd="${1:-}"
shift || true

case "$cmd" in
  build)
    [ $# -gt 0 ] || {
      src_err "build cần ít nhất một tên gói."
      exit 1
    }
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    _ensure_repo || exit 1
    _pnix_src_conf_prepare
    _ensure_masterdir || exit 1
    for pkg in "$@"; do
      _build_only "$pkg" || exit 1
    done
    _clean_workspace
    ;;
  run)
    [ $# -gt 0 ] || {
      src_err "run cần ít nhất một tên gói."
      exit 1
    }
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    _ensure_repo || exit 1
    _pnix_src_conf_prepare
    _ensure_masterdir || exit 1
    for pkg in "$@"; do
      _build_one "$pkg" || exit 1
    done
    _clean_workspace
    ;;
  status)
    [ $# -gt 0 ] || {
      src_err "status cần ít nhất một tên gói."
      exit 1
    }
    for pkg in "$@"; do
      if [ ! -x "$SRC_DIR/xbps-src" ]; then
        src_err "Không có checkout xbps-src tại $SRC_DIR."
        exit 1
      fi
      ver="$(_template_version "$pkg" || true)"
      printf 'package: %s\ntemplate: %s\ninstalled: %s\nrecord: %s\n' \
        "$pkg" "${ver:-?}" "$(_installed_version "$pkg")" "$(pnix_src_record_get "$pkg" || true)"
    done
    ;;
  clean)
    [ -x "$SRC_DIR/xbps-src" ] || exit 0
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    SRC_CLEAN=build _clean_workspace
    ;;
  purge)
    [ -x "$SRC_DIR/xbps-src" ] || exit 0
    trap '_pnix_src_cleanup' EXIT INT TERM HUP
    _pnix_src_lock || exit 1
    src_info "Đang xoá masterdir và distfiles cũ của xbps-src..."
    _xbps_src zap || src_warn "xbps-src zap thất bại."
    _xbps_src purge-distfiles || src_warn "xbps-src purge-distfiles thất bại."
    if [ "${1:-}" = "--binpkgs" ]; then
      src_info "Đang xoá binary packages cục bộ trong $SRC_DIR/hostdir/binpkgs."
      rm -rf "${SRC_DIR:?}/hostdir/binpkgs"
    fi
    rm -f "$CONF_PNIX" "$CONF_BAK"
    ;;
  conf-restore)
    _pnix_src_conf_restore
    ;;
  *)
    src_err "Lệnh không hợp lệ: $cmd"
    show_help "$(basename "$0")"
    exit 1
    ;;
esac
