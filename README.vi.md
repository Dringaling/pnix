<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](README.md) | **Tiếng Việt**

# pnix — A Poor Man's Nix

**Trang bị cho distro của bạn bộ cài đặt khai báo sẵn sàng sử dụng.**
*Văn bản thuần. Minh bạch. Không bao giờ là hộp đen.*

`pnix` là bộ công cụ CLI thuần Bash giúp biến các file cấu hình `.conf` khai báo thành metapackage (gói gom phụ thuộc) gốc của chính trình quản lý gói trên distro, kèm vòng đời hook an toàn, snapshot trạng thái khóa quyền và dọn gói mồ côi tách biệt. Không cần daemon, không cần biên dịch, không giấu trạng thái — mọi profile đều là văn bản thuần dễ đọc và được quản lý minh bạch bởi trình quản lý gói hệ thống.

---

## Điểm nổi bật

- **Profile văn bản thuần, khai báo rõ ràng:** Khai báo gói phần mềm, kho bên thứ ba (`REPOS`), giai đoạn tiền điều kiện (`PRE_DEPS`), build nguồn (`SRC_DEPS`) và script hậu cài đặt trong thư mục `<name>.conf` + `<name>-hooks.sh`.
- **Trình quản lý gói gốc nắm quyền kiểm soát:** Mỗi profile được đóng thành metapackage thật (`pnix-<token>-<NAME>`). Khi gỡ bằng `pnix-remove` **không bao giờ** xóa đệ quy gói phụ thuộc; việc dọn gói mồ côi chỉ chạy tường minh qua `pnix-gc`.
- **An toàn mặc định:** Mọi xác nhận đều dùng `[y/N]` mặc định **Không**, trạng thái đã cài được niêm phong dạng snapshot kiểm tra băm (`pnix-recover` phục hồi khi thiếu/hỏng), còn kho profile upstream luôn chỉ đọc (mọi tùy biến nằm trong `local/`).
- **Tương tác mượt mà nhưng vẫn chạy script chuẩn:** Tích hợp sẵn `fzf` (tìm kiếm + preview) và `gum` (menu, xác nhận, hiển thị hướng dẫn markdown) khi có TTY, và tự hạ về chế độ văn bản thuần khi chạy tự động (`PNIX_NO_PROMPT=1`, `-y`, `--plain`).
- **Đa ngôn ngữ ngay từ đầu:** Hệ thống `lang/<lang>/{log,help}` tập trung (đầy đủ tiếng Anh & tiếng Việt), chèn chú thích tiếng Việt tự động cho template profile, và tùy chọn cài sẵn font Noto hỗ trợ hiển thị Unicode/CJK.

## Distro được hỗ trợ

| Distro (`PNIX_DISTRO`) | Backend (`PNIX_BACKEND`) | Trạng thái |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | Chính — kiểm thử end-to-end đầy đủ |
| Debian, Ubuntu, Mint, antiX | `apt` (`equivs-build`) | Driver đối xứng (kiểm thử mock) |
| Arch Linux, Artix | `pacman` (`makepkg`) | Driver đối xứng (kiểm thử mock) |

---

## Cài đặt nhanh (lệnh 1 dòng)

