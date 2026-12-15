<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# Vòng đời Hook, Biến Môi Trường Hợp Đồng và Xử Lý Mã Lỗi

Tài liệu này mô tả chi tiết cả 8 lifecycle hooks được gọi qua `pnix_hook_run`, thứ tự thực thi chính xác, biến môi trường hợp đồng, và cách `pnix` xử lý khi hook trả mã thoát khác 0 (`rc != 0`).

---

## 1. Dòng thời gian thực thi

### Cài đặt & Nâng cấp (`pnix-install` -> `<backend>ix-install.sh`)

1. Kiểm tra `.conf` (chỉ text UTF-8, đủ trường bắt buộc, cờ `HOOKS`, cú pháp hook) và `pnix_state_lock`.
2. Tạo snapshot tạm trong `$PNIX_STATE_DIR/<distro>/staging/<name>/`.
3. Nếu `HOOK_PHASE=install`: chạy **`pre_install`** (`PNIX_HOOK_PHASE=install`, `PNIX_HOOK_REASON=fresh`).
   Nếu `HOOK_PHASE=upgrade`: chạy **`pre_upgrade`** (`PNIX_HOOK_PHASE=upgrade`, `PNIX_HOOK_REASON=upgrade|reinstall`).
4. Cài các stage `PRE_DEPS` (`-rN`), `SRC_DEPS` (chỉ xbps), và metapackage chính (`pnix-<token>-<NAME>`).
5. Ghi state (`pnix_record_set`).
6. Nếu nâng cấp có `PNIX_OLD_PROFILE_DIR`: chạy **`prune`** (`PNIX_HOOK_PHASE=prune`, `PNIX_HOOK_REASON=prune`).
7. Chạy **`post_install`** (cài mới) hoặc **`post_upgrade`** (nâng cấp/cài lại).
8. Dọn `OWNED_PATHS` cũ (khi nâng cấp) và commit snapshot chỉ-đọc (`installed/<name>/`).
9. Khi `EXIT` (dù thành công hay lỗi): `pnix_hook_exit_trap` chạy **`final_cleanup`**, rồi xóa `$TMP_DIR`.

### Gỡ bỏ (`pnix-remove` -> `utils/driver-remove.sh`)

1. Kiểm tra quyền sở hữu (`Case A–F`), tính toàn vẹn snapshot, và `--no-hooks`.
2. Chạy **`pre_remove`** (`PNIX_HOOK_PHASE=remove`, `PNIX_HOOK_REASON=remove`).
3. Gỡ metapackage chính và các stage `-rN` (theo thứ tự giảm dần).
4. Xóa bản ghi state (`pnix_record_del`).
5. Chạy **`post_remove`** (`PNIX_HOOK_PHASE=remove`, `PNIX_HOOK_REASON=remove`).
6. Dọn `OWNED_PATHS`, hỏi chuyển `CONFIG_PATHS` vào thùng rác, xóa snapshot và symlink (khi không còn token nào khác của profile đang cài).
7. Khi `EXIT`: `pnix_hook_exit_trap` chạy **`final_cleanup`**, rồi xóa `$TMP_DIR`.

---

## 2. Biến môi trường hợp đồng

