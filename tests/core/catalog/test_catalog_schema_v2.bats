#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

setup() {
	PNIX_ROOT="$(cd -P "${BATS_TEST_DIRNAME}/../../.." && pwd)"
	export PNIX_ROOT
	TEST_TMP="$(mktemp -d "${BATS_TMPDIR}/pnix-catalog-schema-v2.XXXXXX")"
	export TEST_TMP
}

teardown() {
	if [ -n "${TEST_TMP:-}" ] && [ -d "$TEST_TMP" ]; then
		rm -rf "$TEST_TMP"
	fi
}

@test "catalog-check.sh --strict passes standalone on unified v2 schema fixture" {
	local fake="${TEST_TMP}/profiles-v2"
	mkdir -p "${fake}/catalog/void/lang/vi"

	cat >"${fake}/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Productivity suite compatible with Microsoft Office		office,doc		Full-featured open-source office suite - Writer, Calc, Impress, and Draw.
onlyoffice-bin	void	Modern office suite for text documents, spreadsheets, and presentations		office,doc		Desktop editors with high compatibility for DOCX, XLSX, and PPTX formats.
wps-office	void	WPS Office suite for documents, spreadsheets, and presentations		office,doc		Lightweight office productivity suite with a familiar ribbon interface.
fcitx5-unikey	void	Unikey Vietnamese input method engine for Fcitx5		input,vi		Provides Telex, VNI, and VIQR Vietnamese typing methods under Fcitx5.
EOF

	cat >"${fake}/catalog/void/void-community-repos.tsv" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
osowoso	https://repo.osowoso.org/x86_64		x86_64	oSoWoSo repo
EOF

	cat >"${fake}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
Bottles	osowoso	Run Windows software - games on Linux		osowoso,wine-tools	https://repo.osowoso.org/x86_64	
EOF

	cat >"${fake}/catalog/void/void-profiles.tsv" <<'EOF'
name	desc	guide	version	tags	conf_relpath	long_desc
office	Office bundle - docs		1.0_1	office,doc	cached_profiles/void/office/office.conf	
EOF

	cat >"${fake}/catalog/keyword-map.tsv" <<'EOF'
phrase	expand
go tieng viet	#input,ime,fcitx5,ibus + #vi,vietnamese
soan thao	#office,#doc,libreoffice,onlyoffice,wps,writer
EOF

	cat >"${fake}/catalog/void/void-recommend.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
tag	office	package	libreoffice	90	office_lang
tag	office	tag	doc	75	generic
EOF

	cat >"${fake}/catalog/void/lang/vi/void-overlay.tsv" <<'EOF'
scope	repo_id	name	desc_overlay	note_overlay
void		libreoffice	Bộ văn phòng đầy đủ, tương thích Word/Excel	
void		fcitx5-unikey	Bộ gõ Unikey cho Fcitx5	
EOF

	run env PNIX_PROFILES_ROOT="$fake" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh" --strict
	[ "$status" -eq 0 ]
}

@test "catalog-check.sh rejects dash placeholder, bad header, and CSV-style quotes" {
	local fake="${TEST_TMP}/profiles-bad"
	mkdir -p "${fake}/catalog/void"

	# 1. Optional column equal to "-" must fail
	cat >"${fake}/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Office suite		office,doc	-	Long desc
EOF
	run env PNIX_PROFILES_ROOT="$fake" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# 2. CSV-style quoted field must fail
	cat >"${fake}/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	"Office suite, quoted"		office,doc		
EOF
	run env PNIX_PROFILES_ROOT="$fake" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# 3. Old header must fail
	cat >"${fake}/catalog/void/void-official.tsv" <<'EOF'
# keywords	package	desc	tags	profiles	note
office	libreoffice	Office suite	office	-	-
EOF
	run env PNIX_PROFILES_ROOT="$fake" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]
}

@test "sync-profiles-catalog.sh emits 6-column v2 schema without deps_count or dash placeholders" {
	local fake="${TEST_TMP}/sync-profiles"
	mkdir -p "${fake}/cached_profiles/void/sample"
	cat >"${fake}/cached_profiles/void/sample/sample.conf" <<'EOF'
NAME="sample"
VERSION="1.0_1"
DESC="Sample profile"
TAGS="pnix office doc"
DEPS="libreoffice"
EOF
	local out_file="${fake}/catalog/void/void-profiles.tsv"
	run env PNIX_PROFILES_ROOT="$fake" \
		"${PNIX_ROOT}/scripts/sync-profiles-catalog.sh" --distro void --out "$out_file"
	[ "$status" -eq 0 ]

	head -n 1 "$out_file" | grep -Fx $'name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc'
	local row
	row="$(sed -n '2p' "$out_file")"
	[ "$row" = $'sample\tSample profile\t\t1.0_1\tpnix,office,doc\tcached_profiles/void/sample/sample.conf\t' ]
}
