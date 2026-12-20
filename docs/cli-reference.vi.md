<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](cli-reference.en.md) | **Tiếng Việt**

# Danh mục đầy đủ 20 lệnh CLI & Scripting

Người dùng hằng ngày chỉ cần `pnix-flow` và `pnix-list` (cùng lệnh `pnix` để mở nhanh hướng dẫn). Phía sau giao diện tương tác, `pnix` cung cấp **20 lệnh chuyên biệt** để power user, người tạo profile và các script tự động gọi trực tiếp từng bước. Chạy `<lệnh> -h` để xem chi tiết tùy chọn từng lệnh.

---

## 1. Nhóm lệnh tương tác chính

| Lệnh | Phạm vi | Chức năng |
| --- | --- | --- |
| `pnix` | Đọc hướng dẫn & mở nhanh lệnh | Hiển thị `README.<lang>.md` (`PNIX_LANG`, tự rơi về `README.md`; hỗ trợ `--lang`, `--plain`). Trên TTY (không `--plain`), khi đóng tài liệu sẽ mở menu `fzf` gợi ý lệnh. |
| `pnix-flow` | Tìm kiếm, tạo mới & cài hàng loạt | Phiên tương tác trọn gói: tìm trên profile/catalog/kho gói, gom gói nháp, tạo/cập nhật profile và cài đặt một lần. |
| `pnix-list` | Profile trên máy & gói đã cài | Duyệt danh sách profiles và `pnix metapackage` đã cài (hiển thị theo `views.tsv` trên TTY kèm lazy `fzf_preview`, scroll bằng `Ctrl+U/D` / `Alt+↑↓`, menu ngữ cảnh `Cài`/`Cập nhật`/`Cài lại (--force)`/`Sửa`/`Khôi phục`/`Gỡ`/`Archive`/`gc-token`; 6 trường hợp sở hữu `A/F/B/E/C/D` + `no-meta`; hỗ trợ `--scope`, `--source`, `--state`, `--long`, `--details`, `--installed`, `--all-tokens`, `--pkg-names`, `--action`, `--plain`). |

---

## 2. Nhóm lệnh thực thi cốt lõi

Các lệnh trực tiếp khi bạn muốn chạy riêng từng bước hoặc gọi trong script:

| Lệnh | Chức năng |
| --- | --- |
| `pnix-search <từ khóa>` | Tìm trên toàn bộ profile & catalog (`<distro>-{profiles,official,community}.tsv`) và kho gói trực tiếp qua `libexec/pnix-core` (`--scope`, `--source`, `--state`, `--repo`, `--explain`, `--explain-score`, `--no-map`, `--plain`). |
| `pnix-install <tên...>` | Kiểm tra, giải quyết `PRE_DEP_PROFILES` / `PRE_DEPS` / `SRC_DEPS` / `VUP_DEPS`, tạo gói `pnix metapackage` và cài một hoặc nhiều profile (`-a/--all`, `-u/--update`, `-f/--force`, `--overwrite`, `--no-hooks`). Cờ riêng của backend đặt sau `--` (chạy `pnix-install -h` để xem luôn trợ giúp nối chuỗi của backend). |
| `pnix-remove <tên...>` | Gỡ metapackage của một hoặc nhiều profile mà không xóa đệ quy gói phụ thuộc (`-f/--force`, `-u` đưa local profile vào `unused/`, `--gc`, `--token <HEX>`). |
| `pnix-gc` | Dọn symlink hỏng, pnix metapackage không được enabled profile, snapshot thừa (`--prune`), các profile trong `local/unused/` và orphan package của backend (`--force` chỉ dọn token cũ cùng UID, `--token <HEX>` dọn đích danh); dùng `pnix-core gc-scan` để bảo vệ đếm tham chiếu `PRE_DEP_PROFILES`. |
| `pnix-recover <tên>` | Dựng lại snapshot đã cài bị thiếu hoặc hỏng (`--all`, `--token <HEX>`, `--dry-run`, `--yes`) hoặc xoay ownership token (`--rotate-token`, `--from-token <HEX>`). |
| `pnix-init [tên]` | Khởi tạo workspace và tạo profile mới từ template của distro (`--full`, `--min`, `-t`, `-d`, `-v` quét Python venv). |
| `pnix-edit [tên]` | Chọn (trên TTY), fork (nếu là upstream) và sửa `<tên>.conf` / `<tên>-hooks.sh` kèm kiểm tra cú pháp (`bash -n`) và hỏi cài ngay (`--no-install`). |
| `pnix-why <gói>` | Truy vết gói thuộc profile nào đang bật (và báo rõ nếu đang được giữ bởi user/token pnix khác qua `.meta`). |

