#!/usr/bin/env bats

setup() {
  TEST_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MOCK_DIR="$BATS_TEST_TMPDIR/detect_test"
  mkdir -p "$MOCK_DIR"

  # Biến trỏ tới file os-release mock (detect.sh sẽ ưu tiên đọc biến này nếu có)
  export PNIX_OS_RELEASE_FILE="$MOCK_DIR/os-release"
  
  # Xóa sạch các biến môi trường override trước mỗi test
  unset PNIX_FORCE_DISTRO
  unset PNIX_FORCE_BACKEND
  unset PNIX_DISTRO
  unset PNIX_BACKEND
}

teardown() {
  rm -rf "$MOCK_DIR"
}

# ------------------------------------------------------------------------------
# 1. NORMAL CASES: NHẬN DIỆN DISTRO VÀ BACKEND CHUẨN
# ------------------------------------------------------------------------------

@test "detect: Nhan dien chinh xac Void Linux va backend xbps" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
NAME="voidlinux"
ID="void"
EOF

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "void" ]
  [ "$PNIX_BACKEND" = "xbps" ]
}

@test "detect: Nhan dien chinh xac Debian va backend apt" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
PRETTY_NAME="Debian GNU/Linux 12 (bookworm)"
NAME="Debian GNU/Linux"
ID=debian
EOF

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "debian" ]
  [ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: Nhan dien distro phai sinh (Linux Mint qua ID_LIKE=ubuntu/debian)" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
NAME="Linux Mint"
ID=linuxmint
ID_LIKE="ubuntu debian"
EOF

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "linuxmint" ]
  [ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: Nhan dien distro phai sinh (antiX qua ID=antix, ID_LIKE=debian)" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
ID=antix
ID_LIKE=debian
EOF

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "antix" ]
  [ "$PNIX_BACKEND" = "apt" ]
}

@test "detect: Nhan dien chinh xac Arch Linux va backend pacman" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
NAME="Arch Linux"
ID=arch
EOF

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "arch" ]
  [ "$PNIX_BACKEND" = "pacman" ]
}

# ------------------------------------------------------------------------------
# 2. EDGE & OVERRIDE CASES: BIẾN MÔI TRƯỜNG VÀ NGOẠI LỆ
# ------------------------------------------------------------------------------

@test "detect: Ghi de thanh cong qua ca hai bien PNIX_FORCE_DISTRO va PNIX_FORCE_BACKEND" {
  # Khong tao file os-release de dam bao script khong dung den file
  export PNIX_FORCE_DISTRO="custom_os"
  export PNIX_FORCE_BACKEND="custom_backend"

  source "$TEST_DIR/lib/detect.sh"
  run pnix_detect_env

  [ "$status" -eq 0 ]
  [ "$PNIX_DISTRO" = "custom_os" ]
  [ "$PNIX_BACKEND" = "custom_backend" ]
}

@test "detect: Chi ghi de PNIX_FORCE_DISTRO=void, tu dong tinh toan backend xbps" {
  export PNIX_FORCE_DISTRO="void"

  source "$TEST_DIR/lib/detect.sh"
  pnix_detect_env

  [ "$PNIX_DISTRO" = "void" ]
  [ "$PNIX_BACKEND" = "xbps" ]
}

@test "detect: Bao loi khi khong ton tai file os-release va khong co override" {
  rm -f "$PNIX_OS_RELEASE_FILE"
  export PNIX_OS_RELEASE_FILE="/duong/dan/khong/ton/tai/os-release"

  source "$TEST_DIR/lib/detect.sh"
  run pnix_detect_env

  [ "$status" -ne 0 ]
  [[ "$output" =~ "Cannot find"|"not found" ]]
}

@test "detect: Bao loi khi gap distro khong duoc ho tro" {
  cat <<'EOF' > "$PNIX_OS_RELEASE_FILE"
ID=solaris
EOF

  source "$TEST_DIR/lib/detect.sh"
  run pnix_detect_env

  [ "$status" -ne 0 ]
  [[ "$output" =~ "Unsupported distro"|"not supported" ]]
}