cmd_list() {
  echo "==> Danh sách các profile đang kích hoạt trên hệ thống:"
  echo ""
  printf "%-20s %-10s %-8s %-40s\n" "TÊN PROFILE" "PHIÊN BẢN" "SỐ GÓI" "MÔ TẢ"
  printf "%-20s %-10s %-8s %-40s\n" "-----------" "---------" "------" "----"

  local count=0
  for conf in "${PROFILES_DIR}"/*.conf; do
    [ -e "$conf" ] || continue

    NAME=""
    VERSION=""
    DESC=""
    DEPS=""
    
    # shellcheck source=/dev/null
    . "$conf" 2>/dev/null || true

    [ -z "$NAME" ] && NAME="$(basename "$conf" .conf)"
    
    # Đếm số lượng dependencies được khai báo trong DEPS
    local dep_count=0
    if [ -n "${DEPS:-}" ]; then
      dep_count=$(printf '%s\n' "$DEPS" | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' | wc -w)
    fi

    printf "%-20s %-10s %-8s %-40s\n" \
      "$NAME" \
      "${VERSION:-1.0}" \
      "$dep_count" \
      "${DESC:-Chưa có mô tả}"

    count=$((count + 1))
  done

  echo ""
  if [ "$count" -eq 0 ]; then
    echo "  (Chưa có profile nào được kích hoạt)"
  else
    echo "Tổng cộng: $count profile đang hoạt động."
  fi
}