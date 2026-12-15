<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Tham chiếu UI API: Nhóm Tương Tác & Kiểm Tra Cờ

Mọi hàm dưới đây nằm trong `utils/hook.sh`. Hook **bắt buộc** gọi `pnix_hook_*` thay vì gọi trực tiếp `pnix_ui_*`, `gum`, hoặc `fzf`.

---

## 1. `pnix_hook_interactive`

- **Cú pháp:** `pnix_hook_interactive`
- **Chức năng:** Kiểm tra phiên hiện tại có cho phép hỏi tương tác hay không.
- **Tham số:** Không có.
- **Mã thoát & đầu ra:** Trả `0` khi `PNIX_NO_PROMPT != 1` và (`PNIX_ASSUME_TTY=1` hoặc cả stdin/stdout đều là TTY `-t 0 && -t 1`). Ngược lại trả `1`. Không in stdout.
- **Ví dụ:**
  ```bash
  if pnix_hook_interactive; then
    choice="$(pnix_hook_menu --header "Chọn chế độ:" "nhanh" "an toàn" || true)"
  fi
  ```

---

## 2. `pnix_hook_assume_yes` & `pnix_hook_assume_no`

- **Cú pháp:** `pnix_hook_assume_yes` / `pnix_hook_assume_no`
- **Chức năng:** Kiểm tra cờ `-y/--yes/--assume-yes/--no-confirm` (`PNIX_ASSUME_YES=1`) và `--assume-no` (`PNIX_ASSUME_NO=1`) từ frontend.
- **Tham số:** Không có.
- **Mã thoát & đầu ra:** Trả `0` nếu cờ bằng `1`, ngược lại `1`. Không in stdout.
- **Ví dụ:**
  ```bash
  if pnix_hook_assume_no; then
    pnix_hook_info "Bỏ qua cấu hình tùy chọn (--assume-no)."
    return 0
  fi
  ```

---

## 3. `pnix_hook_confirm`

- **Cú pháp:** `pnix_hook_confirm [--prompt <text>] [--default yes|no] [--plain] [--] [<prompt>]`
- **Chức năng:** Hỏi xác nhận yes/no qua `gum confirm` (hoặc `[y/N]` / `[Y/n]` ở chế độ plain). Ưu tiên `PNIX_ASSUME_NO=1` (luôn `1`), rồi `PNIX_ASSUME_YES=1` (luôn `0`), rồi guard trong `final_cleanup` (ép `PNIX_NO_PROMPT=1` để trả mặc định an toàn).
- **Tham số:**
  | Cờ / Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `--prompt <text>` | `""` | Không | Nội dung câu hỏi (có thể truyền dạng positional). |
  | `--default yes\|no` | `no` | Không | Giá trị mặc định khi bấm Enter hoặc chạy non-interactive. |
  | `--plain` | tắt | Không | Ép dùng `[y/N]` / `[Y/n]` thuần không qua `gum`. |
- **Mã thoát & đầu ra:** `0` = có, `1` = không. Không in ra stdout.
- **Ví dụ:**
  ```bash
  if pnix_hook_confirm --default no --prompt "Bật dịch vụ hệ thống?"; then
    sudo ln -sfn /etc/sv/foo /var/service/foo
  fi
  ```

---

## 4. `pnix_hook_ask`

- **Cú pháp:** `pnix_hook_ask [--prompt <text>] [--default <value>] [--plain] [--]`
- **Chức năng:** Nhập một dòng văn bản qua `gum input` (hoặc `read` thuần). Trong `final_cleanup`, tự ép `PNIX_NO_PROMPT=1` để không treo và trả `--default`.
- **Tham số:**
  | Cờ | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `--prompt <text>` | `""` | Không | Nhãn gợi ý nhập liệu. |
  | `--default <value>` | `""` | Không | Giá trị trả về khi non-interactive hoặc khi người dùng để trống. |
  | `--plain` | tắt | Không | Bỏ qua `gum input`, đọc trực tiếp từ stdin/TTY. |