---

## 3. Nhóm lệnh hỗ trợ & thao tác lẻ

Hữu ích khi viết script chỉnh sửa profile, gợi ý gói hoặc quản lý giỏ hàng:

| Lệnh | Chức năng |
| --- | --- |
| `pnix-add-profile` | Lệnh rút gọn để thêm gói vào profile hiện có (gọi `pnix-update-profile` ở chế độ merge). |
| `pnix-create-profile` | Tạo profile trực tiếp từ danh sách gói hoặc file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Gộp hoặc thay thế (`--replace`) danh sách gói trong `DEPS` (tự tạo bản sao lưu `.bak`). |
| `pnix-select` | Duyệt profiles & packages từ catalog (hỗ trợ `--scope`, `--source`, `--state`, `--plain`) để chọn profile  cài hoặc packages để sửa/tạo/thay đổi vào một profile/bản nháp. |
| `pnix-recommend [tên]` | Gợi ý profile và gói liên quan từ `catalog/<distro>-recommend.tsv` (hỗ trợ `target_kind=tag`) kết hợp độ tương đồng tag (mở picker trên TTY nếu bỏ trống tên). |
| `pnix-cart` | Xem, dọn, xóa hoặc đặt lại giỏ profile đã lưu của `pnix-flow`. |

---

## 4. Nhóm lệnh cập nhật, đồng bộ & đóng góp

| Lệnh | Chức năng |
| --- | --- |
| `pnix-update` | Cập nhật `pnix-cores` và `pnix-profiles` (Git fast-forward hoặc tarball release có rollback) và mở `pnix-profile-sync` khi có thay đổi upstream. |
| `pnix-profile-sync` | So sánh 3 chiều giữa bản fork local và upstream theo chế độ tương tác hoặc qua `--check`, `--diff`, `--take-upstream` (có sao lưu tự động). |
| `pnix-contribute` | Kiểm tra hợp lệ và gửi profile local đóng góp lên upstream qua trình hướng dẫn 5 bước trên TTY hoặc CLI thuần (`--no-wizard`). |

---

## 5. Chạy tự động (Scripting) & quy ước an toàn

`pnix` dùng menu tương tác trên TTY và tự hạ về chế độ văn bản thuần ổn định khi chạy trong script hoặc CI:

- **Mặc định xác nhận an toàn:** Mọi câu hỏi xác nhận dùng `[y/N]` và mặc định **Không** (trừ trường hợp update-only `[Y/n]` khi tương tác). Khi không có TTY hoặc bật `PNIX_NO_PROMPT=1`, lệnh luôn chọn mặc định an toàn, không bao giờ tự đồng ý.
- **Cờ ghi đè tường minh:** `-y` / `--yes` / `--assume-yes` / `--no-confirm` để đồng ý; `--assume-no` luôn thắng các cờ đồng ý.
- **Đầu ra văn bản thuần:** Dùng `--plain` (hoặc `PNIX_UI=plain`) để tắt giao diện `fzf`/`gum` và in bảng phẳng.
- **Snapshot & khôi phục:** Mọi profile đã cài được lưu snapshot kèm mã hash kiểm tra trong `~/.local/state/pnix/`. Nếu thiếu hoặc hỏng, kiểm tra và khôi phục bằng `pnix-recover --all --dry-run` rồi `pnix-recover --all`.
- **Tùy chỉnh cột hiển thị & preview (`views.tsv`):** Chạy `make reconfig-views` (hoặc `scripts/reconfig-views.sh`) để tạo `~/.config/pnix/views.tsv` từ bản mẫu mặc định nếu chưa có (không ghi đè file đã sửa), mở bằng `PNIX_EDITOR`, và kiểm tra tự động chế độ (`fzf_list`, `fzf_preview`, `plain`, `plain_long`) cùng tên cột qua `libexec/pnix-core`.
- **Biến môi trường:** Xem danh sách đầy đủ tại [`tests/ENVIRONMENT.md`](../tests/ENVIRONMENT.md).
