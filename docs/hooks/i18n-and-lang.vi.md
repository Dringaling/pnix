<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Đa Ngôn Ngữ Cho Hook (`PNIX_HOOK_LANG` & Catalogue)

Hook của profile có thể được bản địa hóa độc lập với CLI lõi thông qua file catalogue theo profile và biến `PNIX_HOOK_LANG`.

---

## 1. Thứ tự phân giải ngôn ngữ (`pnix_hook_lang`)

- **Cú pháp:** `pnix_hook_lang`
- **Thứ tự ưu tiên (từ cao xuống thấp):**
  1. Biến môi trường `PNIX_HOOK_LANG` (ví dụ `PNIX_HOOK_LANG=vi pnix-install myprofile`)
  2. `PNIX_HOOK_LANG` trong `~/.config/pnix/config` / `.pnix.local.config`
  3. `PNIX_LANG` (biến môi trường hoặc file cấu hình)
  4. `en` (mặc định cuối cùng)
- **Mã thoát & đầu ra:** Luôn trả `0`; in mã ngôn ngữ (ví dụ `en` hoặc `vi`).

---

## 2. Quy ước đặt tên & nạp catalogue (`pnix_hook_catalog_load`)

- **Cú pháp:** `pnix_hook_catalog_load [<conf_file>]`
- **Đặt tên & vị trí file:** Đặt `<name>-hooks.<lang>.log` ngay cạnh `<name>.conf` và `<name>-hooks.sh`:
  ```
  myprofile/
  ├── myprofile.conf
  ├── myprofile-hooks.sh
  ├── myprofile-hooks.en.log
  └── myprofile-hooks.vi.log
  ```
- **Định dạng & luật lọc key:**
  - File UTF-8 dạng `key|mẫu printf` (dòng trống và dòng bắt đầu bằng `#` được bỏ qua).
  - Chỉ nạp các key bắt đầu bằng `hook.` và chỉ gồm ký tự `[A-Za-z0-9_.-]` (`_pnix_hook_load_into`).
- `pnix_hook_run` tự gọi `pnix_hook_catalog_load` trước mỗi hook; `pnix_hook_msg` cũng tự nạp lười nếu hook được `source` trực tiếp.

---

## 3. Định dạng thông điệp (`pnix_hook_msg`)

- **Cú pháp:** `pnix_hook_msg <key> <default> [printf args...]`
- **Fallback 3 tầng:**
  1. `PNIX_HOOK_MSG_CUR[$key]` (`<name>-hooks.<lang>.log`)
  2. `PNIX_HOOK_MSG_EN[$key]` (`<name>-hooks.en.log`)
  3. Chuỗi `<default>` do hook truyền vào
- **Tham số:**
  | Đối số | Bắt buộc | Mô tả |
  | --- | --- | --- |
  | `<key>` | Có | Tên key bắt đầu bằng `hook.` (ví dụ `hook.ask_enable`). |
  | `<default>` | Có | Mẫu `printf` dự phòng khi cả 2 catalogue không có `<key>`. |
  | `[printf args...]` | Không | Giá trị điền vào các `%s`. |
- **Mã thoát & đầu ra:** `0` kèm chuỗi đã định dạng trên stdout (`1` nếu `<key>` rỗng).

---

## 4. Ví dụ song ngữ hoàn chỉnh

`myprofile-hooks.en.log`:
```
hook.ask_enable|Enable %s background service?
hook.done|Configured %s for user %s.
```

`myprofile-hooks.vi.log`:
```
hook.ask_enable|Bật dịch vụ nền cho %s?
hook.done|Đã cấu hình %s cho người dùng %s.
```

`myprofile-hooks.sh`:
```bash
post_install() {
  local prompt msg
  prompt="$(pnix_hook_msg hook.ask_enable "Enable %s background service?" "$NAME")"
  if pnix_hook_confirm --default no --prompt "$prompt"; then
    msg="$(pnix_hook_msg hook.done "Configured %s for user %s." "$NAME" "$USER")"
    pnix_hook_info "$msg"
  fi
}
```
