<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](hooks-guide.en.md) | **Tiếng Việt**

# Viết hook cho profile

Hook là các hàm Bash chạy quanh `pnix-install` và `pnix-remove`. Chúng nằm
trong `<name>-hooks.sh` cạnh `<name>.conf` (viết inline trong `.conf` vẫn chạy,
nhưng file hooks thắng khi trùng tên).

## Vòng đời

| Hook | Chạy khi | Lỗi thì sao |
| --- | --- | --- |
| `pre_install` | trước khi cài mới | abort; symlink profile được rollback |
| `post_install` | sau khi cài mới | abort; không ghi build record |
| `pre_upgrade` | trước khi nâng cấp | abort |
| `prune` | sau khi build bản nâng cấp, trước `post_upgrade`, chỉ khi profile đổi | abort; bản chụp cũ còn |
| `post_upgrade` | sau khi nâng cấp thành công | abort; record cũ còn |
| `pre_remove` | trước khi gỡ package | abort; package và record còn |
| `post_remove` | sau khi gỡ package | abort; frontend giữ entry profile |
| `final_cleanup` | mọi lần driver thoát, kể cả lỗi và skip | chỉ warn; giữ exit code gốc |

`prune` thấy `PNIX_OLD_PROFILE_DIR` (bản chụp đã cài) và
`PNIX_NEW_PROFILE_DIR` (bản chụp đang dựng); hook chỉ được xoá phần chênh
lệch và phải idempotent. `OWNED_PATHS` bị bỏ khỏi manifest được dọn tự
động trừ khi còn trong `CONFIG_PATHS` hoặc thuộc bản chụp khác.

Cài mới và nâng cấp loại trừ nhau. Lần cài bị skip vì up-to-date không chạy
pre/post hook, nhưng vẫn chạy `final_cleanup`. `pnix-gc`, `pnix-list` và
`pnix-why` không chạy hook.

## Bật và tắt

```sh
HOOKS=true                 # công tắc tổng (mặc định: bật)
HOOKS_DISABLE="post_remove pre_upgrade"
```

- Hook nào được định nghĩa thì chạy; liệt kê hook muốn tắt trong
  `HOOKS_DISABLE`. Không phân biệt hoa thường, chấp nhận `post_install()`.
- `HOOKS=false` tắt tất cả. `--no-hooks` thắng mọi thứ.
- Hooks file không thể đổi `HOOKS`/`HOOKS_DISABLE`; giá trị lấy từ `.conf`.
- Hook bị tắt sẽ bị bỏ qua; nếu hàm tồn tại, pnix in cảnh báo.

## Hook thấy gì

```text
NAME PKG_NAME PKG_VERSION PKG_TOKEN
PNIX_CONF_FILE PNIX_PROFILE_DIR
PNIX_HOOK PNIX_HOOK_PHASE PNIX_HOOK_REASON
PNIX_HOOK_RESULT          # chỉ final_cleanup: ok | failed:<code>
PNIX_ROOT PNIX_PROFILES_ROOT PNIX_DISTRO PNIX_BACKEND
PNIX_ASSUME_YES PNIX_ASSUME_NO     # 1 khi có -y / --assume-no
PNIX_OWNED_CLEANUP         # 1 khi pnix-remove; đừng xoá OWNED_PATHS
PNIX_UI PNIX_UI_PICKER PNIX_UI_HEIGHT PNIX_GUM_BIN PNIX_FZF_BIN
```

Khi `pnix-remove`/`pnix-gc` chạy, `PNIX_PROFILE_DIR` trỏ vào bản chụp đã
cài, không phải định nghĩa hiện tại trong `pnix-profiles`.

Dùng `return 1` để abort. Không gọi `exit`: hook chạy trong tiến trình driver.

## API UI

Hook gọi `pnix_hook_*`; không gọi trực tiếp `pnix_ui_*`, `gum`, `fzf` hay
`log_*_t`.

| Hàm | Vai trò |
| --- | --- |
| `pnix_hook_banner <title> [subtitle]` | khung tiêu đề; im lặng khi `PNIX_NO_PROMPT=1` |
| `pnix_hook_ok <text>` | khung thành công; fallback `[OK]` |
| `pnix_hook_err <text>` | khung lỗi; fallback `[ERROR]`; trả 0 |
| `pnix_hook_confirm <prompt> [--default no]` | hỏi Có/Không, mặc định Không |
| `pnix_hook_assume_yes` | trả 0 khi có `-y` |
| `pnix_hook_assume_no` | trả 0 khi có `--assume-no` |
| `pnix_hook_ask <prompt> [--default TEXT]` | nhập một dòng |
| `pnix_hook_menu [--multi]` | menu hành động ngắn (gum) |
| `pnix_hook_pick [--multi]` | lọc/chọn danh sách dài (mặc định fzf) |
| `pnix_hook_spin <title> -- cmd...` | spinner cho lệnh non-interactive |
| `pnix_hook_info/warn/error <text>` | dòng `[INFO]`/`[WARN]`/`[ERROR]` |
| `pnix_hook_msg <key> <default> [args...]` | text đã dịch của hook |

Quy tắc:

- `pnix_hook_err` trả `0`; hook phải tự `return` mã lỗi nếu muốn abort.
- `pnix_hook_confirm` trả yes khi có `-y` và no khi có `--assume-no`;
  `--assume-no` thắng nếu cả hai cùng có.
- `pnix_hook_menu`/`pnix_hook_pick` trả `1` khi non-interactive, không đọc
  stdin.
- `pnix_hook_spin` chỉ cho lệnh không cần terminal. Không bọc `elevate`,
  editor hay lệnh hỏi mật khẩu; `pnix_ui_run` tự chạy plain với `elevate`.
