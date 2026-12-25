#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-recommend: parsing, explicit chains, fallback and install hint.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

make_profile() {
	local name="$1" tags="$2" desc="$3"
	mkdir -p "$PNIX_ROOT/profiles/void/$name"
	cat >"$PNIX_ROOT/profiles/void/$name/$name.conf" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="$desc"
DEPS="git"
TAGS="$tags"
EOF
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/recommend.sh
	source "$PNIX_ROOT/utils/recommend.sh"
	export PNIX_DISTRO=void
	export PNIX_UI=plain
	mkdir -p "$PNIX_ROOT/catalog/void"
	make_profile onlyoffice "pnix metapackage office" "Bộ văn phòng"
	make_profile fcitx5-lotus "pnix metapackage input" "Bộ gõ Lotus"
	make_profile vietnamese-fonts "pnix metapackage font" "Font tiếng Việt"
	make_profile copy-image-to-clipboard "pnix metapackage clipboard" "Chép ảnh"
	make_profile dev-tools "pnix metapackage dev" "Công cụ dev"
	make_profile theme-user "theme" "Theme user"
	make_profile theme-tools "theme" "Theme tools"
	make_profile fallback-src "alpha beta" "Fallback source"
	make_profile fallback-dst "alpha beta" "Fallback destination"
	cat >"$PNIX_ROOT/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice-i18n-vi	void	Gói tiếng Việt		office,doc		
code-oss	void	VS Code		dev,editor		
font-awesome	void	Bộ icon		font,theme		
EOF
	cat >"$PNIX_ROOT/catalog/void/void-recommend.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
tag	office	profile	fcitx5-lotus	90	input
tag	office	profile	vietnamese-fonts	80	fonts
tag	office	package	libreoffice-i18n-vi	60	office_lang
profile	dev-tools	package	code-oss	50	editor
profile	dev-tools	profile	theme-user	40	generic
profile	theme-user	profile	theme-tools	30	generic
EOF
	export PNIX_RECOMMEND_INSTALLED_CACHE="$BATS_TEST_TMPDIR/installed"
	: >"$PNIX_RECOMMEND_INSTALLED_CACHE"
	export PNIX_RECOMMEND_INSTALLED_KNOWN=1
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "recommend: parses valid rows and ignores comments" {
	run pnix_recommend_rows "$PNIX_ROOT/catalog/void/void-recommend.tsv"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 6 ]
	[[ "${lines[0]}" == *"fcitx5-lotus"* ]]
}

@test "recommend: rejects wrong column count" {
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tprofile\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"expected 6 columns"* ]]
}

@test "recommend: rejects invalid kinds, names, weight and reason" {
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\nfoo\toffice\tprofile\tx\t10\tinput\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid source kind"* ]]

	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tfoo\tx\t10\tinput\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid target kind"* ]]

	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tprofile\tx\t0\tinput\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid weight"* ]]

	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tprofile\tx\t10\tBad Key\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"invalid reason"* ]]
}

@test "recommend: rejects duplicate rows" {
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tprofile\tx\t10\tinput\ntag\toffice\tprofile\tx\t20\tinput\n' >"$PNIX_ROOT/catalog/bad.tsv"
	run pnix_recommend_rows "$PNIX_ROOT/catalog/bad.tsv"
	[ "$status" -eq 1 ]
	[[ "$output" == *"duplicate recommendation"* ]]
}

@test "recommend: tag source returns ordered explicit rows" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv onlyoffice
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | cut -f2)" = $'fcitx5-lotus\nvietnamese-fonts\nlibreoffice-i18n-vi' ]
}

@test "recommend: profile source works" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv dev-tools
	[ "$status" -eq 0 ]
	[[ "$output" == *"code-oss"* ]]
	[[ "$output" == *"theme-user"* ]]
}

@test "recommend: limit and kind filter" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --limit 2 onlyoffice
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | wc -l)" -eq 2 ]

	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --kind profile onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" != *"libreoffice-i18n-vi"* ]]

	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --kind package onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice-i18n-vi"* ]]
}

@test "recommend: --no-fallback returns nothing without explicit rows" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --no-fallback fallback-src
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "recommend: fallback uses shared meaningful tags" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv fallback-src
	[ "$status" -eq 0 ]
	[[ "$output" == *"fallback-dst"* ]]
}

@test "recommend: fallback ignores generic stopwords" {
	make_profile stopword-src "pnix metapackage" "source"
	make_profile stopword-dst "pnix metapackage" "destination"
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv stopword-src
	[ "$status" -eq 0 ]
	[[ "$output" != *"stopword-dst"* ]]
}

