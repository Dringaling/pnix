#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# tests/core/catalog/test_community_catalog.bats - Tests for community repos, profiles, sync script, and catalog-check.

setup() {
	PNIX_ROOT="$(cd -P "${BATS_TEST_DIRNAME}/../../.." && pwd)"
	export PNIX_ROOT
	PNIX_PROFILES_ROOT="$(cd -P "${PNIX_ROOT}/../pnix-profiles" && pwd)"
	export PNIX_PROFILES_ROOT

	TEST_TMP="$(mktemp -d "${BATS_TMPDIR}/pnix-community-catalog.XXXXXX")"
	export TEST_TMP
	MOCK_BIN="${TEST_TMP}/bin"
	mkdir -p "$MOCK_BIN"
}

teardown() {
	if [ -n "${TEST_TMP:-}" ] && [ -d "$TEST_TMP" ]; then
		rm -rf "$TEST_TMP"
	fi
}

create_mock_xbps_query() {
	cat >"${MOCK_BIN}/xbps-query" <<'EOF'
#!/usr/bin/env bash
repo=""
for arg in "$@"; do
  case "$arg" in
    --repository=*)
      repo="${arg#--repository=}"
      ;;
  esac
done

if [ "${MOCK_FAIL_REPO:-}" = "$repo" ]; then
  echo "ERROR: failed to sync $repo" >&2
  exit 1
fi

case "$repo" in
  https://example.test/repo-a)
    printf '[-] alpha-pkg-1.2.3_1\tAlpha\tdescription\n'
    printf '[-] zeta-tool-2.0_4   Zeta tool for testing\n'
    ;;
  https://example.test/repo-b)
    printf '[-] beta-app-0.9.1_2   Beta app description\n'
    ;;
  https://example.test/repo-b-v2)
    printf '[-] beta-app-0.9.2_1   Beta app updated description\n'
    ;;
  *)
    echo "ERROR: unexpected repo $repo" >&2
    exit 1
    ;;
esac
EOF
	chmod +x "${MOCK_BIN}/xbps-query"
}

@test "new community profiles pass scripts/check-profiles.sh" {
	local void_dir="${PNIX_PROFILES_ROOT}/cached_profiles/void"
	for p in crc-odyssey crc-hyprland crc-d77void crc-librewolf crc-brgvos pnix-dev bottles obsidian librewolf hyprland; do
		[ -f "${void_dir}/${p}/${p}.conf" ]
	done
	run "${PNIX_ROOT}/scripts/check-profiles.sh"
	[ "$status" -eq 0 ]
}

@test "crc-* profiles declare WARNING, osowoso REPOS, and matching CRC-* DEPS" {
	local void_dir="${PNIX_PROFILES_ROOT}/cached_profiles/void"
	for entry in \
		"crc-odyssey:CRC-odyssey" \
		"crc-hyprland:CRC-hyprland" \
		"crc-d77void:CRC-d77void" \
		"crc-librewolf:CRC-librewolf" \
		"crc-brgvos:CRC-brgvos"; do
		local prof="${entry%%:*}"
		local pkg="${entry#*:}"
		local conf="${void_dir}/${prof}/${prof}.conf"
		[ -f "$conf" ]
		run bash -c '
      set -euo pipefail
      source "$1"
      [ -n "${WARNING:-}" ]
      [ "${REPOS:-}" = "https://repo.osowoso.org/x86_64" ]
      grep -qw "$2" <<< "${DEPS:-}"
    ' _ "$conf" "$pkg"
		[ "$status" -eq 0 ]
	done
}

@test "pnix-dev profile is valid and includes go and gopls in DEPS" {
	local conf="${PNIX_PROFILES_ROOT}/cached_profiles/void/pnix-dev/pnix-dev.conf"
	[ -f "$conf" ]
	run bash -c '
    set -euo pipefail
    source "$1"
    [ "${NAME:-}" = "pnix-dev" ]
    grep -qw "go" <<< "${DEPS:-}"
    grep -qw "gopls" <<< "${DEPS:-}"
  ' _ "$conf"
	[ "$status" -eq 0 ]
}