- Không đổi `PNIX_UI`, `PNIX_UI_PICKER`, `FZF_DEFAULT_OPTS` trong hook.
- Dùng `pnix_hook_ok` cho thông tin cần thấy trong CI; banner bị tắt khi
  `PNIX_NO_PROMPT=1`.

## Ví dụ

```sh
pre_install() {
  pnix_hook_info "Đang chuẩn bị ${NAME}..."
}

post_install() {
  pnix_hook_ok "Đã cài ${PKG_NAME}"
  if pnix_hook_confirm "Bật service example ngay?"; then
    systemctl --user enable --now example.service
  fi
}

final_cleanup() {
  [ "${PNIX_HOOK_RESULT}" = "ok" ] && pnix_hook_ok "Đã dọn xong"
}
```

## Asset của profile

Profile dạng thư mục có thể mang file phụ trong `assets/` cạnh `.conf`:

```text
local/cached_profiles/void/example/
├── example.conf
├── example-hooks.sh
└── assets/
    └── example-tool
```

Asset chỉ là file text thường; symlink và binary bị từ chối.

Hook đọc qua `$PNIX_PROFILE_DIR`:

```sh
post_install() {
  install -Dm755 "${PNIX_PROFILE_DIR}/assets/example-tool" \
    "$HOME/.local/bin/example-tool"
}
```

- Asset là một phần của digest, nên sửa asset sẽ trigger rebuild.
- Import `.conf` từ ngoài copy luôn thư mục `assets/` bên cạnh.
- Chỉ file thường được hash và copy; symlink bị bỏ qua.
- Profile phẳng `<name>.conf` không có `assets/` riêng.

## File cấu hình và ghi chú

```sh
CONFIG_PATHS="
  $HOME/.config/example
  $HOME/.local/share/example
"
NOTES="
  Đăng nhập lại để áp dụng nhóm mới.
"
REMOVE_CONFIG_PROMPT=true
```

- Cài xong, pnix in đường dẫn và ghi chú trong khung kết quả.
- Khi remove, pnix hỏi có chuyển các đường dẫn vào thùng rác không (mặc định
  Không). Chỉ path dưới `$HOME` được chấp nhận; `..`, glob và symlink bị từ
  chối. Không bao giờ xoá vĩnh viễn.
- `REMOVE_CONFIG_PROMPT=false`, `--no-hooks`, `PNIX_NO_PROMPT=1` hoặc chạy
  non-interactive sẽ bỏ qua câu hỏi.
- `pnix-list --details` hiển thị path và ghi chú.

## File pnix tạo

```sh
OWNED_PATHS="
  $HOME/.local/bin/example-tool
  $HOME/.config/autostart/example.desktop
"
```

- `OWNED_PATHS` liệt kê file pnix tạo (script, desktop entry, autostart).
  `pnix-remove` xoá hẳn với `-y`, chuyển vào trash với `--assume-no`, hoặc hỏi
  `Xoá hẳn / Trash / Giữ lại` (mặc định trash).
- Chỉ file thường và symlink dưới `$HOME` được chấp nhận; thư mục phải dùng
  `CONFIG_PATHS` (trash).
- `--no-hooks` bỏ qua cleanup này; file có thể còn.
- Khi `pnix-remove`, hook thấy `PNIX_OWNED_CLEANUP=1`; đừng `rm -f` các file
  này trong `post_remove`, để `pnix-remove` áp policy.

## Luật manifest

- Mọi side effect lâu dài phải khai báo: `OWNED_PATHS` cho file dưới `$HOME`,
  `CONFIG_PATHS` cho file người dùng (không bao giờ xoá), và `post_remove`/
  `prune` cho tác động hệ thống.
- Đường dẫn phải tĩnh: không glob, `$VAR` tuỳ ý, backtick hay `~user`; dùng `$HOME/...` (tránh `~/...` vì dấu ngoặc kép không bung `~` khi `source` file `.conf`).
- Không đưa file dùng chung (`uca.xml`, `tmux.conf`, `.bashrc`) vào
  `OWNED_PATHS`; quản lý bằng hook với block marker.
- Hai profile đã cài không được khai cùng một đường dẫn `OWNED_PATHS`; lần
  cài thứ hai bị từ chối.
- Bỏ tài nguyên khỏi manifest thì tăng `VERSION` để bản nâng cấp prune; nâng
  cấp không bao giờ xoá `CONFIG_PATHS`.
- `scripts/check-profiles.sh` kiểm tra luật tĩnh/trùng và cảnh báo file dùng
  chung hoặc hook không có đường gỡ.

## Dịch thông báo hook

Thêm `<name>-hooks.<lang>.log` cạnh hooks file:

```text
# myapp-hooks.vi.log
hook.install.done|Đã cài %s
```

- Format: `hook.key|text`; key bắt đầu bằng `hook.`.
- `PNIX_HOOK_LANG` (env > `~/.config/pnix/config` > `PNIX_LANG` > `en`) chọn ngôn ngữ.
- Thiếu key thì fallback tiếng Anh, rồi tới default truyền vào
  `pnix_hook_msg`.
- Dòng lỗi bị bỏ qua; key trùng thì dòng sau thắng.

## Kiểm tra trước khi chia sẻ profile

1. `bash -n <name>-hooks.sh` phải qua.
2. `pnix-list --details <name>` hiện đúng hook, không có `HOOKS_DISABLE` bất
   ngờ.
3. Thử cài, nâng cấp, gỡ trong môi trường tạm.
4. Đọc từng `CONFIG_PATHS`; phải nằm dưới `$HOME` và thuộc profile.
5. `final_cleanup` không được hỏi.
