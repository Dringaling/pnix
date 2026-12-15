<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Hướng Dẫn Viết Profile Hooks (`-hooks.sh`)

Profile có thể kèm file `<name>-hooks.sh` đặt cạnh `<name>.conf` để chạy các bước thiết lập, di trú hoặc dọn dẹp theo vòng đời. Hook được `source` trực tiếp trong tiến trình driver và **bắt buộc** dùng lớp facade `pnix_hook_*` trong `utils/hook.sh`, không gọi thẳng `pnix_ui_*`, `gum`, `fzf`, hay `log_*_t`.

---

## Tài Liệu Tham Chiếu Chi Tiết

- [Vòng đời Hook, Biến Môi Trường Hợp Đồng và Xử Lý Mã Lỗi](hooks/lifecycle-and-errors.vi.md)
- [UI API: Nhóm Tương Tác & Cờ (`confirm`, `ask`, `menu`, `pick`, `interactive`, `assume_*`)](hooks/api-ui-prompts.vi.md)
- [UI API: Hiển Thị, Banner & Spinner (`banner`, `ok`, `err`, `info`, `warn`, `error`, `spin`)](hooks/api-ui-output.vi.md)
- [Đa Ngôn Ngữ Cho Hook (`PNIX_HOOK_LANG` & `<name>-hooks.<lang>.log`)](hooks/i18n-and-lang.vi.md)

---

## 1. Trường Cấu Hình & Cờ CLI

- `HOOKS=true` (mặc định) / `HOOKS=false`: bật hoặc tắt toàn bộ hook của profile (`--no-hooks` ghi đè `HOOKS=true`).
- `HOOKS_DISABLE="post_install final_cleanup"`: bỏ qua từng hook cụ thể (không phân biệt hoa/thường).
- `OWNED_PATHS`: file thường hoặc symlink dưới `$HOME` do profile sở hữu (tự dọn khi gỡ hoặc nâng cấp).
- `CONFIG_PATHS` & `REMOVE_CONFIG_PROMPT`: đường dẫn cấu hình người dùng hỏi chuyển vào thùng rác khi gỡ.
- `NOTES`: ghi chú hiển thị trong hộp tóm tắt sau khi cài.

---

## 2. Dòng Thời Gian & Xử Lý Mã Lỗi (`rc != 0`)

| Hook | Thời điểm gọi | Xử lý khi trả `rc != 0` | `final_cleanup` có chạy? |
| --- | --- | --- | --- |
| `pre_install` | Trước `PRE_DEPS`, `SRC_DEPS` và gói chính | Dừng ngay lập tức; chưa cài gói nào; hoàn tác đăng ký & `staging/`; trả `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_upgrade` | Trước `PRE_DEPS`, `SRC_DEPS` và gói chính (khi đã cài) | Dừng ngay lập tức; gói cũ & snapshot cũ giữ nguyên; hoàn tác `staging/`; trả `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `prune` | Khi nâng cấp, sau cài gói chính & `pnix_record_set`, trước `post_upgrade` (cần `PNIX_OLD_PROFILE_DIR`) | Dừng trước `post_upgrade`; gói mới đã cài nhưng **không** commit snapshot mới; trả `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_install` | Sau cài gói chính & `pnix_record_set` | Driver thoát `$rc`; gói vẫn đã cài nhưng **không** commit snapshot mới. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_upgrade` | Sau `prune` (nếu có) | Tương tự `post_install`: trả `$rc`, không commit snapshot mới. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_remove` | Trước khi gỡ gói chính & `-rN` | Hủy gỡ ngay; gói, state, symlink & `OWNED_PATHS` còn nguyên; trả `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_remove` | Sau khi gỡ gói chính, `-rN` & `pnix_record_del` | Trả `$rc`; `pnix-remove` dừng bước dọn snapshot/symlink/`OWNED_PATHS` cho profile đó. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `final_cleanup` | Trong `trap EXIT` (`pnix_hook_exit_trap`) | Chạy với `set +e`; lỗi chỉ cảnh báo, **không bao giờ** đổi mã thoát driver. Bị chặn prompt. | Không gọi đệ quy |

Xem [Vòng đời & Xử Lý Mã Lỗi](hooks/lifecycle-and-errors.vi.md) để biết chi tiết đầy đủ và toàn bộ biến `PNIX_HOOK_*`.

---

## 3. Đa Ngôn Ngữ (`PNIX_HOOK_LANG`)

Ngôn ngữ hook phân giải theo thứ tự: `PNIX_HOOK_LANG` (env) > `PNIX_HOOK_LANG` (`~/.config/pnix/config`) > `PNIX_LANG` > `en`. Đặt file `<name>-hooks.<lang>.log` (`hook.<key>|<mẫu printf>`) cạnh `<name>.conf` và định dạng chuỗi bằng `pnix_hook_msg <key> <default> [args...]`. Xem [Hướng Dẫn i18n Cho Hook](hooks/i18n-and-lang.vi.md).

---

## 4. Mục Lục API `pnix_hook_*`

| Hàm | Mục đích | Tài liệu |
| --- | --- | --- |
| `pnix_hook_confirm` | Hỏi yes/no, tôn trọng `--assume-no` / `-y` | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_ask` | Nhập văn bản 1 dòng kèm `--default` | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_menu` | Menu chọn đơn/đa qua `gum choose` / `fzf` | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_pick` | Picker tìm kiếm `fzf` / plain | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_interactive` | Kiểm tra phiên có cho phép tương tác không | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_assume_yes` | Kiểm tra `PNIX_ASSUME_YES=1` | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_assume_no` | Kiểm tra `PNIX_ASSUME_NO=1` | [Tương tác](hooks/api-ui-prompts.vi.md) |
| `pnix_hook_banner` | Vẽ banner đóng khung | [Hiển thị](hooks/api-ui-output.vi.md) |
| `pnix_hook_ok` / `pnix_hook_err` | Hộp trạng thái `OK` / `ERROR` | [Hiển thị](hooks/api-ui-output.vi.md) |
| `pnix_hook_info` / `pnix_hook_warn` / `pnix_hook_error` | Ghi log `[INFO]` / `[WARN]` / `[ERROR]` đồng bộ | [Hiển thị](hooks/api-ui-output.vi.md) |
| `pnix_hook_spin` | Spinner + live tail (**không** bọc `sudo`/`doas`) | [Hiển thị](hooks/api-ui-output.vi.md) |
| `pnix_hook_lang` | Lấy mã ngôn ngữ hook đang dùng | [Đa ngôn ngữ](hooks/i18n-and-lang.vi.md) |
| `pnix_hook_catalog_load` | Nạp `<name>-hooks.<lang>.log` | [Đa ngôn ngữ](hooks/i18n-and-lang.vi.md) |
| `pnix_hook_msg` | Định dạng thông điệp với fallback 3 tầng | [Đa ngôn ngữ](hooks/i18n-and-lang.vi.md) |

---

## 5. Ví Dụ Hoàn Chỉnh (`myapp-hooks.sh`)

```bash
post_install() {
  pnix_hook_banner "myapp" "Hoàn tất thiết lập người dùng"
  if pnix_hook_confirm --default no --prompt "$(pnix_hook_msg hook.enable "Bật %s?" "$NAME")"; then
    pnix_hook_spin "Đang làm mới desktop database..." -- update-desktop-database "$HOME/.local/share/applications"
    pnix_hook_ok "Thiết lập myapp hoàn tất."
  fi
}

final_cleanup() {
  pnix_hook_info "Kết thúc với trạng thái: ${PNIX_HOOK_RESULT:-ok}"
}
```