@test "pilot profiles using PRE_DEP_PROFILES reference existing void profiles" {
	local void_dir="${PNIX_PROFILES_ROOT}/cached_profiles/void"
	for p in bottles obsidian librewolf hyprland; do
		local conf="${void_dir}/${p}/${p}.conf"
		[ -f "$conf" ]
		run bash -c '
      set -euo pipefail
      source "$1"
      if [ -n "${PRE_DEP_PROFILES:-}" ]; then
        for dep in $PRE_DEP_PROFILES; do
          [ -f "$2/${dep}/${dep}.conf" ]
        done
      fi
    ' _ "$conf" "$void_dir"
		[ "$status" -eq 0 ]
	done
}

@test "sync-community-catalog.sh outputs 6 columns, strips version, and sanitizes tabs" {
	create_mock_xbps_query
	local repos_file="${TEST_TMP}/repos.tsv"
	local out_file="${TEST_TMP}/catalog.tsv"
	cat >"$repos_file" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a	-	x86_64	Repo A
repo-b	https://example.test/repo-b	-	x86_64	Repo B
EOF

	run env PATH="${MOCK_BIN}:${PATH}" "${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out_file"
	[ "$status" -eq 0 ]
	[ -f "$out_file" ]

	# Header must be exact 6 columns without version
	head -n 1 "$out_file" | grep -qx $'pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc'

	# Every line must have exactly 6 tab-separated fields
	run awk -F'\t' 'NF != 6 { exit 1 }' "$out_file"
	[ "$status" -eq 0 ]

	# Package names must have version stripped
	grep -q $'^alpha-pkg\t.*\trepo-a\trepo-a\thttps://example.test/repo-a\t' "$out_file"
	grep -q $'^beta-app\t.*\trepo-b\trepo-b\thttps://example.test/repo-b\t' "$out_file"
	grep -q $'^zeta-tool\t.*\trepo-a\trepo-a\thttps://example.test/repo-a\t' "$out_file"

	# No version suffix in pkg column
	awk -F'\t' 'NR > 1 && $1 ~ /-[0-9]+(\.[0-9]+)*_[0-9]+$/ { exit 1 }' "$out_file"
}

@test "sync-community-catalog.sh is deterministic across repeated runs" {
	create_mock_xbps_query
	local repos_file="${TEST_TMP}/repos.tsv"
	local out1="${TEST_TMP}/catalog1.tsv"
	local out2="${TEST_TMP}/catalog2.tsv"
	cat >"$repos_file" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-b	https://example.test/repo-b	-	x86_64	Repo B
repo-a	https://example.test/repo-a	-	x86_64	Repo A
EOF

	run env PATH="${MOCK_BIN}:${PATH}" "${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out1"
	[ "$status" -eq 0 ]

	run env PATH="${MOCK_BIN}:${PATH}" "${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out2"
	[ "$status" -eq 0 ]

	cmp -s "$out1" "$out2"
}

@test "sync-community-catalog.sh --repo updates only the selected repo" {
	create_mock_xbps_query
	local repos_file="${TEST_TMP}/repos.tsv"
	local out_file="${TEST_TMP}/catalog.tsv"
	cat >"$repos_file" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a	-	x86_64	Repo A
repo-b	https://example.test/repo-b	-	x86_64	Repo B
EOF

	run env PATH="${MOCK_BIN}:${PATH}" "${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out_file"
	[ "$status" -eq 0 ]

	# Update repo-b URL to v2 and sync only repo-b
	cat >"$repos_file" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a	-	x86_64	Repo A
repo-b	https://example.test/repo-b-v2	-	x86_64	Repo B
EOF

	run env PATH="${MOCK_BIN}:${PATH}" "${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out_file" --repo repo-b
	[ "$status" -eq 0 ]

	grep -q $'^alpha-pkg\t.*\trepo-a\trepo-a\thttps://example.test/repo-a\t' "$out_file"
	grep -q $'^beta-app\tBeta app updated description\trepo-b\trepo-b\thttps://example.test/repo-b-v2\t' "$out_file"
}

@test "sync-community-catalog.sh preserves existing output on network failure (atomic write)" {
	create_mock_xbps_query
	local repos_file="${TEST_TMP}/repos.tsv"
	local out_file="${TEST_TMP}/catalog.tsv"
	cat >"$repos_file" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a	-	x86_64	Repo A
repo-b	https://example.test/repo-b	-	x86_64	Repo B
EOF

	printf 'pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc\nkeep-me\tKeep\trepo-a\trepo-a\thttps://example.test/repo-a\t\n' >"$out_file"
	cp "$out_file" "${TEST_TMP}/before.tsv"

	run env PATH="${MOCK_BIN}:${PATH}" MOCK_FAIL_REPO="https://example.test/repo-b" \
		"${PNIX_ROOT}/scripts/sync-community-catalog.sh" \
		--repos-file "$repos_file" --out "$out_file"
	[ "$status" -ne 0 ]
	cmp -s "${TEST_TMP}/before.tsv" "$out_file"
}

