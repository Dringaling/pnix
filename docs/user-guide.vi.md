<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

# pnix cho người mới bắt đầu

Tài liệu này dành cho người chưa quen dòng lệnh. Bạn không cần học Linux từ đầu:
chỉ cần biết mở terminal, dán lệnh, đọc câu hỏi và trả lời. Mọi thay đổi lớn đều
được pnix hỏi trước hoặc in cảnh báo rõ ràng.

> pnix đang ở giai đoạn thử nghiệm, chưa deploy. Hãy dùng trên máy cá nhân hoặc
> máy ảo; đọc kỹ profile trước khi cài.

## 1. Terminal là gì?

Terminal (còn gọi là dòng lệnh, shell) là cửa sổ để bạn gõ lệnh thay vì bấm chuột.
Một số điều cần biết:

- Mở terminal: thường là `Ctrl+Alt+T` trên nhiều bản Linux, hoặc tìm “Terminal”
  trong menu ứng dụng.
- Dán lệnh: `Ctrl+Shift+V` (một số terminal dùng `Ctrl+V` hoặc chuột phải).
- Chạy lệnh: gõ xong nhấn `Enter`.
- Dừng một lệnh đang chạy: `Ctrl+C`.
- Khi thấy dấu nhắc như `$` hoặc `#`, terminal đang chờ bạn gõ lệnh. Dấu `#`
  thường là tài khoản root (quản trị); hạn chế dùng root trực tiếp.

Lệnh trong tài liệu được đặt trong khung như sau:

```bash
pnix-list
```

Bạn có thể copy nguyên dòng bên trong và dán vào terminal.

## 2. `sudo` là gì và có nguy hiểm không?

`sudo` cho phép chạy một lệnh với quyền quản trị. pnix chỉ dùng `sudo`/`doas` cho
đúng lệnh cài/gỡ gói; các file profile vẫn thuộc người dùng thường.

- Chỉ dùng `sudo` khi tài liệu nói rõ.
- Không chạy `sudo pnix-install ...`; pnix sẽ tự nâng quyền khi cần.
- Nếu bạn không chắc một lệnh làm gì, đừng chạy. Hãy hỏi hoặc đọc help trước.

## 3. Cài pnix

```bash
git clone https://github.com/Dringaling/pnix.git
cd pnix
make install
```

Đầu tiên, installer hỏi chế độ cài đặt (thuần user-space chuẩn XDG, không cần `sudo`):

1. **copy** (nhấn Enter, mặc định): copy `pnix-cores` và `pnix-profiles` vào
   `~/.local/share/pnix/` (giữ quyền ghi bình thường để bạn tự do chỉnh sửa
   code) và tạo symlink lệnh vào `~/.local/bin`. Nếu thư mục này chưa có trong
   `PATH`, installer thêm một block có marker vào các file rc đang tồn tại
   (`.bashrc`, `.zshrc`, `.profile`). Mở terminal mới sau khi cài.
2. **link** (`--link`): gắn symlink `~/.local/share/pnix/{cores,pnix-profiles}`
   trỏ về thư mục git checkout hiện tại (tiện phát triển và dùng `pnix-update`
   chế độ git).

Có thể bỏ qua câu hỏi bằng cờ dòng lệnh:

```bash
./install.sh --copy                        # copy vào ~/.local/share/pnix (mặc định)
./install.sh --link                        # symlink ~/.local/share/pnix về repo hiện tại
./install.sh --local-dir ~/my-pnix-local   # symlink ~/.config/pnix/local về thư mục riêng
```

Sau đó pnix hỏi hai câu:

1. **Ngôn ngữ hiển thị**: chọn `en`, `vi`, `zh`, ... rồi Enter. Enter giữ giá trị
   hiện tại.
2. **Editor mặc định**: chọn `micro` đi kèm, một editor phát hiện trên máy
   (`nano`, `vim`, `geany`, VS Code, ...), hoặc để trống để pnix tự chọn.

Lựa chọn được ghi vào `~/.config/pnix/config` (`PNIX_CONFIG_FILE`, tạo từ
`.pnix.config`), còn profile local nằm tại `~/.config/pnix/local` và
state/snapshots tại `~/.local/state/pnix/`. Đổi lại bất cứ lúc nào:

```bash
make configure
```

