<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](README.md) | **Tiếng Việt**

# pnix — A Poor Man's Nix

**Biến việc cài phần mềm trên Linux dễ như ăn bánh — ngay trên chính distro bạn đang dùng.**
*Văn bản thuần. Minh bạch. Không ẩn giấu trong hộp đen.*

Đã bao nhiêu lần bạn tự hỏi: *Tại sao chỉ để cài một phần mềm trên Linux lại mất công đến vậy?*

Bạn gõ hàng chục dòng lệnh, kéo theo cả tá gói phụ thuộc, để rồi một năm sau nhìn lại và không tài nào nhớ nổi mình đã cài chúng vì lý do gì — thứ nào còn dùng, thứ nào là rác. Càng éo le hơn khi bạn rủ người thân dùng Linux thay cho Windows bởi vì *"Linux dùng ngon lắm!"* Lúc đó, bạn chỉ có đúng hai lựa chọn: một là ngồi **gõ lại toàn bộ** đống lệnh kia trên máy họ; hai là tìm cách **"thao túng tâm lý"** họ rằng việc thiếu một bộ cài đặt bấm *Next – Next* như Windows là chân lý, rằng *"hạnh phúc nằm ở trải nghiệm vọc vạch"*, blah blah...

Bạn đi tìm lời giải. **Nix** hay **GNU Guix** đẹp như một hệ tư tưởng triết học, nhưng đường cong học tập cũng "triết học" không kém. **Flatpak** hay **Snap** thì tiện thật, nhưng lại đẻ ra một rổ vấn đề mới về dung lượng, tương thích, tích hợp và phân mảnh.

Khoan đã — **tại sao không tận dụng chính trình quản lý gói mà bản Linux của mình đã có sẵn?** Và quan trọng hơn: **bạn chỉ cần làm cho mọi thứ chạy ngon đúng một lần.**

**Làm một lần, mọi người cùng hưởng.** Một khi bạn đã mất công tìm tòi, cấu hình để một bộ công cụ chạy trơn tru trên máy mình, tại sao người thân, bạn bè — hay bất kỳ ai dùng chung distro — lại phải lặp lại y hệt nỗi khổ đó? Có thể chính bạn cũng đang giữ trong tay hàng chục "bộ cài" ngon lành nằm rải rác trong file ghi chú hay các đoạn script cá nhân, chỉ là chưa có một phương tiện đủ gọn gàng để đóng gói và chia sẻ với mọi người mà thôi.

**Đó là lý do `pnix` ra đời.**