- **Mã thoát & đầu ra:** `0` kèm chuỗi nhập (hoặc `--default`) trên stdout; `1` nếu hủy hoặc rỗng ở non-interactive khi không có `--default`.
- **Ví dụ:**
  ```bash
  port="$(pnix_hook_ask --prompt "Cổng lắng nghe:" --default "8080" || true)"
  [ -n "$port" ] || port="8080"
  ```

---

## 5. `pnix_hook_menu`

- **Cú pháp:** `pnix_hook_menu [--multi] [--header <text>] [--height <n>] [--plain] [--tool gum|fzf] [--] <item>...`
- **Chức năng:** Hiện menu chọn một hoặc nhiều mục qua `gum choose` (hoặc `fzf` / danh sách đánh số). Trả `1` ngay nếu `pnix_hook_interactive` sai. Có thể truyền lựa chọn qua đối số hoặc stdin.
- **Tham số:**
  | Cờ / Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `--multi` | tắt | Không | Cho phép chọn nhiều mục. |
  | `--header <text>` | `""` | Không | Tiêu đề phía trên menu. |
  | `--height <n>` | tự động | Không | Chiều cao menu. |
  | `--plain` | tắt | Không | Ép dùng danh sách đánh số thuần. |
  | `--tool gum\|fzf` | `gum` | Không | Công cụ ưu tiên (bị ghi đè nếu `PNIX_UI=fzf`). |
  | `<item>...` | stdin | Không | Các mục chọn. |
- **Mã thoát & đầu ra:** `0` kèm dòng đã chọn trên stdout; `1` khi hủy hoặc non-interactive (luôn bọc `|| true` dưới `set -e`).
- **Ví dụ:**
  ```bash
  mode="$(pnix_hook_menu --header "Chọn kiểu SSH:" "Tailscale" "OpenSSH" || true)"
  case "$mode" in
    Tailscale) pnix_hook_info "Dùng Tailscale SSH" ;;
    OpenSSH) pnix_hook_info "Dùng OpenSSH" ;;
  esac
  ```

---

## 6. `pnix_hook_pick`

- **Cú pháp:** `pnix_hook_pick [--multi] [--prompt <text>] [--query <text>] [--preview <cmd>] [--delimiter <char>] [--with-nth <spec>] [--header <text>] [--height <n>] [--plain] [--] <item>...`
- **Chức năng:** Mở picker tìm kiếm `fzf` (hoặc `--plain` khi `PNIX_UI=plain`). Trả `1` ngay nếu `pnix_hook_interactive` sai. Đọc danh sách từ đối số hoặc stdin.
- **Tham số:**
  | Cờ / Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `--multi` | tắt | Không | Cho phép chọn nhiều dòng (`Tab` / `Ctrl+A`). |
  | `--prompt <text>` | `""` | Không | Chuỗi prompt của `fzf`. |
  | `--query <text>` | `""` | Không | Từ khóa tìm kiếm ban đầu. |
  | `--preview <cmd>` | `""` | Không | Lệnh preview cho `fzf --preview`. |
  | `--delimiter <char>` | `""` | Không | Ký tự tách cột (`fzf -d`). |
  | `--with-nth <spec>` | `""` | Không | Cột hiển thị (`fzf --with-nth`). |
  | `--header <text>` | `""` | Không | Dòng tiêu đề phía trên danh sách. |
  | `--height <n>` | `40%` | Không | Chiều cao picker. |
  | `--plain` | tắt | Không | Fallback danh sách đánh số thuần. |
- **Mã thoát & đầu ra:** `0` kèm dòng đã chọn trên stdout; `1` khi hủy (`Esc`) hoặc non-interactive (luôn bọc `|| true`).
- **Ví dụ:**
  ```bash
  picked="$(pnix_hook_pick --multi --header "Chọn plugin:" "git" "docker" "fzf" || true)"
  for p in $picked; do
    pnix_hook_info "Đã chọn plugin: $p"
  done
  ```