Gỡ pnix bằng `make uninstall` hoặc `./uninstall.sh` (kiểm tra chỉ đọc gói và
snapshot trước khi gỡ, mặc định giữ lại font, `~/.config/pnix` và
`~/.local/state/pnix`; dùng `--remove-fonts` / `--purge-data` nếu muốn xóa hẳn).

Kiểm tra lệnh đã cài:

```bash
pnix-list
```

Nếu terminal báo `pnix-list: command not found`, xem mục “Xử lý sự cố”.

## 4. Tạo profile đầu tiên

Profile là một file mô tả nhóm phần mềm bạn muốn cài cùng nhau. pnix biến profile
thành một “metapackage” (gói mồi) chỉ chứa danh sách phụ thuộc.

```bash
pnix-init desktop
```

Kết quả là profile local, chưa được bật:

```text
local/cached_profiles/<distro>/desktop/
├── desktop.conf        # metadata + danh sách gói
├── desktop-hooks.sh    # hook tuỳ chọn (vòng đời cài/gỡ)
└── assets/             # file phụ text-only tuỳ chọn
./desktop/ -> ...
```

Cài để bật profile:

```bash
pnix-install desktop
```

Symlink `local/profiles/<distro>/desktop` chỉ xuất hiện sau khi cài thành công.

Profile là một thư mục, không phải file `.conf` rời: `NAME`, tên thư mục và
tên file `.conf` phải trùng nhau. Profile chỉ chứa text (không binary, ảnh,
font, archive, base64 blob hay symlink). `cached_profiles/` upstream là
read-only; file của bạn luôn nằm dưới `local/`.

Sửa profile bằng editor:

```bash
pnix-edit desktop
```

Nếu chưa quen editor, dùng `micro`: `Ctrl+S` lưu, `Ctrl+Q` thoát, `Ctrl+C/V/X`
copy/paste/cắt, `Ctrl+F` tìm.

## 4b. Tìm profile có sẵn

```bash
pnix-list                  # picker thống nhất (profile + trạng thái đã cài, cuộn preview bằng Ctrl+U/D & Alt+↑↓)
pnix-list brave            # tìm theo tên
pnix-list --details vscode # xem dependency, comment, hooks
pnix-list --installed      # lọc metapackage đã cài của token hiện tại
pnix-list --all-tokens     # lọc metapackage đã cài của mọi token/user
pnix-list --installed --pkg-names # in tên gói đầy đủ pnix-<token>-<name> cho script
```

`--details` in cả script hooks và nhắc bạn đọc kỹ trước khi cài.

Dữ liệu tìm gói nằm trong `pnix-profiles/catalog/<distro>-catalog.tsv`
(keyword, tên gói, mô tả, tag). Kiểm tra bằng `scripts/catalog-check.sh` trước
khi commit thay đổi.

## 4c. Tìm gói và tạo profile

```bash
pnix-search "gõ tiếng việt"     # profile trước, rồi catalog/repo
pnix-recommend onlyoffice       # profile/package liên quan
pnix-flow                       # phiên tìm nhiều lần, giỏ, cài một lần
pnix-cart list                  # xem giỏ profile đã lưu
pnix-select                     # catalog + DEPS profile + gói đã cài
pnix-create-profile office libreoffice --desc "Bộ văn phòng"
pnix-update-profile office zathura
pnix-add-profile office firefox
```

`pnix-search` hiển thị `[profile]`, `[catalog]`, `[repo]`. Chọn profile thì hỏi
cài; chọn package thì mở menu tạo mới/thêm/thay thế. `pnix-recommend` gợi ý
profile/package liên quan từ `catalog/recommend.tsv` (fallback theo tag/keyword);
package phải được thêm vào profile, không cài trực tiếp. `pnix-flow` giữ giỏ chỉ
gồm profile: tìm nhiều lần, gom package vào draft, tạo/cập nhật profile, rồi cài
cả giỏ một lần. Nếu đặt `PNIX_CART_FILE`, lần chạy `pnix-flow` sau sẽ in các
profile còn lại từ lần trước và hỏi dùng lại hay xoá; `pnix-cart` xem/prune file
mà không mở phiên. `pnix-update-profile` mặc định hợp nhất; `--replace` mới thay
toàn bộ `DEPS`. pnix in diff, hỏi trước khi ghi và giữ backup `.bak`.

