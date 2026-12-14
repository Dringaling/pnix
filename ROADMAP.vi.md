<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](ROADMAP.md) | **Tiếng Việt**

# Lộ trình phát triển (Roadmap) & Non-Goals của pnix

> Phần lõi `pnix` cố tình giữ cho thật đơn giản — toàn bộ sức mạnh và giá trị nằm ở kho profile.

`pnix` được thiết kế theo tư duy **phần mềm có điểm dừng (finishable software)**: thực dụng, minh bạch, dễ dùng với người phổ thông và đủ gọn để duy trì bền vững 5–10 năm mà không phình to tính năng.

---

## 1. Triết lý & Trọng tâm: Nuôi dưỡng kho `pnix-profiles`

`pnix` chọn để phần lõi đơn giản đến mức nhàm chán: đủ gọn để đọc hiểu trong một buổi, đủ chắc để không làm hỏng máy. Công cụ chỉ là cái khung kết nối ai cũng làm được; thứ người dùng thực sự cần là phần mềm cài xong dùng được ngay. Vì vậy, phần lõi sẽ luôn bị ghìm ở mức tối giản, để gần như toàn bộ công sức được dồn vào việc nuôi dưỡng kho [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles).

*(Chi tiết kỹ thuật về kiến trúc lõi, cơ chế metapackage và lộ trình chuyển đổi Go/TOML xem tại [Kiến trúc kỹ thuật](docs/architecture.vi.md).)*

---

## 2. Lộ trình phiên bản

### `v1.0` — Thuần Bash & Kiểm thử thực nghiệm đa distro
*Trọng tâm: đóng băng tính năng lõi (YAGNI), hoàn thiện trải nghiệm trên máy thật cho cả 3 trình quản lý gói `xbps`, `apt`, `pacman`, và lấp đầy kho profile thiết yếu.*

- Không thêm lệnh CLI mới; giữ ổn định 2 luồng tương tác chính (`pnix-flow`, `pnix-list`) và vòng đời cài/gỡ/dọn rác an toàn.
- Hoàn tất kiểm nghiệm sử dụng ổn định trên máy thật cho:
  - **Void Linux** (`xbps`) — đã có thể dùng ổn định và là điểm xuất phát
  - **Linux Mint / Debian / Ubuntu** (`apt`)
  - **CachyOS / EndeavourOS / Arch** (`pacman`)
- Đóng gói sẵn bộ profile thiết yếu cho Debian/Mint và Arch/CachyOS song song với Void để người dùng mới mở `pnix-flow` có thể dùng ngay.
- Xuất bản trang tài liệu trực tuyến qua GitHub Pages (`github.io`).

### `v2.0` — Lõi Go gọn nhẹ + Định dạng TOML (giữ nguyên `-hooks.sh` Bash)
*Trọng tâm: gỡ bỏ giới hạn bảo trì của Bash ở phần lõi, làm profile dễ đọc, dễ viết và an toàn hơn.*

- Chuyển phần lõi điều phối sang Go biên dịch tĩnh để giảm lỗi ngầm và giữ chi phí bảo trì thấp; cung cấp sẵn profile `pnix-dev` để ai cũng có thể sửa thẳng mã nguồn Go nhỏ gọn và biên dịch lại chỉ trong vài giây.
- Chuyển dần metadata profile từ `.conf` sang **TOML** kèm công cụ tự động chuyển đổi từ profile cũ; giữ nguyên `-hooks.sh` thuần Bash để power user vẫn dễ đọc và dễ sửa.

### Sau `v2.0` — Trọng tâm tuyệt đối: `pnix-profiles` & Trải nghiệm tương tác
*Trọng tâm: dừng mở rộng kiến trúc lõi, dồn toàn lực vào kho profile và độ mượt khi sử dụng hằng ngày — theo quỹ đạo phần mềm có điểm dừng như `tmux` hay `ripgrep`.*

- Đóng băng tính năng lõi; chỉ sửa lỗi, cập nhật tương thích distro và tối ưu tốc độ.
- Dồn gần như toàn bộ công sức vào việc **mở rộng và chăm chút kho `pnix-profiles`** cho nhiều distro và nhu cầu phổ thông.
- Liên tục **tinh giản tương tác sử dụng**: làm luồng thao tác đơn giản hơn, giảm số phím phải gõ trên terminal để người không chuyên dùng thoải mái nhất.
- Chỉ cân nhắc thêm tính năng lõi mới khi nó vừa là nhu cầu thực tế của số đông người dùng, **vừa** là thứ chính tác giả sử dụng thường xuyên.

### `v3.0` *(Tầm nhìn dài hạn — chưa cần thiết ở hiện tại)* — Giao diện terminal tích hợp & Một file thực thi duy nhất
*Chỉ cân nhắc rất lâu về sau, khi `pnix` đã có kho profile lớn và vận hành ổn định trong thời gian dài.*

- Thay các công cụ TUI bên ngoài (`fzf`, `gum`) bằng giao diện tích hợp trực tiếp trong Go, thu gọn `pnix` thành một file thực thi duy nhất đi kèm kho profile văn bản thuần.

---

## 3. Non-Goals (Những thứ `pnix` cố ý KHÔNG làm)

- **Không thay thế trình quản lý gói gốc** hay tự dựng kho gói song song, sandbox hay lớp container (kiểu Nix, Guix, Flatpak hay Snap). Bởi vì tác giả không đủ sức, không muốn làm, và đã có quá nhiều thứ làm tốt việc trên.
- **Không theo đuổi khóa cứng phiên bản từng bit** (kiểu `flake.lock`). Người dùng desktop hưởng lợi khi nhận bản vá bảo mật và driver mới từ distro; `pnix` hướng tới *tái lập thực dụng về mặt trải nghiệm* thay vì tái lập từng bit (YAGNI).
- **Không duy trì bảng ánh xạ tên gói đa distro tập trung.** Tên gói và quy ước giữa các distro vốn khác nhau; `pnix` chủ động trao quyền đóng gói profile của từng distro cho chính power user am hiểu distro đó.
- **Không xây giao diện đồ họa nặng nề chính thức (GTK/Qt/Wayland).** `pnix` tập trung làm cho terminal nhẹ nhàng, đồng nhất trên mọi máy (kể cả máy yếu hay qua SSH). Nhờ giấy phép **MPL-2.0**, bên thứ ba hoặc doanh nghiệp hoàn toàn tự do xây dựng lớp GUI riêng trên nền `pnix` nếu có nhu cầu.
- **Không phân phối kèm file nhị phân, bộ cài hay ISO có bản quyền.** Profile luôn chỉ chứa văn bản thuần hợp pháp; mọi quy trình liên quan đến phần mềm độc quyền đều yêu cầu người dùng tự chuẩn bị bộ cài hợp pháp của chính mình.

---

## 4. Đóng góp đúng chỗ

Nếu bạn muốn đóng góp cho `pnix`, đừng cố làm phần lõi thông minh hay phức tạp hơn — hãy chia sẻ một profile mà chính bạn đang dùng ổn hằng ngày. Một tính năng mới trong lõi chỉ phục vụ vài người, nhưng một profile gọn gàng giúp hàng trăm người đi sau không phải lặp lại mớ rắc rối bạn từng trải qua.

Xem thêm [Hướng dẫn đóng góp](CONTRIBUTING.md) và [Kiến trúc kỹ thuật](docs/architecture.vi.md).