Cài `pnix` và `pnix-profiles` vào không gian người dùng (`~/.local/share/pnix` và `~/.local/bin`, không cần `sudo` hay `git clone`):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Chạy `pnix-update` bất cứ lúc nào để cập nhật bản tarball mà vẫn giữ nguyên `pnix-profiles/local/`, `.pnix.local.config` và `~/.local/pnix/`. Xem thêm các cờ `--version`, `--system`, `--lang`, `--no-prompt` tại [`pnix-installer`](https://github.com/Dringaling/pnix-installer).

## Cài đặt thủ công (tải file nén từ Releases — không cần `curl` hay `git`)

Tải file nén và file `.sha256` tương ứng từ trang [GitHub Releases](https://github.com/Dringaling/pnix/releases) (thay `0.1.0` và `x86_64` theo phiên bản và kiến trúc CPU của bạn).

### Cách A: Tải 1 file gộp trọn bộ (khuyên dùng)

Tải `pnix-0.1.0-x86_64.tar.gz` và `pnix-0.1.0-x86_64.tar.gz.sha256`.

> **Nên giải nén vào đâu?** `pnix` chạy trực tiếp tại **bất kỳ** thư mục nào bạn muốn (ví dụ `~/pnix` hay `/opt/pnix`), vì vậy hãy giữ lại thư mục sau khi cài (các lệnh trong `~/.local/bin` là symlink trỏ về thư mục này). Tuy nhiên, **khuyên dùng `~/.local/share/pnix`** để đúng chuẩn chung (XDG) và đồng bộ với trình cài đặt 1 dòng.

```sh
# 1. Kiểm tra mã băm SHA-256
sha256sum -c pnix-0.1.0-x86_64.tar.gz.sha256

# 2. Tạo thư mục và giải nén (bên trong có sẵn cores/, pnix-profiles/, install.sh, uninstall.sh)
mkdir -p ~/.local/share/pnix
tar -xzf pnix-0.1.0-x86_64.tar.gz --strip-components=1 -C ~/.local/share/pnix

# 3. Cấp quyền thực thi và chạy trình cài đặt (chọn user/system, ngôn ngữ, editor và font Noto)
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

## Cài đặt từ mã nguồn

Clone hai repo `pnix` (`pnix-cores`) và [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) đặt cạnh nhau, rồi chạy trong thư mục `pnix`:

```sh
make install            # hỏi cài user (~/.local/bin, mặc định) hay system (/usr/local/bin)
make configure          # chọn lại ngôn ngữ hiển thị (en/vi) và trình soạn thảo mặc định
make uninstall          # gỡ symlink, khối PATH và font pnix đã cài
```

Hoặc chỉ định thẳng phạm vi không cần hỏi: `./install.sh --user` / `./install.sh --system` (hỗ trợ `PREFIX` và `DESTDIR`). Trong quá trình cài, `pnix` kiểm tra `vendor/SHA256SUMS`, giải nén tài liệu vendor và hỏi cài font Noto (OFL-1.1) vào thư mục font của user hoặc hệ thống.

---

## Bắt đầu nhanh

```sh
# 1. Duyệt danh sách profile tương tác (fzf + preview -> Cài / Gỡ / Lưu trữ vào unused)
pnix-list

# 2. Hoặc mở phiên tìm kiếm có hướng dẫn (tìm gói -> nháp -> tạo profile -> cài một lượt)
pnix-flow

# 3. Tạo profile riêng (hỏi chọn Full / Minimal trên TTY; hoặc truyền --full / --min)
pnix-init my-tools
pnix-edit my-tools

# 4. Cài một hoặc nhiều profile cùng lúc
pnix-install my-tools archive

# 5. Gỡ profile an toàn (không xóa đệ quy) và dọn gói mồ côi chủ động
pnix-remove my-tools
pnix-gc
```

---

## Danh mục lệnh

### Vòng đời profile
| Lệnh | Chức năng |
| --- | --- |
| `pnix-list` | Duyệt profile (`local` → `cached` → `enabled`) kèm `fzf` preview & hành động hàng loạt (`--plain`, `--installed`, `--details <tên>`). |
| `pnix-install <tên...>` | Kiểm tra, đóng gói và cài một hoặc nhiều profile (`-a/--all`, `-u/--update`, `--overwrite`, `--no-hooks`). |
| `pnix-remove <tên...>` | Gỡ metapackage của một hoặc nhiều profile mà không xóa đệ quy phụ thuộc (`-f/--force`, `-u` đưa local vào `unused/`, `--gc`). |
| `pnix-gc` | Dọn symlink hỏng, metapackage mồ côi, snapshot lỗi thời (`--prune`), `local/unused/` và gói mồ côi của backend. |
| `pnix-init [tên]` | Khởi tạo workspace và tạo profile mới từ template (`--full`, `--min`, `-t`, `-d`, `-v` quét Python venv). |
| `pnix-edit <tên>` | Fork (nếu là profile upstream) rồi mở sửa `<tên>.conf` / `<tên>-hooks.sh` kèm kiểm tra cú pháp (`bash -n`). |
| `pnix-why <gói>` | Truy vết gói thuộc profile nào đang bật và trạng thái cài đặt hiện tại. |
| `pnix-recover <tên>` | Dựng lại snapshot đã cài bị thiếu hoặc hỏng (`--all`, `--dry-run`, `--yes`). |
| `pnix-create-profile` | Tạo profile trực tiếp từ danh sách gói hoặc file (`--full`, `--min`, `--packages`, `--from-file`). |
| `pnix-update-profile` | Gộp hoặc thay thế (`--replace`) danh sách gói trong `DEPS` (tự tạo bản sao lưu `.bak`). |
| `pnix-add-profile` | Lệnh rút gọn để thêm gói vào profile hiện có (gọi `pnix-update-profile` ở chế độ merge). |

### Tìm kiếm & phiên làm việc tương tác
| Lệnh | Chức năng |
| --- | --- |
| `pnix-flow` | Phiên tương tác trọn gói: tìm nhiều lần, gom gói nháp, tạo/cập nhật profile và cài đặt một lần. |
| `pnix-search <từ khóa>` | Tìm trên profile, catalog và kho gói của backend kèm `fzf` preview (`--repo`, `--refresh-index`). |
| `pnix-select` | Duyệt gói từ catalog, profile hoặc gói đã cài để dựng thành profile. |
| `pnix-recommend <tên>` | Gợi ý profile và gói liên quan từ `catalog/recommend.tsv` kết hợp độ tương đồng tag. |
| `pnix-cart` | Xem, dọn, xóa hoặc đặt lại giỏ profile đã lưu của `pnix-flow`. |

### Cập nhật, đồng bộ & đóng góp
| Lệnh | Chức năng |
| --- | --- |
| `pnix-update` | Cập nhật `pnix-cores` và `pnix-profiles` (hỗ trợ cả Git fast-forward lẫn tải/hoán đổi tarball release có rollback). |
| `pnix-profile-sync` | So sánh 3 chiều giữa bản fork local và upstream (`--check`, `--diff`, `--take-upstream` có sao lưu tự động). |
| `pnix-contribute` | Kiểm tra hợp lệ và gửi profile local đóng góp lên upstream qua Pull Request. |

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
setsid bats tests/ < /dev/null   # chạy toàn bộ bộ test BATS (chạy trong sandbox, không đụng hệ thống)
make lint                        # shfmt -w ., shellcheck -x, kiểm tra trung lập frontend
scripts/msg-tool.sh check        # kiểm tra đồng bộ key log EN/VI và cấu trúc thư mục help tập trung
make check-profiles              # kiểm tra manifest profile và quy tắc văn bản thuần
tests/cleanup.sh --dry-run       # xác nhận không còn file tạm sót lại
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
- Font Noto tùy chọn đi kèm trong `vendor/fonts/`: **OFL-1.1**