Kết quả mở trong fzf để lọc và xem trước; menu hành động, xác nhận và nhập
liệu dùng gum. `PNIX_UI_PICKER=gum` là tuỳ chọn cũ. Search có cache index chuẩn
hóa; dùng `pnix-search --refresh-index` để rebuild hoặc `PNIX_INDEX_CACHE=0`
để tắt.
Trong fzf: `Tab` chọn, `Ctrl+A` chọn hết, `Enter` xác nhận, `Esc` huỷ.
Preview liệt kê dependency của profile/package kèm số lượng; `Shift+↑`/`Shift+↓`
cuộn preview. Field và thứ tự lấy từ `pnix.fzf.conf` (`[profile]`/`[package]`,
`fields = ...`); field đặc biệt bắt đầu bằng `@`, field thiếu bị bỏ qua.

## 5. Các trường trong `.conf`

```bash
NAME="desktop"          # bắt buộc, chữ thường, không thêm tiền tố
VERSION="1.0_1"         # bắt buộc
DESC="Desktop cơ bản"   # bắt buộc, mô tả ngắn
DEPS="
  firefox
  vlc
"                        # bắt buộc, danh sách gói
```

Tuỳ chọn:

- `REPOS`: kho ngoài/VUR (chỉ Void/xbps), ví dụ `REPOS="https://repo.example.org/x86_64"`.
- `PRE_DEPS`: các cụm cài trước (repo, keyring, tooling), mỗi cụm cách nhau `---`.
- `SRC_DEPS`: gói build bằng `xbps-src` (chỉ Void), ví dụ `google-chrome`.
  pnix tự cài tooling build và đánh dấu các gói đã build là dependency của
  profile, nên chúng không bị coi là cài thủ công và `pnix-gc` dọn được khi
  profile bị gỡ.
- `WARNING="..."`: cảnh báo hiển thị trước khi cài. Có thể nhiều dòng.
- `HOOKS=true`: công tắc tổng (mặc định bật). `HOOKS=false` tắt tất cả.
- `HOOKS_DISABLE="post_remove pre_upgrade"`: tắt riêng từng hook; hook được
  định nghĩa vẫn chạy mặc định.
- `CONFIG_PATHS`/`NOTES`: file profile sở hữu và ghi chú hiện sau khi cài.
- `REMOVE_CONFIG_PROMPT=true`: hỏi trước khi chuyển `CONFIG_PATHS` vào thùng
  rác khi remove (mặc định bật; câu hỏi mặc định Không).
- Vòng đời hook và API `pnix_hook_*`: xem `docs/hooks-guide.vi.md`.

Khi profile có `WARNING`, `pnix-install` in cảnh báo rồi hỏi:

```text
Continue installing 'desktop'? [y/N]
```

Enter = **không cài** (mặc định an toàn). Gõ `y` để tiếp tục. Trong CI/script,
dùng `pnix-install -y desktop` sau khi đã đọc cảnh báo.

## 6. Cài, gỡ và dọn

```bash
pnix-install desktop     # cài
pnix-install -f desktop  # ép build lại và cài đè metapackage (làm mới .meta + snapshot)
pnix-install -a          # cài mọi profile đang bật
pnix-remove desktop      # gỡ metapackage, giữ định nghĩa
pnix-remove -u desktop   # gỡ và lưu profile local vào local/unused/
pnix-gc                  # dọn gói mồ côi, symlink gãy
pnix-recover desktop     # dựng lại snapshot thiếu hoặc hỏng
```

`-a` chỉ đọc `local/profiles/<distro>/`. Profile chỉ nằm trong thư mục cached
sẽ không được cài hàng loạt; hãy bật nó bằng `pnix-install <name>` trước. Gỡ
profile upstream chỉ xoá symlink local; định nghĩa upstream vẫn còn.

Nếu snapshot đã cài bị thiếu hoặc hỏng, `pnix-recover <name>` dựng lại từ
định nghĩa hiện tại (`--all`, `--dry-run`, `--yes`). Lệnh này không chạy
hook và không đổi package; `pnix-remove`/`pnix-gc` cần snapshot để dọn
side effect.

Khi user khác trên cùng máy dùng chung `PNIX_TOKEN` (Case D), hoặc khi bạn
muốn đổi token mới, `pnix-recover --rotate-token` tạo token không trùng, ghi
vào file state và cài lại từng gói của bạn dưới token mới mà không chạy hook.
Dùng `--from-token <HEX>` để chuyển các gói còn mang token cũ, và `--dry-run`
để xem trước kế hoạch. Gói của user khác không bao giờ bị đụng tới.

