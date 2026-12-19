#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

setup() {
	PNIX_ROOT="$(cd -P "${BATS_TEST_DIRNAME}/../../.." && pwd)"
	export PNIX_ROOT
	TEST_TMP="$(mktemp -d "${BATS_TMPDIR}/pnix-taxonomy-check.XXXXXX")"
	export TEST_TMP
	mkdir -p "${TEST_TMP}/p/catalog/void" "${TEST_TMP}/lang/en/log" "${TEST_TMP}/lang/vi/log"
	cat >"${TEST_TMP}/taxonomy.toml" <<'EOF'
[tags]
office = "x"
doc = "x"
font = "x"
note = "x"
knowledge = "x"
pdf = "x"
viewer = "x"
sys = "x"
net = "x"
archive = "x"
image = "x"
input = "x"
vi = "x"
EOF
	printf 'msg.recommend_reason_input|x\nmsg.recommend_reason_fonts|x\n' >"${TEST_TMP}/lang/en/log/recommend.log"
	cp "${TEST_TMP}/lang/en/log/recommend.log" "${TEST_TMP}/lang/vi/log/recommend.log"
	printf 'name\tdesc\tversion\ttags\tconf_relpath\tlong_desc\nobsidian\td\t1\tnote,knowledge\tc\t\n' >"${TEST_TMP}/p/catalog/void/void-profiles.tsv"
	printf 'pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc\nlibreoffice\td\tvoid\toffice,doc\t\t\n' >"${TEST_TMP}/p/catalog/void/void-official.tsv"
	printf 'phrase\texpand\nghi chu\t#note,#knowledge,obsidian\ndoc pdf\t#pdf + #viewer,zathura\n' >"${TEST_TMP}/p/catalog/keyword-map.tsv"
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tprofile\tobsidian\t10\tinput\n' >"${TEST_TMP}/p/catalog/void/void-recommend.tsv"
}

teardown() {
	[ -z "${TEST_TMP:-}" ] || rm -rf "$TEST_TMP"
}

_run() {
	PNIX_PROFILES_ROOT="${TEST_TMP}/p" PNIX_TAXONOMY="${TEST_TMP}/taxonomy.toml" \
		PNIX_LANG_DIR="${TEST_TMP}/lang" run "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh"
}

@test "taxonomy check: clean fixture passes" {
	_run
	[ "$status" -eq 0 ]
}

@test "taxonomy check: A1 duplicate normalized phrase fails" {
	printf 'ghi chu\t#note\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"duplicate phrase"* ]]
}

@test "taxonomy check: A2/A3 non-ascii or >4 words fails" {
	printf 'ghi chú\t#note\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	printf 'mot hai ba bon nam\t#note\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"not normalized"* ]]
	[[ "$output" == *"longer than 4"* ]]
}

@test "taxonomy check: A4 unknown #tag fails" {
	printf 'mang\t#network,network\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"unknown tag #network"* ]]
}

@test "taxonomy check: A5 hijacking one-word VN phrase fails" {
	printf 'nen\t#archive\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"token-hijacking"* ]]
}

@test "taxonomy check: A6 broad tag alone fails, 2-element redirect and + pass, >8 fails" {
	printf 'giam sat\t#sys,htop,btop\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"broad tag #sys"* ]]
	printf 'phrase\texpand\nhe thong\t#sys,system\n' >"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -eq 0 ]
	printf 'phrase\texpand\ndoc pdf\t#pdf + #viewer,zathura\ncuc\ta,b,c,d,e,f,g,h,i\n' >"${TEST_TMP}/p/catalog/keyword-map.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"more than 8"* ]]
}

@test "taxonomy check: A7 profile tags must be taxonomy, no pnix, 2-8" {
	printf 'x\td\t1\tpnix,notes\tc\t\n' >>"${TEST_TMP}/p/catalog/void/void-profiles.tsv"
	printf 'y\td\t1\tnote\tc\t\n' >>"${TEST_TMP}/p/catalog/void/void-profiles.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"legacy tag pnix"* ]]
	[[ "$output" == *"tag notes of x not in taxonomy"* ]]
	[[ "$output" == *"must have 2-8"* ]]
}

@test "taxonomy check: A8 official tags and empty tags fail" {
	printf 'qbittorrent\td\tvoid\tqbittorrent,net\t\t\n' >>"${TEST_TMP}/p/catalog/void/void-official.tsv"
	printf 'zz\td\tvoid\t\t\t\n' >>"${TEST_TMP}/p/catalog/void/void-official.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"tag qbittorrent of qbittorrent not in taxonomy"* ]]
	[[ "$output" == *"empty tags for zz"* ]]
}

@test "taxonomy check: A9 recommend source/target/reason validated" {
	printf 'tag\tfont\tprofile\tnope\t1\tmissing\n' >>"${TEST_TMP}/p/catalog/void/void-recommend.tsv"
	printf 'tag\tfontz\tpackage\tnopkg\t1\tinput\n' >>"${TEST_TMP}/p/catalog/void/void-recommend.tsv"
	_run
	[ "$status" -ne 0 ]
	[[ "$output" == *"target profile nope not found"* ]]
	[[ "$output" == *"reason_key missing missing in lang/en"* ]]
	[[ "$output" == *"source tag fontz not in taxonomy"* ]]
	[[ "$output" == *"target package nopkg not in catalog"* ]]
}

@test "taxonomy check: A10 missing taxonomy skips tag checks with warning" {
	printf 'mang\t#network\n' >>"${TEST_TMP}/p/catalog/keyword-map.tsv"
	PNIX_PROFILES_ROOT="${TEST_TMP}/p" PNIX_TAXONOMY="${TEST_TMP}/none.toml" \
		PNIX_LANG_DIR="${TEST_TMP}/lang" run "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"taxonomy not found"* ]]
}

@test "taxonomy check: real catalog data passes" {
	[ -f "${PNIX_ROOT}/../pnix-profiles/catalog/taxonomy.toml" ] || skip "taxonomy.toml not present"
	run "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh"
	[ "$status" -eq 0 ]
}
