#!/usr/bin/env bats

setup() {
  TEST_DIR="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MOCK_BIN="$BATS_TEST_TMPDIR/mock_bin"
  MOCK_HELP="$BATS_TEST_TMPDIR/mock_help"
  mkdir -p "$MOCK_BIN" "$MOCK_HELP"

  # Uu tien PATH den thu muc mock
  ORIGINAL_PATH="$PATH"
  export PATH="$MOCK_BIN:$PATH"

  unset PNIX_LANG
}

teardown() {
  export PATH="$ORIGINAL_PATH"
  rm -rf "$MOCK_BIN" "$MOCK_HELP"
}

# ------------------------------------------------------------------------------
# 1. KIỂM THỬ ELEVATE()
# ------------------------------------------------------------------------------

@test "elevate: Chay thang lenh neu la root (id -u = 0)" {
  # Mock id tra ve 0
  cat <<'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
echo 0
EOF
  chmod +x "$MOCK_BIN/id"

  source "$TEST_DIR/lib/common.sh"
  run elevate echo "hello-root"

  [ "$status" -eq 0 ]
  [ "$output" = "hello-root" ]
}

@test "elevate: Chay qua sudo neu la non-root va co sudo tren may" {
  # Mock id tra ve 1000
  cat <<'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
echo 1000
EOF
  # Mock sudo
  cat <<'EOF' > "$MOCK_BIN/sudo"
#!/usr/bin/env bash
echo "sudo_called: $*"
EOF
  chmod +x "$MOCK_BIN/id" "$MOCK_BIN/sudo"

  source "$TEST_DIR/lib/common.sh"
  run elevate mkdir -p /test/path

  [ "$status" -eq 0 ]
  [ "$output" = "sudo_called: mkdir -p /test/path" ]
}

@test "elevate: Chay qua doas neu la non-root, khong co sudo nhung co doas" {
  cat <<'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
echo 1000
EOF
  cat <<'EOF' > "$MOCK_BIN/doas"
#!/usr/bin/env bash
echo "doas_called: $*"
EOF
  chmod +x "$MOCK_BIN/id" "$MOCK_BIN/doas"
  # Dam bao sudo khong ton tai trong PATH mock
  rm -f "$MOCK_BIN/sudo"

  source "$TEST_DIR/lib/common.sh"
  run elevate rm -rf /tmp/data

  [ "$status" -eq 0 ]
  [ "$output" = "doas_called: rm -rf /tmp/data" ]
}

@test "elevate: Bao loi ro rang neu khong co ca sudo lan doas" {
  cat <<'EOF' > "$MOCK_BIN/id"
#!/usr/bin/env bash
echo 1000
EOF
  chmod +x "$MOCK_BIN/id"
  # Co tinh de PATH chi co mock_bin va cat/echo co ban, khong co sudo hay doas
  export PATH="$MOCK_BIN:/bin:/usr/bin"

  # Chi chay test nay neu may test khong co san sudo/doas toan cuc, hoac tao mock chan
  cat <<'EOF' > "$MOCK_BIN/sudo"
#!/usr/bin/env bash
exit 127
EOF
  # Fake ham command -v de bao khong thay
  source "$TEST_DIR/lib/common.sh"
  # Override kiem tra san sang
  run bash -c "
    PATH='$MOCK_BIN'
    source '$TEST_DIR/lib/common.sh'
    elevate ls
  "

  [ "$status" -ne 0 ]
  [[ "$output" =~ "sudo or doas"|"root privileges" ]]
}

# ------------------------------------------------------------------------------
# 2. KIỂM THỬ LOGGER (TIẾNG ANH)
# ------------------------------------------------------------------------------

@test "logger: log_info in dung dinh dang [INFO] ra stdout" {
  source "$TEST_DIR/lib/common.sh"
  run log_info "Application ready"

  [ "$status" -eq 0 ]
  [[ "$output" =~ ^\[INFO\]\ Application\ ready ]]
}

@test "logger: log_warn in dung dinh dang [WARN] ra stderr" {
  source "$TEST_DIR/lib/common.sh"
  
  # Bat rieng stderr
  output=$(log_warn "Cache directory missing" 2>&1 >/dev/null)
  [[ "$output" =~ ^\[WARN\]\ Cache\ directory\ missing ]]
}

@test "logger: log_err in dung dinh dang [ERROR] ra stderr" {
  source "$TEST_DIR/lib/common.sh"

  output=$(log_err "Permission denied" 2>&1 >/dev/null)
  [[ "$output" =~ ^\[ERROR\]\ Permission\ denied ]]
}

# ------------------------------------------------------------------------------
# 3. KIỂM THỬ SHOW_HELP (TEXT THUẦN & ĐA NGÔN NGỮ)
# ------------------------------------------------------------------------------

@test "show_help: Uu tien doc file theo ngon ngu PNIX_LANG" {
  echo "Huong dan tieng Viet" > "$MOCK_HELP/test-cmd.vi.help"
  echo "English manual" > "$MOCK_HELP/test-cmd.en.help"

  export PNIX_LANG="vi"
  source "$TEST_DIR/lib/common.sh"

  run show_help "$MOCK_HELP" "test-cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "Huong dan tieng Viet" ]
}

@test "show_help: Tu dong nhan ngon ngu tu LANG he thong (vi_VN -> vi)" {
  echo "Huong dan tieng Viet" > "$MOCK_HELP/test-cmd.vi.help"
  echo "English manual" > "$MOCK_HELP/test-cmd.en.help"

  export LANG="vi_VN.UTF-8"
  source "$TEST_DIR/lib/common.sh"

  run show_help "$MOCK_HELP" "test-cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "Huong dan tieng Viet" ]
}

@test "show_help: Fallback ve .en.help neu ngon ngu yeu cau khong ton tai" {
  echo "English fallback manual" > "$MOCK_HELP/test-cmd.en.help"

  export PNIX_LANG="ja"
  source "$TEST_DIR/lib/common.sh"

  run show_help "$MOCK_HELP" "test-cmd"
  [ "$status" -eq 0 ]
  [ "$output" = "English fallback manual" ]
}

@test "show_help: Bao loi ra stderr neu ca file ngon ngu lan .en.help deu thieu" {
  source "$TEST_DIR/lib/common.sh"

  run show_help "$MOCK_HELP" "non-existent-cmd"
  [ "$status" -ne 0 ]
  [[ "$output" =~ "Help documentation not found"|"No help available" ]]
}