Một số cờ hữu ích:

- `-f/--force` (install): ép build lại và cài đè metapackage (làm mới `.meta` và snapshot, chạy `pre_upgrade`/`post_upgrade` với `PNIX_HOOK_REASON=reinstall`, không ghi đè gói con trong `DEPS`).
- `-n/--dry-run` (gc): chỉ in kế hoạch, không xoá gì.
- `-y/--yes`: tự đồng ý câu hỏi (dùng cẩn thận).
- `--assume-no`: tự từ chối; thắng cờ đồng ý.
- `--no-hooks`: bỏ qua hook cho lần chạy đó.
- `--`: mọi cờ sau dấu này được chuyển nguyên cho package manager.

### Cập nhật gói

Khi profile không đổi, pnix giữ nguyên version metapackage và có thể làm mới
các gói mà nó kéo theo thay vì build lại:

```bash
pnix-install desktop --update      # cập nhật gói của profile
pnix-install -a -y                 # cập nhật mọi profile đang bật, không hỏi
pnix-install fcitx5-lotus -- -Suf  # cập nhật toàn hệ thống kiểu xbps
```

Khi chạy tương tác, profile đã up to date sẽ hỏi
`Update installed packages? [Y/n]`; Enter là có. Lần chạy non-interactive bỏ
qua cập nhật trừ khi có `-u`, `-y`, hoặc `PNIX_UPDATE=1`; `--assume-no` luôn bỏ
qua. Profile có `REPOS` (chỉ Void/xbps) sẽ chuyển repo đó vào lệnh cập nhật,
nhờ vậy gói từ kho ngoài nhận được version mới.

pnix **không bao giờ** xoá đệ quy dependency. Dọn gói mồ côi là việc của
`pnix-gc`, và mặc định luôn hỏi trước.

## 6b. Cập nhật chính pnix

```bash
pnix-update              # cập nhật cores và profiles sau khi xác nhận
pnix-update --check      # exit 1 nếu có bản mới
pnix-update --dry-run    # xem commit mới, không pull
pnix-update --no-profiles
```

`pnix-update` chỉ fast-forward git checkout. Nó từ chối repo có thay đổi tracked
hoặc lịch sử phân nhánh, và không bao giờ chạy `git reset`, `stash`, hay
`clean`.

Mọi lệnh pnix khác kiểm tra bản mới tối đa mỗi 24 giờ. Nó chỉ fetch và in nhắc;
hỏi trước khi pull. Lần kiểm tra tự động này không bao giờ hỏi credential của
git, nên máy chưa cấu hình credential helper sẽ bỏ qua im lặng thay vì hỏi
username GitHub. Tắt bằng `PNIX_SELF_UPDATE_CHECK=0` hoặc chỉ nhắc bằng
`PNIX_SELF_UPDATE_PROMPT=0`.

## 6c. Đồng bộ profile local với upstream

Khi sửa profile upstream, pnix copy sang `local/` và ghi `.pnix-origin`. Sau
`pnix-update`, so sánh hai bên:

```bash
pnix-profile-sync --check          # liệt kê trạng thái local/upstream
pnix-profile-sync --diff office    # xem khác biệt
pnix-profile-sync --take-upstream office
```

Trạng thái: `đã mới nhất`, `chỉ local thay đổi`, `upstream có thay đổi`,
`cả hai thay đổi`, `upstream đã xoá`, `thiếu origin`. Mặc định không ghi.
`--take-upstream` backup profile local vào `local/backup/` trước; lần chạy
non-interactive chỉ ghi đè khi có `--take-upstream -y`.

## 6d. Gửi profile lên upstream

```bash
pnix-contribute office
pnix-contribute --all --dry-run
pnix-contribute --all-distro --no-gh
```

`pnix-contribute` clone upstream vào `~/.cache/pnix/`, chỉ copy định nghĩa
`cached_profiles/<distro>/<name>/`, hiện diff, rồi push branch
`contrib/profiles` lên fork. PR nhắm vào branch `contrib/review` của upstream.
Không copy symlink `profiles/` hay `.pnix-origin`, không push `main`, không chạy
hook. Có `gh` thì tạo PR; không có thì in URL compare. Dùng `--dry-run` để xem
trước, `--keep` giữ workspace, `--no-gh`/`--no-pr` để chỉ dùng git.