@test "catalog-check.sh passes on valid community repos and catalog TSVs" {
	local fake_profiles="${TEST_TMP}/profiles"
	mkdir -p "${fake_profiles}/catalog/void"
	cat >"${fake_profiles}/catalog/void/void-community-repos.tsv" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a		x86_64	Repo A
EOF
	cat >"${fake_profiles}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
alpha-pkg	repo-a	Alpha desc		repo-a	https://example.test/repo-a	
EOF

	run env PNIX_PROFILES_ROOT="$fake_profiles" "${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -eq 0 ]
}

@test "catalog-check.sh fails on wrong column count, duplicate (pkg, repo_id), or unknown repo_id" {
	local fake_profiles="${TEST_TMP}/profiles-bad"
	mkdir -p "${fake_profiles}/catalog/void"
	cat >"${fake_profiles}/catalog/void/void-community-repos.tsv" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
repo-a	https://example.test/repo-a		x86_64	Repo A
EOF

	# 1. Wrong column count (6 instead of 7)
	cat >"${fake_profiles}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
alpha-pkg	repo-a	Alpha desc		repo-a	https://example.test/repo-a
EOF
	run env PNIX_PROFILES_ROOT="$fake_profiles" "${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# 2. Duplicate (name, repo_id)
	cat >"${fake_profiles}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
alpha-pkg	repo-a	Alpha desc		repo-a	https://example.test/repo-a	
alpha-pkg	repo-a	Alpha desc 2		repo-a	https://example.test/repo-a	
EOF
	run env PNIX_PROFILES_ROOT="$fake_profiles" "${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# 3. Unknown repo_id
	cat >"${fake_profiles}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
alpha-pkg	unknown-repo	Alpha desc		unknown-repo	https://example.test/unknown	
EOF
	run env PNIX_PROFILES_ROOT="$fake_profiles" "${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# 4. Hardcoded version in name column
	cat >"${fake_profiles}/catalog/void/void-community.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
alpha-pkg-1.2.3_1	repo-a	Alpha desc		repo-a	https://example.test/repo-a	
EOF
	run env PNIX_PROFILES_ROOT="$fake_profiles" "${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]
}

@test "catalog-check.sh validates official, keyword-map, and recommend TSVs standalone without Go binary" {
	local fake_profiles="${TEST_TMP}/profiles-standalone"
	mkdir -p "${fake_profiles}/catalog/void"
	cat >"${fake_profiles}/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Office suite		office		
zathura	void	PDF viewer		pdf		
EOF
	cat >"${fake_profiles}/catalog/keyword-map.tsv" <<'EOF'
phrase	expand
van ban	document
EOF
	cat >"${fake_profiles}/catalog/void/void-recommend.tsv" <<'EOF'
source_kind	source	target_kind	target	weight	reason_key
tag	office	package	libreoffice	90	office_lang
EOF

	run env PNIX_PROFILES_ROOT="$fake_profiles" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh" --strict
	[ "$status" -eq 0 ]

	# Duplicate package in official TSV must fail
	printf 'libreoffice\tvoid\tDuplicate\t\toffice\t\t\n' >>"${fake_profiles}/catalog/void/void-official.tsv"
	run env PNIX_PROFILES_ROOT="$fake_profiles" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# Fix official TSV, break keyword-map with unnormalized phrase
	cat >"${fake_profiles}/catalog/void/void-official.tsv" <<'EOF'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Office suite		office		
EOF
	printf 'phrase\texpand\nVăn Bản\tdocument\n' >"${fake_profiles}/catalog/keyword-map.tsv"
	run env PNIX_PROFILES_ROOT="$fake_profiles" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]

	# Fix keyword-map, break void-recommend.tsv with wrong column count
	printf 'phrase\texpand\nvan ban\tdocument\n' >"${fake_profiles}/catalog/keyword-map.tsv"
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\ntag\toffice\tpackage\n' >"${fake_profiles}/catalog/void/void-recommend.tsv"
	run env PNIX_PROFILES_ROOT="$fake_profiles" PNIX_CORE_BIN=/nonexistent \
		"${PNIX_ROOT}/scripts/catalog-check.sh"
	[ "$status" -ne 0 ]
}
