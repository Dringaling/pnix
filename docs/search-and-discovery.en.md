<!-- SPDX-FileCopyrightText: 2026 Dringaling -->
<!-- SPDX-License-Identifier: MPL-2.0 -->

> **Language:** **English** | [Tiếng Việt](search-and-discovery.vi.md)

# Search & Discovery

`pnix-search`, `pnix-flow` and `pnix-select` share one engine (`libexec/pnix-core query`) that reads plain-text TSV catalogs from `pnix-profiles/catalog/`.

## Numbers

| Item | Value |
| --- | --- |
| Official Void packages | ~8,700 (`void-official.tsv`) |
| Community packages not in the official repo | ~870 (`void-community.tsv`) |
| Upstream profiles | `void-profiles.tsv` |
| Startup | 1–2 s |
| Preview load | ~8 ms (static TSV, no live query for the default fields) |

## The 3-layer search

| Layer | What it does | Data |
| --- | --- | --- |
| **L1 – Phrase expansion** | Folds Vietnamese diacritics (`đ`, accents), then matches the *longest phrase* (≤ 4 words) and expands it into groups: `,` = OR, `+` = AND, `#tag`. `go tieng viet` → `#input,ime,fcitx5,ibus + #vi,vietnamese`. | `catalog/keyword-map.tsv` |
| **L2 – Tags** | `#tag` matches exact tag elements only, using one shared vocabulary for every distro and language. | `catalog/taxonomy.toml` + `tags` column |
| **L3 – Filter & rank** | Substring match over 7 fields (`name`, `tags`, `scope`, `repo_id`, `desc`, `desc_overlay`, `long_desc`), subsequence fuzzy only on `name`/`tags`, then additive scoring: profiles and local entries first, then official, then community. | `Weights` in `pnix-core` |

Debug with `--explain` (shows the groups) and `--explain-score` (shows score breakdown).

## Why it easily scales to other languages

The vocabulary lives in **data, not in package descriptions**:

- To support a new language, add its phrases to `keyword-map.tsv` (one line per phrase, ASCII-folded). Every package is reachable immediately; no per-package translation and no new tags.
- Tags stay centralized and English-only. Languages map to tags, packages map to tags, and the two sides meet in the middle.
- Optional localized display text goes to `catalog/<distro>/lang/<lang>/<distro>-desc-override.tsv`; it never overwrites the original `desc`, so English and local-language search both keep working.
- Everything is plain UTF-8 TSV/TOML: diff-friendly, community-editable and easy to extend, validated by `scripts/catalog-check.sh`.

## Versus `xbps-query -Rs`

| | `xbps-query -Rs` | pnix search |
| --- | --- | --- |
| Matching | One literal string on name/description | Phrase → synonyms + tags + fuzzy |
| Language | English words in the description only | English and Vietnamese (folded), extensible |
| Intent (`pdf editor`) | Only if the words appear | Resolved via tags and phrases |
| Scope | Official repos | Official + community + your profiles |
| Result | Flat list | Ranked, with preview, installed status, tags |
| Next step | Copy the name by hand | Add to cart or draft, create/update a profile |

## Less friction to package a profile

`pnix-flow` and `pnix-search` turn *finding* into *packaging*: select packages (multi-select), they go into a draft, and the draft becomes a new profile (or merges into an existing one), minimizing hand-editing .conf or the hassle of saving and locating files to open.