## 7. Ngôn ngữ log

pnix hỗ trợ catalog log riêng cho từng ngôn ngữ:

```text
lang/
├── en/     # English
└── vi/     # Tiếng Việt
```

Mỗi file chứa các dòng `key|mẫu printf`, ví dụ:

```text
msg.skipped_profile|Skipped profile '%s'.
```

Chọn ngôn ngữ bằng `~/.config/pnix/config`:

```bash
PNIX_LANG=vi
```

hoặc tạm thời:

```bash
PNIX_LANG=vi pnix-install desktop
```

Không có bản dịch cho một key → pnix dùng bản tiếng Anh. Muốn thêm ngôn ngữ mới,
tạo `lang/<code>/` với cùng bộ key.

### Giao diện tương tác

pnix dùng `gum` và `fzf` đi kèm cho hộp chọn, xác nhận và spinner.
`pnix-install` và `pnix-remove` mở hộp chọn khi chạy không tham số trên
terminal.

```bash
PNIX_UI=plain pnix-install      # chỉ prompt Bash
PNIX_UI_HEIGHT=25% pnix-remove  # hộp chọn thấp hơn
```

Mỗi lệnh in header thương hiệu 3 dòng khi stdout là terminal. Có gum thì header
là hộp rounded SLS08; không có thì in text thường. Header chỉ hiện một lần cho
mỗi lần chạy pnix, nên lệnh gọi script pnix khác không in lặp.
`PNIX_HEADER=off` tắt, `always` in cả khi không có TTY (tránh dùng khi pipe),
`auto` là mặc định. Các cờ máy đọc như `--names`, `--plain`, `--tsv` bỏ qua
header.

Lệnh tương tác in một banner ngắn gồm lệnh, truy vấn, số kết quả và nguồn.
`--plain`, `--names` và `PNIX_NO_PROMPT=1` bỏ qua banner.
Thông báo thành công/lỗi dùng khung màu; khi không có gum thì thành dòng
`[OK] ...` và `[ERROR] ...`.
Lệnh dài chạy dưới spinner; khi lỗi pnix in các dòng cuối của log kèm
đường dẫn log. Các lệnh cần quyền quản trị chạy trực tiếp, không qua spinner,
để prompt mật khẩu `sudo`/`doas` luôn hiện và nhận được phím gõ.
Các lệnh tương tác đi theo một thứ tự: banner, chọn, hành động, xác nhận,
spinner, kết quả.

`PNIX_UI` nhận `auto` (mặc định), `gum`, `fzf`, hoặc `plain`.
`PNIX_UI_HEIGHT` là phần trăm cho `fzf`, hoặc số dòng/phần trăm cho `gum`.
Khi không có TTY hoặc đặt `PNIX_NO_PROMPT=1`, pnix luôn dùng prompt Bash an
toàn. `FZF_DEFAULT_OPTS` được thay bằng palette SLS08 để fzf và gum cùng
một giao diện; export giá trị riêng sau khi khởi động nếu muốn đổi màu.
Binary lấy từ `vendor/`, không dò `PATH`; chỉ dùng
`PNIX_GUM_BIN`/`PNIX_FZF_BIN` khi kiểm thử.

`-h`/`--help` render file help markdown bằng `gum format` với theme đi kèm
(heading `▌`/`▸` nổi bật, màu SLS08). Văn xuôi được wrap tại ranh giới từ,
inline code giữ nguyên, code fence không bị đụng, và có đường kẻ phân tách
help của lệnh với help của backend. Bảng rộng hơn terminal đổi thành list;
bảng vừa màn hình giữ nguyên. Khi nội dung đã render dài hơn chiều cao
terminal, pnix mở `gum pager` (cuộn, `/` để tìm, `q` để thoát); help ngắn in
thẳng ra màn hình. `PNIX_UI_MARKDOWN` nhận `auto` (mặc định), `pager` (luôn mở
pager), hoặc `plain` (in thô). `PNIX_UI_MARKDOWN_LINES` đổi ngưỡng mở pager
(`0` = luôn mở); `PNIX_UI_MARKDOWN_WIDTH` đổi chiều rộng wrap. Nếu không đo
được chiều cao terminal, pnix coi như 24 dòng; nếu không có width, pnix lấy
chiều rộng terminal trừ indent của gum. Khi không có TTY hoặc đặt
`PNIX_NO_PROMPT=1`, help được in thô để pipe và log vẫn sạch; `NO_COLOR` tắt
màu.

