<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Ngôn ngữ:** [English](search-and-discovery.en.md) | **Tiếng Việt**

# Tìm kiếm & Khám phá

`pnix-search`, `pnix-flow` và `pnix-select` dùng chung một engine (`libexec/pnix-core query`) đọc catalog TSV dạng văn bản thuần trong `pnix-profiles/catalog/`.

## Số liệu

| Mục | Giá trị |
| --- | --- |
| Packages chính thức của Void | ~8.700 (`void-official.tsv`) |
| Pacakges cộng đồng không có trong kho chính thức | ~870 (`void-community.tsv`) |
| Profile upstream | `void-profiles.tsv` |
| Khởi tạo | 1–2 giây |
| Tải preview | ~8 ms (TSV tĩnh, không truy vấn trực tiếp cho các trường mặc định) |

## Tìm kiếm 3 lớp

| Lớp | Làm gì | Dữ liệu |
| --- | --- | --- |
| **L1 – Mở rộng cụm từ** | Bỏ dấu tiếng Việt (`đ`, dấu thanh), khớp *cụm dài nhất* (≤ 4 từ) rồi mở rộng thành nhóm: `,` = HOẶC, `+` = VÀ, `#tag`. `go tieng viet` → `#input,ime,fcitx5,ibus + #vi,vietnamese`. | `catalog/keyword-map.tsv` |
| **L2 – Tag** | `#tag` chỉ khớp đúng phần tử tag, dùng chung một bộ từ vựng cho mọi distro và ngôn ngữ. | `catalog/taxonomy.toml` + cột `tags` |
| **L3 – Lọc & xếp hạng** | Khớp chuỗi con chỉ trên 7 trường (`name`, `tags`, `scope`, `repo_id`, `desc`, `desc_overlay`, `long_desc`), fuzzy chỉ trên `name`/`tags`, rồi cộng điểm: profile và mục local trước, sau đó official, rồi community. | `Weights` trong `pnix-core` |

Gỡ lỗi bằng `--explain` (xem các nhóm) và `--explain-score` (xem chi tiết điểm).

## Vì sao có thể mở rộng sang ngôn ngữ khác dễ dàng

Từ vựng nằm trong **dữ liệu, không nằm trong mô tả từng gói**:

- Thêm hỗ trợ ngôn ngữ mới: chỉ thêm các cụm từ vào `keyword-map.tsv` (mỗi dòng một cụm, đã bỏ dấu). Mọi gói tìm được ngay; không cần dịch từng gói, không cần thêm tag.
- Danh sách tag tập trung và chỉ dùng tiếng Anh. Ngôn ngữ ánh xạ sang tag, packages ánh xạ sang tag, hai phía gặp nhau ở giữa.
- Mô tả packages bản địa hoá (tuỳ chọn) nằm ở `catalog/<distro>/lang/<lang>/<distro>-desc-override.tsv`; không ghi đè `desc` gốc nên tìm bằng tiếng Anh và tiếng bản địa đều hoạt động.
- Toàn bộ là UTF-8 TSV/TOML: dễ xem diff, cộng đồng dễ sửa & bổ xung, kiểm tra bằng `scripts/catalog-check.sh`.

## So với `xbps-query -Rs`

| | `xbps-query -Rs` | Tìm kiếm pnix |
| --- | --- | --- |
| Khớp | Một chuỗi nguyên văn trong tên/mô tả | Cụm từ → từ đồng nghĩa + tag + fuzzy |
| Ngôn ngữ | Chỉ từ tiếng Anh có trong mô tả | Anh và Việt (bỏ dấu), mở rộng sang ngôn ngữ khác được |
| Ý định (`pdf editor`) | Chỉ khi từ xuất hiện | Giải quyết qua tag và cụm từ mở rộng |
| Phạm vi | Kho chính thức | Chính thức + cộng đồng + profile của bạn |
| Kết quả | Danh sách phẳng | Có xếp hạng, preview, trạng thái cài, tag |
| Cách dùng | Chép tên thủ công | Thêm vào giỏ hoặc bản nháp, tạo/cập nhật profile |

## Giảm ma sát khi đóng gói profile

`pnix-flow` và `pnix-search` biến *tìm* thành *đóng gói*: chọn gói (đa lựa chọn), đưa vào bản nháp, lưu bản nháp thành profile mới (hoặc gộp vào profile có sẵn), hạn chế tối đa việc sửa `.conf` bằng tay hay mất công lưu/tìm file để mở.
