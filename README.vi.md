<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](README.md) | **Tiếng Việt**

# pnix — A Poor Man's Nix

**Đóng gói kinh nghiệm của người am hiểu thành bộ cài dễ như ăn bánh — ngay trên chính distro bạn đang dùng.**
*Văn bản thuần. Minh bạch. Không đánh đổi sự tiện lợi bằng trói buộc vào một hệ sinh thái.*

---

## Chiếc lồng giam giữ Linux đến với người dùng phổ thông

Đã bao nhiêu lần bạn tự hỏi: *Tại sao việc cài đủ phần mềm để làm việc trên Linux lại mất công đến vậy?*

Bạn gõ hàng chục dòng lệnh, kéo theo cả tá gói phụ thuộc và tinh chỉnh, để rồi một vài năm sau nhìn lại và không tài nào nhớ nổi mình đã cài chúng vì lý do gì — thứ nào còn dùng, thứ nào là rác.

Càng éo le hơn khi bạn muốn cài Linux cho người thân — vợ, chồng, bố mẹ hay một người bạn — vì thực sự muốn họ có một chiếc máy sạch sẽ, nhẹ nhàng và không bị làm phiền. Ngay lập tức bạn rơi vào thế kẹt kinh điển:

- Dù chọn các **distro "dễ dùng" cho người mới** hay các **distro tối giản, sạch sẽ và ổn định** như Void hay Arch thì với *bạn* rất đơn giản — nhưng người thân không thể tự mở terminal gõ hàng chục dòng lệnh mỗi khi cần cài hay sửa một phần mềm.

Cuối cùng bạn chỉ còn hai lựa chọn dở tệ: hoặc tự biến mình thành **"IT trực chiến" suốt đời** ngồi gõ lại toàn bộ đống lệnh kia trên máy họ; hoặc tìm cách **"thao túng tâm lý"** họ rằng việc thiếu một bộ cài đặt bấm *Next – Next* là chân lý, rằng *"hạnh phúc nằm ở trải nghiệm vọc vạch"*, blah blah...

---

## Sự đánh đổi và cái tên *Poor Man's Nix*

Độ phức tạp trong máy tính chưa bao giờ tự biến mất; mọi công cụ đều chỉ là một sự đánh đổi.

- Nhiều người theo đuổi giấc mơ về một hệ điều hành hay distro mới hoàn hảo hơn. Nghe qua rất đẹp về mặt ý tưởng, nhưng thực tế luôn phũ phàng: *bạn có thể chế ra một chiếc xe mới, nhưng kiếm đâu người làm phụ tùng và sửa chữa, bảo dưỡng xe cho bạn?*

### Vậy quay lại với Linux, ta có gì?

- **Flatpak** hay **Snap** giải quyết bài toán tiện lợi, nhưng đánh đổi bằng dung lượng phình to, phân mảnh và hàng loạt rào cản tích hợp với hệ thống gốc.
- **Nix** hay **GNU Guix** đẹp như một hệ tư tưởng triết học — và đường cong học tập cũng "khó nhằn" không kém. Bạn phải học ngôn ngữ mới, và xử lý hàng tá vấn đề tương thích như trên.

