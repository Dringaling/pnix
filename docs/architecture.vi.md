<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](architecture.en.md) | **Tiếng Việt**

# Kiến trúc kỹ thuật & Chi tiết lõi pnix

> Phần lõi `pnix` cố tình giữ cho thật đơn giản — toàn bộ sức mạnh và giá trị nằm ở kho profile.

Tài liệu này lưu các chi tiết kỹ thuật trọng tâm đằng sau [`ROADMAP.vi.md`](../ROADMAP.vi.md): cách `pnix` trao quyền quản lý gói về trình quản lý gói của distro, vì sao phần lõi luôn giữ tối giản, và chi tiết lộ trình chuyển đổi kỹ thuật từ `v1.0` (Bash) sang `v2.0` (Go + TOML) và `v3.0` (TUI thuần Go).

---

## 1. Triết lý thiết kế phần lõi

`pnix` chọn để phần lõi đơn giản đến mức nhàm chán: đủ gọn để đọc hiểu trong một buổi, đủ chắc để không làm hỏng máy. Công cụ chỉ là cái khung kết nối ai cũng làm được; thứ người dùng thực sự cần là phần mềm cài xong dùng được ngay. Vì vậy, phần lõi sẽ luôn bị ghìm ở mức tối giản, để gần như toàn bộ công sức được dồn vào việc nuôi dưỡng kho `pnix-profiles`.

### Các bất biến kiến trúc

Dù phần lõi viết bằng Bash (`v1.0`) hay Go (`v2.0+`), các hợp đồng sau không bao giờ thay đổi:

- **Profile khai báo bằng văn bản thuần:** Danh sách gói, kho phần mềm và metadata luôn là văn bản dễ đọc, dễ diff (`.conf` ở `v1.0`, `.toml` ở `v2.0+`).
- **Hook Bash tách biệt (`-hooks.sh`):** Tự động hóa vòng đời luôn nằm ở file shell độc lập để giữ tô màu cú pháp trong trình soạn thảo và kiểm tra được bằng `shellcheck`, `shfmt`.
- **Trình quản lý gói gốc nắm quyền sở hữu:** Mỗi profile được đóng thành metapackage thật (`pnix-<token>-<NAME>`) do `xbps` (`xbps-create`/`xbps-src`), `apt` (`equivs-build`) hoặc `pacman` (`makepkg`) quản lý.
- **Không bao giờ xóa đệ quy:** `pnix-remove` chỉ gỡ metapackage đại diện cho profile (và các gói phụ `-rN`) — tuyệt đối không truyền `-R`/`-Rs`/`-Rns` hay `autoremove`. Dọn gói mồ côi chỉ chạy tường minh qua `pnix-gc`.
- **Không daemon, không khóa hệ sinh thái:** Không tiến trình nền, không kho gói riêng, không lớp container. Khi gỡ bỏ `pnix`, toàn bộ phần mềm đã cài vẫn hoạt động bình thường.
- **Thực thi minh bạch & dễ tự biên dịch lại:** Ngay cả khi phần lõi chuyển sang Go ở `v2.0+`, `pnix` vẫn không bao giờ trở thành hộp đen: luôn hiển thị rõ câu lệnh gốc và hook sắp chạy (`--dry-run` / verbose), còn phần lõi đủ nhỏ và đơn giản để đọc hiểu nhanh — đi kèm một profile `pnix-dev` chứa sẵn bộ công cụ cần thiết giúp bạn sửa thẳng mã nguồn Go và biên dịch lại chỉ trong vài giây.

---

## 2. Chi tiết tiến hóa phần lõi (`v1.0` → `v2.0` → `v3.0`)

### `v1.0` — Lõi Bash
- Các lệnh frontend (`bin/pnix-*`) giữ trung lập hoàn toàn với backend và ủy thác thao tác gói cho `drivers/{xbps,apt,pacman}/`.
- Profile dùng file `.conf` (nạp qua shell) kết hợp `-hooks.sh` tùy chọn.
- Giao diện tương tác dùng `fzf` và `gum` ghim SHA-256 trong `vendor/`, tự hạ về CLI phẳng khi không có TTY (`--plain`, `PNIX_NO_PROMPT=1`).
- Trạng thái đã cài lưu theo distro trong `~/.local/state/pnix/` kèm snapshot có mã hash (`pnix-recover` dựng lại khi thiếu/hỏng).

### `v2.0` — Kiến trúc lai Go + Bash & Profile TOML
- **File thực thi tĩnh (`CGO_ENABLED=0`):** Điều phối CLI, kiểm tra hash snapshot, đồng bộ 3 chiều và gọi driver chuyển sang Go biên dịch tĩnh, chạy thẳng trên cả máy `glibc` lẫn `musl` tối giản không cần runtime ngoài.
- **Giải mã TOML không chạy mã (*zero-execution parsing*):** Chuyển metadata từ `.conf` sang `.toml` để việc duyệt, tìm kiếm và xem trước profile không bao giờ phải chạy mã shell.
- **Chuyển đổi tự động:** Tích hợp sẵn công cụ `.conf` → `.toml` để toàn bộ profile từ `v1.0` nâng cấp tự động không cần sửa tay.
- **Cô lập phạm vi:** `-hooks.sh` giữ nguyên thuần Bash, và tạm giữ `fzf`/`gum` trong `v2.0` để tách bạch chuyển lõi khỏi viết lại TUI.

### `v3.0` *(Dài hạn / Tùy chọn)* — TUI thuần Go & Một file thực thi duy nhất
*Chỉ cân nhắc rất lâu về sau, khi kho `pnix-profiles` đã lớn và ổn định.*

- Thay thế việc gọi `fzf` và `gum` ngoài bằng giao diện TUI thuần Go (như Bubble Tea / Lip Gloss) chạy trong một tiến trình duy nhất, loại bỏ chi phí mở subshell.
- Gỡ bỏ các binary TUI trong `vendor/`, thu gọn thành đúng một file thực thi tĩnh duy nhất đi kèm kho profile và hook văn bản thuần.

---

## 3. Phân tách kho mã nguồn

`pnix` tách riêng phần lõi, kho profile cộng đồng và công cụ đóng gói phát hành thành 3 repository Git SHA-256:

| Repository | Vai trò |
| --- | --- |
| [`pnix`](https://github.com/Dringaling/pnix) (`pnix-cores`) | Lệnh CLI frontend, driver backend, thư viện dùng chung, đa ngôn ngữ (`lang/`), test, tài liệu. |
| [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) | Dữ liệu profile upstream chỉ đọc (`cached_profiles/`), template (`templates/`), catalog tìm kiếm & gợi ý (`catalog/`). |
| [`pnix-installer`](https://github.com/Dringaling/pnix-installer) | Trình đóng gói tarball tái lập (`build-release.sh`), `vendor-lock.tsv`, và script cài 1 dòng (`pnix-install.sh`). |