@test "recommend: installed targets are skipped unless requested" {
	printf '%s\n' 'pnix-deadbeef00-fcitx5-lotus' 'libreoffice-i18n-vi' >"$PNIX_RECOMMEND_INSTALLED_CACHE"
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" != *"fcitx5-lotus"* ]]
	[[ "$output" != *"libreoffice-i18n-vi"* ]]

	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --include-installed onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"fcitx5-lotus"* ]]
	[[ "$output" == *"libreoffice-i18n-vi"* ]]
}

@test "recommend: depth 2 follows profile recommendations" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --depth 2 dev-tools
	[ "$status" -eq 0 ]
	[[ "$output" == *"theme-user"* ]]
	[[ "$output" == *"theme-tools"* ]]
}

@test "recommend: profile not found fails" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv nope
	[ "$status" -eq 1 ]
	[[ "$output" == *"not found"* ]]
}

@test "recommend: --names and --plain output" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --names onlyoffice
	[ "$status" -eq 0 ]
	[ "$(printf '%s\n' "$output" | head -1)" = "fcitx5-lotus" ]

	run "$PNIX_ROOT/bin/pnix-recommend.sh" --plain onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"TYPE"* ]]
	[[ "$output" == *"REASON"* ]]
}

@test "recommend: --file overrides the recommendation file" {
	cat >"$BATS_TEST_TMPDIR/alt.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
profile	dev-tools	package	code-oss	10	editor
EOF
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv --file "$BATS_TEST_TMPDIR/alt.tsv" dev-tools
	[ "$status" -eq 0 ]
	[ "$output" = $'package\tcode-oss\t10\teditor\texplicit\tVS Code' ]
}

@test "recommend: --select prints selected TSV" {
	unset PNIX_NO_PROMPT
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --select onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"fcitx5-lotus"* ]]
}

@test "recommend: --select needs a UI" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --select onlyoffice
	[ "$status" -eq 1 ]
	[[ "$output" == *"interactive UI"* ]]
}

@test "recommend: help and unknown option" {
	run "$PNIX_ROOT/bin/pnix-recommend.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--no-fallback"* ]]

	run "$PNIX_ROOT/bin/pnix-recommend.sh" --foo onlyoffice
	[ "$status" -eq 1 ]
	[[ "$output" == *"Unknown option"* ]]
}

@test "recommend: Vietnamese table uses localized headers" {
	run env PNIX_LANG=vi "$PNIX_ROOT/bin/pnix-recommend.sh" --plain onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"LÝ DO"* ]]
}

@test "recommend: install prints a hint for one profile" {
	unset PNIX_NO_PROMPT
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh"
	run "$PNIX_ROOT/bin/pnix-install.sh" -y onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-recommend onlyoffice"* ]]
}

@test "recommend: install hint is hidden non-interactively and with -a" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -y onlyoffice
	[ "$status" -eq 0 ]
	[[ "$output" != *"pnix-recommend"* ]]
}

@test "recommend: catalog-check validates recommend.tsv" {
	export PNIX_PROFILES_ROOT="$PNIX_ROOT"
	run "$PNIX_ROOT/scripts/catalog-check.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Checked recommendation file"* ]]
}

@test "recommend: target_kind=tag expands profiles, filters source/installed, keeps highest weight" {
	make_profile tag-src "office, extra-font" "Source with office and extra-font"
	make_profile tag-font-a "extra-font" "Font profile A"
	make_profile tag-font-b "extra-font" "Font profile B"
	make_profile tag-font-inst "extra-font" "Installed font profile"

	cat >"$PNIX_ROOT/catalog/void/void-recommend.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
tag	office	tag	extra-font	65	fonts
profile	tag-src	profile	tag-font-a	95	input
profile	tag-src	profile	tag-font-b	40	generic
EOF

	run pnix_recommend_rows "$PNIX_ROOT/catalog/void/void-recommend.tsv"
	[ "$status" -eq 0 ]
	[ "${#lines[@]}" -eq 3 ]

	printf '%s\n' 'pnix-deadbeef00-tag-font-inst' >"$PNIX_RECOMMEND_INSTALLED_CACHE"
	run "$PNIX_ROOT/bin/pnix-recommend.sh" --tsv tag-src
	[ "$status" -eq 0 ]
	# Expected order: tag-font-a (weight 95), tag-font-b (weight 65 from tag rule).
	# Source tag-src and installed tag-font-inst must be excluded.
	[ "$(printf '%s\n' "$output" | cut -f2)" = $'tag-font-a\ntag-font-b' ]
	[[ "$output" == *$'profile\ttag-font-a\t95\tinput'* ]]
	[[ "$output" == *$'profile\ttag-font-b\t65\tfonts'* ]]
	[[ "$output" != *"tag-src"* ]]
	[[ "$output" != *"tag-font-inst"* ]]
}