**`pnix` (*A Poor Man's Nix*)** ra đời từ chính trải nghiệm vừa yêu vừa sợ đó với Nix. Lấy cảm hứng từ nix nhưng chọn một sự đánh đổi thực dụng hơn: **chấp nhận lùi một bước ở khả năng tái lập tuyệt đối, để giữ lại 100% sự dễ dùng, gọn nhẹ từ trình quản lý gói của chính distro bạn đang dùng (`xbps`, `apt`, `pacman`).**

Bạn nhận được **khả năng tái lập thực dụng** — đúng bộ phần mềm, đúng kho gói, đúng tinh chỉnh hậu cài đặt — trong khi thừa hưởng trọn vẹn hàng chục nghìn gói phần mềm, bản vá bảo mật và độ tương thích phần cứng có sẵn của distro.

---

## *Khả năng tái lập thực dụng* của `pnix` là cái chi chi?

Hãy tưởng tượng một cách làm khác:

Bạn hoặc một Pro user nào đó xử lý toàn bộ phần khó **đúng một lần** trên máy của mình — chọn đúng gói phần mềm, thêm repo cần thiết, tự động hóa các bước cấu hình sau cài đặt vào một profile văn bản thuần.

Và từ giây phút đó, **không cần SSH, không cần TeamViewer, cũng không cần ngồi gõ lại bất cứ dòng lệnh nào**. Bất cứ ai cũng chỉ cần làm việc đơn giản:

> *"Mở terminal lên, gõ `pnix-flow`, cập nhật rồi chọn cài đặt lại đúng profile là xong."*

---

## Một dự án nhỏ — và bí mật thực sự giúp nó trở nên dễ dùng

> Phần lõi `pnix` cố tình giữ cho thật đơn giản — toàn bộ sức mạnh và giá trị nằm ở kho profile.

Trên thực tế, `pnix` không có phép thuật gì cả. `pnix` chọn để phần lõi đơn giản đến mức nhàm chán: đủ gọn để đọc hiểu trong một buổi, đủ chắc để không làm hỏng máy. Công cụ chỉ là cái khung kết nối ai cũng làm được; thứ người dùng thực sự cần là phần mềm cài xong dùng được ngay. Vì vậy, phần lõi sẽ luôn bị ghìm ở mức tối giản, để gần như toàn bộ công sức được dồn vào việc nuôi dưỡng kho `pnix-profiles`.

Thứ khiến `pnix` trở nên đơn giản với người dùng phổ thông là **sự bất đối xứng độ phức tạp** — **những người dùng có tâm đóng gói kinh nghiệm sử dụng rồi san sẻ lại.**

- Bạn rành Void Linux, bạn đóng gói profile cho Void.
- Một power user khác rành Linux Mint, Debian, Arch hay CachyOS sẽ tạo bộ cài chuẩn xác cho distro của họ.

Không ai phải từ bỏ distro mình yêu thích, và không ai phải gánh cả hệ sinh thái một mình. *Mỗi người am hiểu đi trước một bước, để những người họ quan tâm chỉ cần đi theo bằng phím mũi tên và **Enter***.

---

### Từ một bản Void Linux fresh đến môi trường làm việc hoàn chỉnh

`pnix` không chỉ dùng để gom vài cái tên packages. Với sự hỗ trợ của hooks (các đoạn mã tự động thực thi trước/trong/sau cài đặt) nó có thể cấu hình, fix lỗi, hoặc thêm các script tiện lợi mà khả năng cao bạn sẽ cần.

Từ một hệ điều hành tối giản chỉ vỏn vẹn khoảng 40 gói được cài sẵn thủ công (như Void Linux), các profile có sẵn trong [`pnix-profiles`](https://github.com/Dringaling/pnix-profiles) đã bao phủ được phần lớn nhu cầu thực tế:

- **Làm việc & sử dụng hằng ngày:** Bộ gõ tiếng Việt (`fcitx5-ngosen/lotus`), trình duyệt `brave`, bộ văn phòng `wps-office-src` (kèm tự vá `libfreetype`, bổ sung font thiếu, sửa MIME và fix Wayland), `onlyoffice`, và các gói fonts (`vietnamese-fonts`, `base-fonts`).
- **Công cụ hệ thống & các desktop:** `sys-utilities` (tìm mirror server tối ưu nhất `pnix-mirror-check`, tối ưu dung lượng RAM và giảm hao mòn ssd bằng nén swap `pnix-zramen-config`, `pnix-sysinfo`), cài Desktop Environment (`kde`, `gnome`, `xfce`, `cinnamon`), và các tiện ích desktop nhỏ (`copy-image-to-clipboard`, `recent-folders`).
- **Điều khiển máy từ xa & coding Agent:** `tmux` (menu phiên SSH tương tác + trợ lý đăng nhập Tailscale), `syncthing`, `dev-tools`, và các AI coding agent (`opencode`, `goose`).
- **Chuyển dữ liệu giữa các thiết bị**: `syncthing`, `droppy`, `samba`.

Và vì mỗi profile kết hợp khai báo gói với đầy đủ hooks hỗ trợ, power user hoàn toàn có thể mở rộng cùng một cơ chế đó xa hơn nữa — từ việc đóng gói các dịch vụ tự host cục bộ (như SearXNG) cho tới tự động hóa cầu nối chạy ứng dụng Windows không ma sát (như WinApps với bộ cài/ISO hợp pháp do chính người dùng cung cấp) — tất cả gọn lại thành vài phím mũi tên và **Enter** cho người sử dụng cuối.

---

## Một profile thật trông như thế nào?

Mỗi profile chỉ là một thư mục văn bản thuần gồm file khai báo `.conf` và file `-hooks.sh` tùy chọn. Dưới đây là trích đoạn từ profile thật [`fcitx5-lotus`](https://github.com/Dringaling/pnix-profiles/tree/main/cached_profiles/void/fcitx5-lotus):

```bash
# cached_profiles/void/fcitx5-lotus/fcitx5-lotus.conf
NAME="fcitx5-lotus"
VERSION="1.0_1"
DESC="Fcitx5 Vietnamese Lotus input method (GTK/Qt integration)"
REPOS="https://repo.osowoso.org/x86_64"
DEPS="
  fcitx5-lotus
  fcitx5-lotus-settings
  fcitx5-configtool
  fcitx5-qt5
  fcitx5-qt6
  fcitx5-gtk+2
  fcitx5-gtk+3
  fcitx5-gtk4
"
TAGS="pnix input vietnamese fcitx5 ime desktop"
```

```bash
# cached_profiles/void/fcitx5-lotus/fcitx5-lotus-hooks.sh (trích đoạn)
post_install() {
  sudo modprobe uinput
  echo "uinput" | sudo tee /etc/modules-load.d/uinput-fcitx5-lotus.conf > /dev/null
  # Bật service runit cho user và thêm biến môi trường GTK/Qt/XMODIFIERS một lần
}

post_remove() {
  # Dọn file nạp module uinput, service runit và khóa RSA của kho bên thứ ba
}
```

`pnix` đóng gói profile văn bản thuần này thành một **metapackage gốc** (`pnix-<token>-<NAME>`) do chính trình quản lý gói của distro quản lý — không daemon chạy ngầm, không kho gói độc quyền, không container. Nếu một ngày bạn gỡ bỏ `pnix`, toàn bộ phần mềm đã cài vẫn hoạt động hoàn toàn bình thường.

---

## Distro được hỗ trợ

| Distro (`PNIX_DISTRO`) | Trình quản lý gói gốc (`PNIX_BACKEND`) | Trạng thái |
| --- | --- | --- |
| **Void Linux** | `xbps` (`xbps-create`, `xbps-src`) | **Đang dùng hằng ngày** — kiểm thử đầy đủ (`v0.1.0`) |
| Debian, Ubuntu, Linux Mint, antiX | `apt` (`equivs-build`) | Đã có driver (đang hoàn thiện) |
| Arch Linux, Artix, CachyOS, EndeavourOS | `pacman` (`makepkg`) | Đã có driver (đang hoàn thiện) |

---

## Bắt đầu trong 2 bước

### Bước 1: Cài đặt (1 dòng lệnh)

Mở terminal và chạy lệnh sau (cài gọn trong `~/.local/share/pnix` và `~/.local/bin`, không đụng vào thư mục hệ thống):

```sh
curl -fsSL https://raw.githubusercontent.com/Dringaling/pnix-installer/main/pnix-install.sh | bash
```

Chạy `pnix-update` bất cứ lúc nào để nâng cấp (profile cá nhân, cấu hình và snapshot nằm riêng trong thư mục XDG nên không bao giờ bị ghi đè). Cần tải file nén offline, kiểm tra `SHA-256`, cài từ `git` hay xem bố cục XDG? Xem [Cài đặt chi tiết & Cấu trúc thư mục](docs/getting-started.vi.md).

### Bước 2: Sử dụng (chỉ cần đọc và bấm Enter)

Để sử dụng hằng ngày, **bạn không cần nhớ bất kỳ cờ (flag) lệnh nào**. Chỉ cần nhớ đúng **2 lệnh**:

1. **Tìm kiếm và cài đặt phần mềm:**
   ```sh
   pnix-flow
   ```
   Tìm profile hoặc gói phần mềm, đọc phần xem trước, chọn bằng phím mũi tên và bấm **Enter** — `pnix-flow` sẽ dẫn bạn qua từng bước cho đến khi cài xong trọn bộ.

2. **Xem, cập nhật, cài lại hoặc gỡ sạch những gì đã cài:**
   ```sh
   pnix-list
   ```
   Duyệt profile cục bộ và gói đã cài kèm khung xem trước trực tiếp, rồi chọn thao tác (`Cài`, `Cập nhật`, `Cài lại`, `Sửa`, `Gỡ`, `Archive`) ngay trên menu.

*(Mẹo: Gõ `pnix` bất cứ lúc nào để mở lại nhanh trang hướng dẫn này; khi đóng trên TTY sẽ mở menu tương tác gợi ý lệnh.)*

<details>
<summary><strong>Dành cho Power User: Nhóm lệnh thực thi cốt lõi</strong> (xem đủ 20 lệnh &amp; cờ tại <a href="docs/cli-reference.vi.md">docs/cli-reference.vi.md</a>)</summary>

| Lệnh | Chức năng |
| --- | --- |
| `pnix-search <từ khóa>` | Tìm trên profile, catalog và kho gói của backend kèm khung xem trước `fzf`. |
| `pnix-install <tên...>` | Kiểm tra, đóng gói và cài một hoặc nhiều profile (`-u` cập nhật, `-f` cài lại, `--no-hooks`). |
| `pnix-remove <tên...>` | Gỡ metapackage của profile mà không xóa đệ quy phụ thuộc (`--gc` để dọn rác ngay sau đó). |
| `pnix-gc` | Dọn symlink hỏng, snapshot lỗi thời (`--prune`) và các gói mồ côi không còn dùng tới. |
| `pnix-init [tên]` | Khởi tạo profile mới từ template chuẩn của distro (`--full` / `--min`). |
| `pnix-edit [tên]` | Chọn, fork (nếu là upstream) và sửa `<tên>.conf` / `<tên>-hooks.sh` kèm kiểm tra cú pháp. |

Ngoài ra còn có: `pnix-update`, `pnix-profile-sync` (đồng bộ 3 chiều), `pnix-contribute` (đóng góp profile lên upstream), `pnix-recover`, và `pnix-why`. Chạy `<lệnh> -h` hoặc xem [Danh mục đầy đủ 20 lệnh CLI & Scripting](docs/cli-reference.vi.md).

</details>

---

## Tìm kiếm hiểu ý bạn (tiếng Anh hoặc tiếng Việt)

- **Sẵn 9.600+ gói của Void được gắn tags**: ~8.700 gói chính thức của Void cùng ~870 gói phổ biến từ cộng đồng *không có* trong kho chính thức, đã gắn tags và mô tả sẵn.
- **Nhanh**: khởi tạo 1–2 giây, tải preview khoảng 8 ms.
- **Gõ tự nhiên**: `go tieng viet`, `chụp màn hình`, `pdf editor` đều ra đúng gói (vd. `fcitx5-unikey`), trong khi `xbps-query -Rs` chỉ khớp chuỗi trong tên/mô tả.
- **Giảm ma sát khi đóng gói bộ cài**: tìm trong `pnix-search`/`pnix-flow`, thêm vào bản nháp rồi tạo hoặc cập nhật profile ngay trong trình chọn.

Xem thiết kế tại [Tìm kiếm & Khám phá](docs/search-and-discovery.vi.md).

---

## Câu hỏi thường gặp (FAQ)

<details>
<summary><strong>1. Tại sao pnix dùng menu terminal tương tác mà không làm giao diện đồ họa (GUI)?</strong></summary>

Trên Linux, sớm muộn gì bạn cũng sẽ mở terminal để cài đặt hoặc sửa lỗi. Thay vì cố giấu terminal sau một lớp GUI cồng kềnh (dễ vỡ giao diện giữa GTK/Qt/Wayland và kéo theo nhiều thư viện phụ), `pnix` tập trung làm cho **chính terminal trở nên dễ dùng**: menu phím mũi tên kèm xem trước trực tiếp, chạy đồng nhất từ desktop đầy đủ, máy cấu hình yếu đến phiên SSH từ xa. Nhờ giấy phép **MPL-2.0**, các bên thứ ba cũng hoàn toàn tự do xây dựng lớp GUI riêng trên nền `pnix` nếu muốn.

</details>

<details>
<summary><strong>2. Tại sao Void Linux được ưu tiên trước Linux Mint/Ubuntu hay Arch/CachyOS?</strong></summary>

Vì Void Linux (`xbps`) là hệ điều hành tác giả dùng hằng ngày, và mọi luồng cài đặt, gỡ bỏ, snapshot hay khôi phục đều được tự kiểm tra và dùng trên máy cá nhân trước khi được coi là ổn định. Phần frontend hoàn toàn trung lập với backend; driver cho `apt` và `pacman` đã có đủ khung tính năng và đang được hoàn thiện để đưa vào kiểm thử cho mốc `v1.0`.

</details>

<details>
<summary><strong>3. Sự minh bạch của pnix đến từ đâu — và lộ trình kỹ thuật ra sao?</strong></summary>

Sự minh bạch của `pnix` nằm ở ba cam kết bất biến: **profile khai báo bằng văn bản thuần**, **script `-hooks.sh` độc lập dễ đọc**, và **hiển thị rõ câu lệnh gốc của trình quản lý gói** (`--dry-run` / verbose). Kể cả khi lõi đọc dữ liệu/tìm kiếm (`libexec/pnix-core`) chạy bằng file biên dịch từ Go, phần lõi vẫn rất nhỏ và đi kèm profile `pnix-dev` giúp bạn sửa thẳng mã nguồn Go và biên dịch lại chỉ trong vài giây (`make build-core`, `make test-go`).

`v1.0` kết hợp lõi Go chỉ-đọc (`libexec/pnix-core`) với driver Bash điều phối; `v2.0` chuyển tiếp phần điều phối ghi sang Go cùng định dạng **TOML** (kèm công cụ tự chuyển từ `.conf`, vẫn giữ `-hooks.sh` bằng Bash), rồi đóng băng lõi để dồn toàn lực cho `pnix-profiles` và tối giản trải nghiệm tương tác (`v3.0` TUI thuần Go chỉ là tầm nhìn dài hạn về sau). Xem chi tiết tại [ROADMAP.vi.md](ROADMAP.vi.md).

</details>

<details>
<summary><strong>4. pnix có thay thế trình quản lý gói gốc hay khóa tôi vào hệ sinh thái của nó không?</strong></summary>

**Không.** `pnix` không chạy daemon ngầm, không tạo kho gói riêng và không dùng container. Mọi phần mềm đều do `xbps`, `apt` hoặc `pacman` gốc cài và quản lý thông qua metapackage chuẩn. Nếu một ngày bạn gỡ bỏ `pnix`, toàn bộ phần mềm đã cài vẫn hoạt động hoàn toàn bình thường.

</details>

<details>
<summary><strong>5. Gỡ một profile có làm xóa nhầm gói đang được hệ thống, profile khác dùng chung, hay gói tôi đã cài thủ công trước đó không?</strong></summary>

**Không.** Lệnh `pnix-remove` chỉ gỡ duy nhất metapackage đại diện cho profile đó và **không bao giờ** xóa đệ quy các gói phụ thuộc. Các gói mồ côi chỉ được dọn khi bạn chủ động chạy `pnix-gc` (hoặc chạy lệnh dọn rác của trình quản lý gói gốc) — vì vậy nếu bạn đã cài tay gói `A` trước đó, sau khi cài rồi gỡ một profile cũng cần gói `A` và chạy `pnix-gc`, gói `A` vẫn còn nguyên vẹn.
</details>

---

## Đóng góp cho `pnix`

Nếu bạn muốn đóng góp cho `pnix`, đừng cố làm phần lõi thông minh hay phức tạp hơn — hãy chia sẻ một profile mà chính bạn đang dùng ổn hằng ngày. Một tính năng mới trong lõi chỉ phục vụ vài người, nhưng một profile gọn gàng giúp hàng trăm người đi sau không phải lặp lại mớ rắc rối bạn từng trải qua.

---

## Tài liệu & Lộ trình

- **[Lộ trình phát triển & Non-Goals](ROADMAP.vi.md)** — Trọng tâm `pnix-profiles`, lộ trình `v1.0` → `v2.0` → `v3.0` & triết lý phần mềm có điểm dừng.
- **[Kiến trúc kỹ thuật](docs/architecture.vi.md)** — Chi tiết bất biến kiến trúc, metapackage và lộ trình chuyển đổi Go/TOML.
- **[Cài đặt chi tiết & Cấu trúc thư mục](docs/getting-started.vi.md)** — File nén Releases, kiểm tra SHA-256, cài từ `git`, bố cục XDG và bộ font đi kèm.
- **[Tìm kiếm & Khám phá](docs/search-and-discovery.vi.md)** — Thiết kế tìm kiếm 3 lớp và định dạng catalog.
- **[Hướng dẫn người dùng đầy đủ](docs/user-guide.vi.md)** — Quy trình tìm kiếm, tạo/sửa profile, đồng bộ và đóng góp.
- **[Hướng dẫn viết Hooks](docs/hooks-guide.vi.md)** — Vòng đời hook và API `pnix_hook_*` cho người tạo profile.
- **[Danh mục 20 lệnh CLI & Scripting](docs/cli-reference.vi.md)** — Toàn bộ lệnh, cờ tùy chọn, khôi phục snapshot và chế độ tự động.
- **[Kiến trúc & Đóng góp mã nguồn](CONTRIBUTING.md)** — Bố cục 3 repo, bộ test BATS, lint và quy chuẩn đóng góp.
- **[Nhật ký thay đổi](CHANGELOG.md)** — Lịch sử các phiên bản (`v0.1.0`+).

## Giấy phép

- Script, test, Makefile và trình cài đặt: **MPL-2.0** (xem [LICENSE](LICENSE))
- Dữ liệu profile trong `pnix-profiles`: **CC0-1.0**
- Bộ font terminal tùy chọn đi kèm (JetBrainsMonoNL Nerd Font Mono & Noto Sans): **OFL-1.1**