## 8. Xử lý sự cố

**`pnix-*: command not found`**

- Cài cho user: kiểm tra `echo $PATH` có chứa `$HOME/.local/bin` không; mở
  terminal mới hoặc chạy `source ~/.bashrc`.
- Cài toàn hệ thống: kiểm tra `echo $PATH` có chứa `/usr/local/bin` không.
- Chạy lại `make install` (hoặc `./install.sh --user`) trong thư mục pnix.

**`Permission denied`**

- Không dùng `sudo` cho `pnix-init/install/remove/gc`.
- Nếu file trong repo thuộc root (do từng chạy sudo), sửa quyền:
  `sudo chown -R "$USER":"$USER" /đường/dẫn/pnix`.

**`Profile 'x' not found`**

- Kiểm tra tên: `pnix-list` (hoặc `pnix-list --details <name>`).
- Profile local nằm trong `local/cached_profiles/<distro>/`; profile upstream
  nằm trong `cached_profiles/<distro>/`. Bật bằng `pnix-install <name>`.

**Không tìm thấy editor**

- Chạy `make configure` để chọn editor, hoặc cài `nano`/`vim`, hoặc đặt micro
  trong `vendor/micro/`.

**Hook bị tắt**

- `HOOKS=false` hoặc `--no-hooks` tắt tất cả; `HOOKS_DISABLE` chỉ tắt các hook
  được liệt kê. pnix in `[WARN]` nếu hook có thật nhưng bị bỏ qua.

**Câu hỏi `[y/N]`**

- Enter luôn là lựa chọn an toàn (Không).
- Không chạy được tương tác? Dùng `-y` khi đã hiểu cảnh báo, hoặc
  `PNIX_NO_PROMPT=1` (trả lời mặc định Không) cho CI.

## 9. An toàn và giới hạn

- pnix không tự thêm repo hệ thống; profile Void/xbps khai báo repo ngoài qua
  `REPOS`.
- Build từ source cần `void-packages` và có thể mất vài phút/lần đầu.
- Profile là bash và được source; chỉ dùng profile bạn tin tưởng.
- Kiểm tra `WARNING`, `REPOS`, `SRC_DEPS` (hai field sau chỉ có ở xbps) trước
  khi cài profile lạ.
- Dự án đang thử nghiệm; sao lưu dữ liệu quan trọng trước thay đổi lớn.

## 10. Từ điển nhanh

| Thuật ngữ | Nghĩa |
| --- | --- |
| Profile | File mô tả nhóm gói cần cài. |
| Metapackage | Gói mồi không chứa code, chỉ kéo dependency. |
| Repo | Kho chứa gói phần mềm. |
| Hook | Hàm chạy quanh cài/gỡ (`pre_*`, `post_*`, `final_cleanup`). |
| VUR | Void User Repository, kho do người dùng cộng đồng quản lý. |
| `PNIX_LANG` | Mã ngôn ngữ log/help (`en`, `vi`, ...). |

## 11. Tiện ích nhỏ cho desktop

`recent-folders` giữ hai bookmark trong hộp thoại file của GTK:

- `00_Recent` mở thư mục của file vừa mở hoặc lưu gần nhất.
- `01_Recent_Folders` liệt kê năm thư mục gần đây nhất.

```sh
pnix-install recent-folders
# đăng xuất và đăng nhập lại để watcher bắt đầu chạy
pnix-remove recent-folders
```

Watcher chỉ đọc `~/.local/share/recently-used.xbel` trên máy, không gửi dữ
liệu đi đâu. Phiên bản này chỉ hỗ trợ hộp thoại GTK; KDE sẽ làm sau.

Profile `copy-image-to-clipboard` thêm menu chuột phải để chép pixel ảnh thay
vì đường dẫn file:

```sh
pnix-install copy-image-to-clipboard
```

Hook cài đặt ghi action cho từng file manager tìm thấy trong Thunar, Nemo và
Dolphin; cài thêm file manager thì gỡ rồi cài lại profile. Helper dùng chung
chép ảnh qua GTK nên ứng dụng văn phòng thấy cả `image/bmp`, `image/tiff` lẫn
`image/png`, trên X11 và Wayland. Khởi động lại file manager nếu menu chưa
xuất hiện ngay.

Xem thêm help từng lệnh (`pnix-install -h`).