| Biến | Có mặt trong | Giá trị / Mục đích |
| --- | --- | --- |
| `PNIX_HOOK` | Mọi hook | Tên hook đang chạy (`pre_install`, `post_install`, `pre_upgrade`, `prune`, `post_upgrade`, `pre_remove`, `post_remove`, `final_cleanup`). |
| `PNIX_HOOK_PHASE` | Mọi hook | `install`, `upgrade`, `prune`, `remove`, hoặc `cleanup`. |
| `PNIX_HOOK_REASON` | Mọi hook | `fresh`, `upgrade`, `reinstall`, `prune`, `remove`, hoặc `cleanup`. |
| `PNIX_HOOK_RESULT` | `final_cleanup` | `ok` nếu driver thoát `0`, hoặc `failed:<rc>` nếu thất bại. |
| `PNIX_CONF_FILE` | Mọi hook | Đường dẫn tuyệt đối tới file `.conf` (nằm trong `staging/` khi cài, `installed/` khi gỡ). |
| `PNIX_PROFILE_DIR` | Mọi hook | Thư mục chứa `PNIX_CONF_FILE` (đặt script phụ trợ, asset, và `-hooks.<lang>.log` tại đây). |
| `PNIX_OLD_PROFILE_DIR` | `pre_upgrade`, `prune`, `post_upgrade` | Thư mục snapshot `installed/<name>/` cũ khi nâng cấp (trống khi cài mới). |
| `PNIX_ASSUME_YES` | Mọi hook | `1` khi có `-y/--yes/--assume-yes/--no-confirm` (hoặc batch auto-yes), ngược lại `0`. |
| `PNIX_ASSUME_NO` | Mọi hook | `1` khi có `--assume-no`, ngược lại `0`. |
| `PNIX_NO_PROMPT` | Mọi hook | `1` khi chạy không tương tác (`pnix_hook_interactive` trả `1`). |

---

## 3. Ma trận xử lý mã lỗi (`rc != 0`)

| Hook | Thời điểm gọi | Cách luồng pnix chính xử lý khi trả `rc != 0` | `final_cleanup` có chạy? |
| --- | --- | --- | --- |
| `pre_install` | Trước `PRE_DEPS`, `SRC_DEPS`, gói chính | Dừng ngay lập tức (`set -e`); **chưa** cài gói nào; `pnix-install` hoàn tác đăng ký profile & `staging/`; trả mã `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_upgrade` | Trước `PRE_DEPS`, `SRC_DEPS`, gói chính (khi đã cài) | Dừng ngay lập tức; gói cũ và snapshot cũ giữ nguyên; hoàn tác `staging/`; trả mã `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `prune` | Khi nâng cấp, sau cài gói chính & `pnix_record_set`, ngay trước `post_upgrade` | Dừng trước `post_upgrade`; gói mới đã ở trong trình quản lý gói nhưng `pnix-install` **không** commit snapshot mới; trả mã `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_install` | Sau cài gói chính & `pnix_record_set` | Driver thoát `$rc`; gói vẫn đã cài trong hệ thống nhưng `pnix-install` báo lỗi và **không** commit snapshot mới (phát hiện qua `pnix-list`/`pnix-recover`). | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_upgrade` | Sau `prune` (nếu có) | Tương tự `post_install`: trả `$rc`, không commit snapshot mới. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `pre_remove` | Trong `driver-remove.sh`, trước khi gỡ gói chính & `-rN` | Hủy gỡ ngay lập tức; gói, state, symlink và `OWNED_PATHS` còn nguyên; trả mã `$rc`. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `post_remove` | Sau khi đã gỡ gói chính, `-rN` và `pnix_record_del` | Trả `$rc`; `pnix-remove` dừng bước dọn snapshot/symlink/`OWNED_PATHS` cho profile lỗi đó. | Có (`PNIX_HOOK_RESULT=failed:<rc>`) |
| `final_cleanup` | Trong `trap EXIT` của driver (`pnix_hook_exit_trap`) | Chạy với `set +e`; nếu trả `rc != 0` chỉ ghi cảnh báo (`log_warn_t`), **không bao giờ** ghi đè mã thoát gốc của driver; bị chặn prompt bởi `pnix_hook_no_prompt_guard`. | Không gọi đệ quy (`PNIX_HOOK_EXITING=1`) |

---

## 4. Tắt & Ghi đè Hook

- `HOOKS=false` trong `.conf` tắt toàn bộ hook của profile đó.
- `HOOKS_DISABLE="post_install final_cleanup"` trong `.conf` bỏ qua từng hook cụ thể (không phân biệt hoa/thường; chấp nhận `post_install()`).
- `--no-hooks` trên `pnix-install` hoặc `pnix-remove` ghi đè `HOOKS=true` trong lần chạy đó.
