<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](getting-started.en.md) | **Tiếng Việt**

# Cài đặt chi tiết & Cấu trúc thư mục

Tài liệu này hướng dẫn đầy đủ các cách cài đặt `pnix` (lệnh 1 dòng, tải file nén offline kèm kiểm tra SHA-256, cài từ `git clone`), bố cục thư mục XDG theo từng người dùng và bộ font terminal đi kèm.

---

## Cài đặt nhanh (lệnh 1 dòng)

Cài `pnix` và `pnix-profiles` gọn trong không gian người dùng (`~/.local/share/pnix` và `~/.local/bin`, không cần `sudo` hay `git clone`):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Chạy `pnix-update` bất cứ lúc nào để cập nhật — dữ liệu cá nhân, cấu hình và snapshot nằm tách biệt hoàn toàn theo chuẩn XDG nên không bao giờ bị ghi đè khi nâng cấp. Xem thêm các cờ `--version`, `--local-dir`, `--lang`, `--no-prompt` tại [`pnix-installer`](https://github.com/Dringaling/pnix-installer).

---

## Bố cục thư mục XDG theo từng người dùng

`pnix` tách biệt hoàn toàn mã ứng dụng với dữ liệu người dùng:

| Đường dẫn | Vai trò |
| --- | --- |
| `~/.local/share/pnix/cores/` | Mã nguồn CLI `pnix`, driver backend, `libexec/pnix-core`, `views.tsv` mặc định và công cụ vendor |
| `~/.local/share/pnix/pnix-profiles/` | Kho profile upstream chỉ đọc, template và các file catalog TSV tách rời |
| `~/.local/bin/pnix*` | Symlink cho 20 lệnh CLI + `pnix-core` |
| `~/.config/pnix/config` | Cấu hình người dùng (`PNIX_LANG`, `PNIX_EDITOR`, `PNIX_SOURCE_PRIORITY`, `PNIX_STATE_PRIORITY`,...) |
| `~/.config/pnix/views.tsv` | Tùy chỉnh cột hiển thị/preview của người dùng (tạo & kiểm tra qua `make reconfig-views`; không bao giờ bị ghi đè khi cài/nâng cấp) |
| `~/.config/pnix/local/` | Lớp profile cục bộ (`profiles/`, `cached_profiles/`, `unused/`, `backup/`) |
| `~/.local/state/pnix/` | Token cài đặt theo distro, bản ghi trạng thái và snapshot có mã hash |
| `~/.cache/pnix/` | Bộ nhớ đệm tạm và gói biên dịch từ nguồn (`xbps-binpkgs`, thư mục tạm contribute) |
| `~/.local/share/fonts/pnix/` | Bộ font terminal tùy chọn đi kèm (OFL-1.1) |

---

## Cài đặt thủ công (tải file nén từ Releases — không cần `curl` hay `git`)

Tải file nén và file `.sha256` tương ứng từ trang [GitHub Releases](https://github.com/Dringaling/pnix/releases) (thay `0.1.0` và `x86_64` theo phiên bản và kiến trúc CPU của bạn).

### Cách A: Tải 1 file gộp trọn bộ (khuyên dùng)

Tải `pnix-0.1.0-x86_64.tar.gz` và `pnix-0.1.0-x86_64.tar.gz.sha256`:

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

> **Lưu ý:** Cả hai cách đều tạo ra cùng cấu trúc `~/.local/share/pnix/{cores,pnix-profiles}` nên sau này `pnix-update` hoạt động tự động. Nếu đặt `pnix-profiles` ở thư mục khác, `install.sh` sẽ hỏi đường dẫn để gắn symlink vào `cores/pnix-profiles` (hoặc bạn đặt biến môi trường `PNIX_PROFILES_ROOT`).

---

## Cài đặt từ mã nguồn (`git clone`)

Để cài đặt hoặc phát triển từ mã nguồn đầy đủ (kèm sẵn các binary vendor như `fzf`, `gum` và bộ font tùy chọn), hãy dùng [`pnix-installer`](https://github.com/Dringaling/pnix-installer):

1. **Clone `pnix-installer`** để tự động clone mã nguồn, tải & xác minh SHA-256 cho binary vendor theo `vendor-lock.tsv`, rồi cài đặt trong một lệnh:

```sh
git clone https://github.com/Dringaling/pnix-installer.git
cd pnix-installer
./pnix-install.sh --from-source   # mặc định gắn --link; hỗ trợ --copy, --with-fonts, --offline, --local-dir
```

Hoặc tự đóng gói bundle giữ nguyên `.git` kèm vendor binary bằng `./build-release.sh --git-bundle --cores-tag <TAG> --profiles-tag <TAG> --fetch-vendor`.

2. Nếu bạn đã có sẵn mã nguồn cùng binary vendor trong hai thư mục đặt cạnh nhau là `pnix` (`pnix-cores`) và `pnix-profiles`, chạy từ thư mục `pnix`:

```sh
make build-core         # biên dịch binary Go tĩnh libexec/pnix-core (cài profile 'pnix-dev' để có Go)
make test-go            # chạy Go unit tests trong core/ (CGO_ENABLED=0)
make install            # hỏi chọn Copy (~/.local/share/pnix, mặc định) hay Symlink (--link cho dev / git pull)
make configure          # chọn lại ngôn ngữ hiển thị (en/vi) và trình soạn thảo mặc định (~/.config/pnix/config)
make reconfig-views     # tạo mẫu (nếu chưa có), mở sửa và kiểm tra ~/.config/pnix/views.tsv qua pnix-core
make uninstall          # gỡ an toàn kèm hướng dẫn (kiểm tra gói/snapshot; mặc định giữ font, config & state; hỗ trợ --remove-fonts / --purge-data)
```

Các cờ chạy không tương tác:

- `./install.sh --copy` *(mặc định)*: chép file với quyền ghi bình thường của user để bạn dễ kiểm tra hoặc sửa cục bộ.
- `./install.sh --link`: gắn symlink `~/.local/share/pnix/{cores,pnix-profiles}` trực tiếp về thư mục git để phát triển và dùng `pnix-update` chế độ git.
- `--local-dir <DIR>`: gắn symlink `~/.config/pnix/local` tới thư mục tùy chọn (tiện đồng bộ profile cá nhân qua Git hoặc Syncthing).

---

## Bộ font terminal đi kèm & kiểm tra vendor

Trong quá trình cài đặt, `install.sh` kiểm tra `vendor/SHA256SUMS`, giải nén tài liệu vendor và hỏi tùy chọn cài bộ font terminal đi kèm (**JetBrainsMonoNL Nerd Font Mono**, **Noto Sans Mono** và **Noto Sans CJK**, giấy phép **OFL-1.1**) vào `~/.local/share/fonts/pnix` để hiển thị tiếng Việt, Unicode và CJK sắc nét.

---

## Đọc tiếp

- [Hướng dẫn người dùng đầy đủ](user-guide.vi.md) — tìm kiếm, tạo/sửa profile, đồng bộ và đóng góp.
- [Hướng dẫn viết Hooks](hooks-guide.vi.md) — vòng đời `-hooks.sh` và API `pnix_hook_*`.
- [Danh mục 20 lệnh CLI & Scripting](cli-reference.vi.md) — toàn bộ lệnh, cờ tùy chọn và chạy tự động.