`pnix` (*A Poor Man's Nix*) không bắt bạn học một ngôn ngữ mới, không phải trình quản lý gói thay thế, cũng chẳng phải lớp container cồng kềnh. Nó đơn giản là một **bộ wrapper CLI thuần Bash** đứng ngay phía trên trình quản lý gói gốc của distro (`xbps`, `apt`, `pacman`).

Bạn chỉ cần ghi lại những gì mình muốn vào một file văn bản thuần (`.conf`). Từ giây phút đó, file này trở thành một bộ cài đặt hoàn chỉnh — sẵn sàng chạy trên máy của bạn, cài giúp máy người thân chỉ bằng một lệnh, hoặc chia sẻ cho cả cộng đồng cùng dùng. Mọi thứ được cài bằng chính công cụ gốc của hệ thống, và khi không cần nữa, bạn gỡ sạch toàn bộ chỉ trong một nốt nhạc mà không để lại rác.

> **Trạng thái hiện tại:** `pnix` hiện mới được kiểm tra ổn định trên **Void Linux (`xbps`)**; hỗ trợ cho **`apt`** và tiếp theo là **`pacman`** sẽ sớm được hoàn thiện trong thời gian ngắn tới.

- **Làm một lần, dùng cho mọi người:** Biến kinh nghiệm cài đặt của bạn thành các profile văn bản thuần dễ đọc, dễ gửi, dễ tái sử dụng.
- **Thuần Bash, dùng đồ có sẵn:** Không daemon chạy ngầm, không biên dịch rườm rà — tận dụng 100% trình quản lý gói sẵn có của distro.
- **Minh bạch tuyệt đối:** Mọi thứ nằm rõ trên văn bản. Bạn luôn biết chính xác hệ thống đang cài gì và gỡ gì — không bao giờ là một "hộp đen".

---

## Một profile trông như thế nào?

Chỉ đơn giản là một file `.conf` văn bản thuần (kèm file `-hooks.sh` tùy chọn khi cần bước thiết lập sau cài đặt):

```bash
# my-tools/my-tools.conf
NAME="my-tools"
VERSION="1.0_1"
DESC="Các tiện ích terminal dùng hằng ngày"
DEPS="
  ripgrep
  fd
  jq
  tmux
"
TAGS="cli utils pnix"
```

Chạy `pnix-install my-tools` — `pnix` sẽ đóng gói thành metapackage gốc của distro và cài trọn bộ; khi không cần nữa chỉ việc `pnix-remove my-tools` rồi `pnix-gc`.

## Cách hoạt động & điểm nổi bật

- **Profile văn bản thuần, dễ đọc và dễ chia sẻ:** Gom danh sách gói, kho bên thứ ba (`REPOS`), gói tiền điều kiện (`PRE_DEPS`), build từ nguồn (`SRC_DEPS`) và script sau cài đặt gọn trong một thư mục gồm cặp file `<name>.conf` và `<name>-hooks.sh`.
- **Trình quản lý gói gốc nắm quyền kiểm soát:** Mỗi profile được đóng thành metapackage thật (`pnix-<token>-<NAME>`). Khi gỡ bằng `pnix-remove` **không bao giờ** xóa đệ quy gói phụ thuộc; việc dọn *gói mồ côi không dùng đến* chỉ chạy tường minh qua `pnix-gc`.
- **An toàn mặc định:** Mọi xác nhận đều dùng `[y/N]` mặc định **Không**, trạng thái đã cài được sao lưu một bản snapshot với mã hash kiểm tra (`pnix-recover` phục hồi khi thiếu/hỏng), còn kho profile upstream luôn chỉ đọc (mọi tùy biến nằm trong `local/`).
- **Tương tác mượt mà nhưng vẫn chạy script chuẩn:** Tích hợp sẵn `fzf` (tìm kiếm + preview) và `gum` (menu, xác nhận, hiển thị hướng dẫn markdown) khi có TTY, và tự hạ về chế độ văn bản thuần khi chạy tự động (`PNIX_NO_PROMPT=1`, `-y`, `--plain`).
- **Đa ngôn ngữ ngay từ đầu:** Hệ thống `lang/<lang>/{log,help}` tập trung (đầy đủ tiếng Anh & tiếng Việt), chèn chú thích tiếng Việt tự động cho template profile, và tùy chọn cài sẵn bộ font terminal (JetBrainsMonoNL Nerd Font Mono + Noto Sans Mono & CJK) giúp hiển thị tiếng Việt, Unicode/CJK rõ nét.

## Distro được hỗ trợ

| Distro (`PNIX_DISTRO`) | Backend (`PNIX_BACKEND`) | Trạng thái |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | Chính — kiểm thử end-to-end đầy đủ |
| Debian, Ubuntu, Mint, antiX | `apt` (`equivs-build`) | Đã có driver ngang tính năng (mới qua kiểm thử giả lập / mock) |
| Arch Linux, Artix | `pacman` (`makepkg`) | Đã có driver ngang tính năng (mới qua kiểm thử giả lập / mock) |

---

## Cài đặt nhanh (lệnh 1 dòng)

Cài `pnix` và `pnix-profiles` vào không gian người dùng (`~/.local/share/pnix` và `~/.local/bin`, không cần `sudo` hay `git clone`):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Chạy `pnix-update` bất cứ lúc nào để cập nhật bản tarball — dữ liệu người dùng (`~/.config/pnix/local/`, `~/.config/pnix/config`, `~/.local/state/pnix/`) nằm tách biệt hoàn toàn theo chuẩn XDG nên không bao giờ bị ảnh hưởng khi nâng cấp. Xem thêm các cờ `--version`, `--local-dir`, `--lang`, `--no-prompt` tại [`pnix-installer`](https://github.com/Dringaling/pnix-installer).

<details>
<summary><strong>Cài đặt thủ công (tải file nén từ Releases — không cần <code>curl</code> hay <code>git</code>)</strong></summary>

Tải file nén và file `.sha256` tương ứng từ trang [GitHub Releases](https://github.com/Dringaling/pnix/releases) (thay `0.1.0` và `x86_64` theo phiên bản và kiến trúc CPU của bạn).

### Cách A: Tải 1 file gộp trọn bộ (khuyên dùng)

Tải `pnix-0.1.0-x86_64.tar.gz` và `pnix-0.1.0-x86_64.tar.gz.sha256`.

> **Bố cục XDG theo từng người dùng:** `pnix` cài thuần user-space tại `~/.local/share/pnix/{cores,pnix-profiles}` (lệnh symlink tại `~/.local/bin`), còn cấu hình cá nhân (`~/.config/pnix/config`), profile local (`~/.config/pnix/local/`), state/snapshot (`~/.local/state/pnix/`) và cache (`~/.cache/pnix/`) đều nằm riêng trong thư mục XDG của bạn.

```sh
# 1. Kiểm tra mã băm SHA-256
sha256sum -c pnix-0.1.0-x86_64.tar.gz.sha256

# 2. Tạo thư mục và giải nén (bên trong có sẵn cores/, pnix-profiles/, install.sh, uninstall.sh)
mkdir -p ~/.local/share/pnix
tar -xzf pnix-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix

# 3. Cấp quyền thực thi và chạy trình cài đặt (chọn vị trí local/, ngôn ngữ, editor và bộ font đi kèm)
chmod +x ~/.local/share/pnix/install.sh
~/.local/share/pnix/install.sh
```

### Cách B: Tải 2 file tách rời (`pnix-cores` + `pnix-profiles`)

Nếu bạn tải riêng 2 file `pnix-cores-0.1.0-x86_64.tar.gz` và `pnix-profiles-0.1.0.tar.gz`, hãy giải nén chúng **ngang hàng** trong `~/.local/share/pnix/`:

```sh
# 1. Kiểm tra mã băm SHA-256
sha256sum -c pnix-cores-0.1.0-x86_64.tar.gz.sha256
sha256sum -c pnix-profiles-0.1.0.tar.gz.sha256

# 2. Tạo 2 thư mục ngang hàng và giải nén từng file vào đúng thư mục
mkdir -p ~/.local/share/pnix/cores ~/.local/share/pnix/pnix-profiles
tar -xzf pnix-cores-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix/cores
tar -xzf pnix-profiles-0.1.0.tar.gz --strip-components=1 -C ~/.local/share/pnix/pnix-profiles

# 3. Cấp quyền thực thi và chạy trình cài đặt
chmod +x ~/.local/share/pnix/cores/install.sh
~/.local/share/pnix/cores/install.sh
```

> **Lưu ý:** Cả hai cách đều tạo ra cùng cấu trúc `~/.local/share/pnix/{cores,pnix-profiles}` nên sau này bạn vẫn dùng `pnix-update` bình thường. Nếu đặt `pnix-profiles` ở thư mục khác, `install.sh` sẽ tự hỏi đường dẫn để gắn symlink vào `cores/pnix-profiles` (hoặc bạn đặt biến môi trường `PNIX_PROFILES_ROOT`).

</details>

<details>
<summary><strong>Cài đặt từ mã nguồn (git clone)</strong></summary>

Clone hai repo `pnix` (`pnix-cores`) và [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) đặt cạnh nhau, rồi chạy trong thư mục `pnix`:

```sh
make install            # hỏi chọn Copy (~/.local/share/pnix, mặc định) hay Symlink (--link cho dev / git pull)
make configure          # chọn lại ngôn ngữ hiển thị (en/vi) và trình soạn thảo mặc định (~/.config/pnix/config)
make uninstall          # gỡ an toàn kèm hướng dẫn (kiểm tra gói/snapshot; mặc định giữ font, config & state; hỗ trợ --remove-fonts / --purge-data)
```

Các cờ chạy tự động: `./install.sh --copy` (mặc định, giữ quyền ghi bình thường để người dùng có thể tự sửa code), `./install.sh --link` (gắn symlink `~/.local/share/pnix/{cores,pnix-profiles}` về repo đang làm việc, giữ `pnix-update` chế độ git) và `--local-dir <DIR>` (gắn symlink `~/.config/pnix/local` tới thư mục tùy chọn). Trong quá trình cài, `pnix` kiểm tra `vendor/SHA256SUMS`, giải nén tài liệu vendor và hỏi cài bộ font terminal đi kèm (JetBrainsMonoNL Nerd Font Mono + Noto Sans, OFL-1.1) vào `~/.local/share/fonts/pnix`.

</details>

---

## Bắt đầu nhanh

```sh
# 0. Xem lại hướng dẫn này ngay trên terminal (tự theo ngôn ngữ PNIX_LANG)
pnix

# 1. Mở phiên tương tác có hướng dẫn (tìm gói -> nháp -> tạo profile -> cài một lượt)
pnix-flow

# 2. Hoặc duyệt danh sách profile tương tác (fzf + preview -> Cài / Sửa / Gỡ / Lưu trữ)
pnix-list

# 3. Tạo và sửa profile riêng (hỏi chọn Full / Minimal trên TTY; hoặc --full / --min)
pnix-init my-tools
pnix-edit my-tools

# 4. Cài trực tiếp một hoặc nhiều profile cùng lúc
pnix-install my-tools archive

# 5. Gỡ profile an toàn (không xóa đệ quy) và dọn gói mồ côi chủ động
pnix-remove my-tools
pnix-gc
```

---

## Danh mục lệnh

Mặc dù `pnix` có **20 lệnh**, nhưng **99% thời gian bạn chỉ cần 3 lệnh chính dưới đây** — mỗi lệnh đủ chạy trọn một chu trình tương tác và tự gọi các lệnh còn lại khi cần. Chạy `<lệnh> -h` để xem chi tiết tùy chọn.

### Các lệnh chính (ưu tiên dùng trước)
| Lệnh | Phạm vi | Chức năng |
| --- | --- | --- |
| `pnix` | Đọc hướng dẫn tại chỗ | Hiển thị tài liệu README này ngay trong terminal theo ngôn ngữ đã cài (`PNIX_LANG`, tự rơi về `README.md`; hỗ trợ `--lang`, `--plain`). |
| `pnix-flow` | Tìm kiếm, tạo mới & cài hàng loạt | Phiên tương tác trọn gói: tìm nhiều lần, gom gói nháp, tạo/cập nhật profile và cài đặt một lần. |
| `pnix-list` | Profile đã có trên máy & gói đã cài | Trình duyệt thống nhất cho profile có sẵn trên máy và gói đã cài (`SOURCE STATUS REGISTERED NAME TOKEN VERSION` trên TTY kèm preview 3 phần, cuộn `Ctrl+U/D` / `Alt+↑↓`, menu ngữ cảnh `Cài`/`Cập nhật`/`Cài lại (--force)`/`Sửa`/`Khôi phục`/`Gỡ`/`Archive`/`gc-token`; hỗ trợ `--installed`, `--all-tokens`, `--pkg-names`). |

### Nhóm lệnh thực thi chính
Các lệnh trực tiếp khi bạn muốn chạy riêng từng bước hoặc gọi trong script:

| Lệnh | Chức năng |
| --- | --- |
| `pnix-search <từ khóa>` | Tìm trên profile, catalog và kho gói của backend kèm `fzf` preview (`--repo`, `--refresh-index`). |
| `pnix-install <tên...>` | Kiểm tra, đóng gói và cài một hoặc nhiều profile (`-a/--all`, `-u/--update`, `-f/--force`, `--overwrite`, `--no-hooks`). |
| `pnix-remove <tên...>` | Gỡ metapackage của một hoặc nhiều profile mà không xóa đệ quy phụ thuộc (`-f/--force`, `-u` đưa local vào `unused/`, `--gc`). |
| `pnix-gc` | Dọn symlink hỏng, metapackage mồ côi, snapshot lỗi thời (`--prune`), `local/unused/` và gói mồ côi của backend (`--force` chỉ dọn token cũ cùng UID, `--token <HEX>` dọn đích danh). |
| `pnix-recover <tên>` | Dựng lại snapshot đã cài bị thiếu hoặc hỏng (`--all`, `--dry-run`, `--yes`). |
| `pnix-init [tên]` | Khởi tạo workspace và tạo profile mới từ template (`--full`, `--min`, `-t`, `-d`, `-v` quét Python venv). |
| `pnix-edit [tên]` | Chọn (trên TTY), fork (nếu là upstream) và sửa `<tên>.conf` / `<tên>-hooks.sh` kèm kiểm tra cú pháp (`bash -n`) và hỏi cài ngay. |
| `pnix-why <gói>` | Truy vết gói thuộc profile nào đang bật (và báo rõ nếu đang được giữ bởi user/token pnix khác qua `.meta`). |

<details>
<summary><strong>Các lệnh hỗ trợ &amp; thao tác lẻ (6 lệnh)</strong> — viết script chỉnh sửa profile, gợi ý gói hoặc quản lý giỏ hàng (xem thêm <a href="docs/user-guide.vi.md">user-guide.vi.md</a>)</summary>

### Các lệnh hỗ trợ & thao tác lẻ
| Lệnh | Chức năng |
| --- | --- |
| `pnix-add-profile` | Lệnh rút gọn để thêm gói vào profile hiện có (gọi `pnix-update-profile` ở chế độ merge). |
| `pnix-create-profile` | Tạo profile trực tiếp từ danh sách gói hoặc file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Gộp hoặc thay thế (`--replace`) danh sách gói trong `DEPS` (tự tạo bản sao lưu `.bak`). |
| `pnix-select` | Duyệt gói từ catalog, profile hoặc gói đã cài để dựng thành profile. |
| `pnix-recommend [tên]` | Gợi ý profile và gói liên quan từ `catalog/recommend.tsv` kết hợp độ tương đồng tag (mở picker trên TTY nếu bỏ trống tên). |
| `pnix-cart` | Xem, dọn, xóa hoặc đặt lại giỏ profile đã lưu của `pnix-flow`. |

</details>

### Cập nhật, đồng bộ & đóng góp
| Lệnh | Chức năng |
| --- | --- |
| `pnix-update` | Cập nhật `pnix-cores` và `pnix-profiles` (Git fast-forward hoặc tarball release có rollback) và mở `pnix-profile-sync` khi có thay đổi upstream. |
| `pnix-profile-sync` | So sánh 3 chiều giữa bản fork local và upstream theo chế độ tương tác hoặc qua `--check`, `--diff`, `--take-upstream` (có sao lưu tự động). |
| `pnix-contribute` | Kiểm tra hợp lệ và gửi profile local đóng góp lên upstream qua trình hướng dẫn 5 bước trên TTY hoặc CLI thuần. |

---

## Câu hỏi thường gặp (FAQ)

<details>
<summary><strong>1. Tại sao pnix chạy thuần terminal mà không làm giao diện đồ họa (GUI)?</strong></summary>

Trên Linux, *"mọi con đường đều dẫn về Rome"* — sớm muộn gì bạn cũng sẽ phải mở terminal để cài đặt, sửa lỗi hoặc dán vài dòng lệnh tìm được trên mạng. Chạy vài lệnh gọn gàng luôn là cách nhanh, ổn định và ít phát sinh lỗi nhất.

Thay vì cố giấu terminal sau một lớp GUI cồng kềnh (dễ vỡ giao diện giữa GTK/Qt/Wayland và gánh thêm cả tá thư viện), `pnix` chọn làm cho **chính terminal trở nên dễ dùng hơn**:
- Có sẵn menu tương tác (`fzf`, `gum`) để tìm kiếm, xem trước và chọn bằng phím mũi tên — gần như trải nghiệm *Next – Next* nhưng siêu nhẹ.
- Hoạt động đồng nhất trên mọi môi trường (từ desktop đầy đủ, máy cấu hình yếu cho đến cài giúp máy người thân từ xa qua SSH).
- Gọn nhẹ để viết, dễ thêm tính năng mới, dễ kiểm thử và triển khai nhanh.

</details>

<details>
<summary><strong>2. Tại sao bản đầu tiên (v0.1.0) lại hỗ trợ Void Linux trước mà không phải Ubuntu hay Arch?</strong></summary>

Vì Void Linux (`xbps`) là hệ điều hành tác giả đang sử dụng hằng ngày. Mọi cơ chế cài đặt, gỡ bỏ, snapshot và khôi phục cần được kiểm thử thực chiến trên máy thật trước khi công bố rộng rãi.

Kiến trúc của `pnix` đã tách riêng phần lõi và driver backend; driver cho `apt` (Debian/Ubuntu/Mint/antiX) và `pacman` (Arch/Artix) đã có sẵn ở mức ngang tính năng và đang chờ kiểm thử thực tế để phát hành chính thức.

</details>

<details>
<summary><strong>3. Tại sao lại viết thuần Bash thay vì Python, Go hay Rust?</strong></summary>

- **Đồ có sẵn:** Bash có mặt mặc định trên hầu hết máy Linux, không cần cài thêm runtime hay biên dịch lại cho từng bản distro.
- **Minh bạch tuyệt đối:** Ai biết đọc script cơ bản đều có thể mở file ra xem chính xác `pnix` đang gọi lệnh gì của hệ thống — không ẩn giấu trong file thực thi nhị phân.
- **Dễ sửa, dễ bảo trì:** Phù hợp đúng vai trò của một lớp wrapper mỏng điều phối các công cụ dòng lệnh sẵn có.

</details>

<details>
<summary><strong>4. pnix có thay thế trình quản lý gói gốc hay khóa tôi vào hệ sinh thái của nó không?</strong></summary>

**Không.** `pnix` không tạo kho gói riêng, không chạy daemon ngầm và không dùng container. Mọi phần mềm vẫn do `xbps` / `apt` / `pacman` gốc cài và quản lý thông qua một metapackage thật.

Nếu một ngày bạn không muốn dùng `pnix` nữa và xóa bỏ nó, toàn bộ phần mềm bạn đã cài vẫn hoạt động hoàn toàn bình thường.

</details>

<details>
<summary><strong>5. Gỡ một profile có làm xóa nhầm gói đang được hệ thống hoặc profile khác dùng chung không?</strong></summary>

**Không.** Lệnh `pnix-remove` chỉ gỡ duy nhất metapackage đại diện cho profile đó và **không bao giờ** xóa đệ quy các gói phụ thuộc.

Khi bạn chủ động chạy `pnix-gc`, trình quản lý gói gốc của hệ thống sẽ tự tính toán và chỉ dọn những gói mồ côi thực sự không còn bị bất kỳ profile hay phần mềm nào khác phụ thuộc nữa.

</details>

---

## Kiến trúc kho mã nguồn

pnix được phát hành qua 3 repository công khai (đều dùng Git SHA-256):

| Repository | Vai trò |
| --- | --- |
| [`pnix`](https://github.com/Dringaling/pnix) *(repo này / `pnix-cores`)* | Lệnh CLI frontend (`bin/`), driver backend (`drivers/`), thư viện dùng chung (`utils/`), đa ngôn ngữ tập trung (`lang/<lang>/{log,help}`), test, tài liệu và tài nguyên `vendor/` ghim SHA-256. |
| [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) | Dữ liệu profile upstream chỉ đọc (`cached_profiles/`), template đầy đủ/tối giản (`templates/`), chú thích bản địa hóa cho template (`templates/lang/`) và catalog tìm kiếm (`catalog/`). Dữ liệu người dùng nằm ở `local/` (gitignored). |
| [`pnix-installer`](https://github.com/Dringaling/pnix-installer) | Trình đóng gói tarball phát hành tái lập (`build-release.sh`), gộp changelog (`build-release-notes.sh`), `vendor-lock.tsv` và script cài đặt một dòng (`pnix-install.sh`). |

---

## Phát triển & kiểm thử

Chạy từ thư mục gốc repository:

```sh
make tests                         # chạy toàn bộ (core + mọi driver + mọi distro profile)
make test-host                     # chạy nhanh cho đúng máy hiện tại (core + driver máy + distro máy)
make test-cores                    # chỉ chạy bộ test core BATS
make test-core <nhóm|suite>        # chạy 1 nhóm core (ui, hooks, ...) hoặc 1 suite (recover)
make test-drivers [backend|all]    # chạy driver máy (mặc định), chỉ định (apt/pacman) hoặc all
make test-driver <backend>         # chạy riêng 1 driver (xbps, apt, pacman)
make test-profiles [distro|all]    # kiểm tra & test profile theo distro máy (mặc định) hoặc all
make test-profile [<distro>/]<tên> # kiểm tra & test riêng 1 profile (vd: tmux hoặc void/tmux)
make lint                          # shfmt -w ., shellcheck -x, kiểm tra trung lập frontend
scripts/msg-tool.sh check          # kiểm tra đồng bộ key log EN/VI và cấu trúc thư mục help tập trung
make check-profiles                # kiểm tra manifest profile và quy tắc văn bản thuần
tests/cleanup.sh --dry-run         # xác nhận không còn file tạm sót lại
```

## Tài liệu & nhật ký thay đổi

- [CHANGELOG.md](CHANGELOG.md) — lịch sử phiên bản (`v0.1.0`+)
- [docs/README.md](docs/README.md) — mục lục tài liệu người dùng
- [docs/user-guide.vi.md](docs/user-guide.vi.md) | [docs/user-guide.en.md](docs/user-guide.en.md) — hướng dẫn sử dụng chi tiết
- [docs/hooks-guide.vi.md](docs/hooks-guide.vi.md) | [docs/hooks-guide.en.md](docs/hooks-guide.en.md) — hướng dẫn viết hook & vòng đời thực thi
- [tests/ENVIRONMENT.md](tests/ENVIRONMENT.md) — các biến môi trường và cờ kiểm thử

## Giấy phép

- Script, test, Makefile và trình cài đặt: **MPL-2.0** (xem [LICENSE](LICENSE))
- Dữ liệu profile trong `pnix-profiles`: **CC0-1.0**
- Bộ font tùy chọn đi kèm trong `vendor/fonts/` (JetBrainsMonoNL Nerd Font Mono & Noto Sans): **OFL-1.1**
