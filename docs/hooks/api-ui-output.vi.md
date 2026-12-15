<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Tham chiếu UI API: Hiển Thị, Banner & Spinner

Mọi hàm dưới đây nằm trong `utils/hook.sh`.

---

## 1. `pnix_hook_banner`

- **Cú pháp:** `pnix_hook_banner <title> [<subtitle>]`
- **Chức năng:** Hiển thị banner đóng khung bằng `gum style` (theme SLS08) trên TTY tương tác, hoặc in `<title>: <subtitle>` ở chế độ plain. Không làm gì khi `PNIX_NO_PROMPT=1` hoặc `<title>` rỗng.
- **Tham số:**
  | Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `<title>` | `""` | Có | Tiêu đề chính của banner. |
  | `<subtitle>` | `""` | Không | Dòng phụ tùy chọn. |
- **Mã thoát & đầu ra:** `0`.
- **Ví dụ:**
  ```bash
  pnix_hook_banner "Cài đặt WPS Office" "Đang cấu hình MIME override"
  ```

---

## 2. `pnix_hook_ok` & `pnix_hook_err`

- **Cú pháp:** `pnix_hook_ok <message>` / `pnix_hook_err <message>`
- **Chức năng:** In hộp trạng thái `OK` hoặc `ERROR` qua `gum style` (hoặc `[OK]`/`[ERROR]` thuần khi `PNIX_NO_PROMPT=1` hoặc `PNIX_UI=plain`).
- **Tham số:**
  | Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `<message>` | `""` | Có | Nội dung thông báo trạng thái. |
- **Mã thoát & đầu ra:** `0`.
- **Ví dụ:**
  ```bash
  pnix_hook_ok "Đã áp dụng MIME override."
  pnix_hook_err "Cập nhật desktop database thất bại."
  ```

---

## 3. `pnix_hook_info`, `pnix_hook_warn` & `pnix_hook_error`

- **Cú pháp:** `pnix_hook_info <text...>` / `pnix_hook_warn <text...>` / `pnix_hook_error <text...>`
- **Chức năng:** Ghi log `[INFO]`, `[WARN]`, `[ERROR]` qua `utils/msg.sh` (`msg.hook_text`), giữ đồng bộ tiền tố và luồng xuất (`[WARN]`/`[ERROR]` ra stderr).
- **Tham số:**
  | Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `<text...>` | `""` | Có | Nội dung thông báo (thường lấy từ `pnix_hook_msg`). |
- **Mã thoát & đầu ra:** `0`.
- **Ví dụ:**
  ```bash
  pnix_hook_info "$(pnix_hook_msg hook.done "Đã cấu hình %s." "$NAME")"
  pnix_hook_warn "Không tìm thấy công cụ tùy chọn; bỏ qua."
  ```

---

## 4. `pnix_hook_spin`

- **Cú pháp:** `pnix_hook_spin [--log <path>] [--tail <lines>] [--plain] [--title <text>] [--] <cmd> [args...]`
- **Chức năng:** Bọc lệnh chạy lâu không tương tác trong `pnix_ui_spin` (`gum spin` + live log tail trên TTY, hoặc plain runner), trả về đúng mã thoát của lệnh.
- **QUY TẮC BẮT BUỘC:** Hook nên dùng `sudo` (không gọi hàm nội bộ `elevate`), và **không bao giờ** bọc `sudo`/`doas` trong `pnix_hook_spin` — `gum spin` nuốt stdin làm hỏng prompt nhập mật khẩu! Hãy gọi `sudo ...` trực tiếp.
- **Tham số:**
  | Cờ / Đối số | Mặc định | Bắt buộc | Mô tả |
  | --- | --- | --- | --- |
  | `--log <path>` | tự động | Không | Đường dẫn file log lưu output lệnh. |
  | `--tail <lines>` | tự động | Không | Số dòng tail trực tiếp (`Ctrl+O`). |
  | `--plain` | tắt | Không | Tắt spinner, in thẳng output. |
  | `<title>` | `""` | Không | Chuỗi tiêu đề đầu tiên cạnh spinner. |
  | `<cmd> [args...]` | — | Có | Lệnh cần thực thi. |
- **Mã thoát & đầu ra:** Trả về mã thoát của `<cmd>` (`1` nếu thiếu `<cmd>`).
- **Ví dụ:**
  ```bash
  pnix_hook_spin "Đang cập nhật cache font..." -- fc-cache -f
  ```
