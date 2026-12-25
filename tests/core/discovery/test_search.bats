#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-search: discovery, repo driver, preview and profile install.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/list.sh
	source "$PNIX_ROOT/utils/list.sh"
	# shellcheck source=../utils/search.sh
	source "$PNIX_ROOT/utils/search.sh"

	mkdir -p "$PNIX_ROOT/catalog/void" "$PNIX_ROOT/profiles/void/office" "$PNIX_ROOT/profiles/void/onlyprofile"
	make_conf "$PNIX_ROOT/profiles/void/office/office.conf" office "Office profile" "office"
	make_conf "$PNIX_ROOT/profiles/void/onlyprofile/onlyprofile.conf" onlyprofile "Only profile" "only"
	cat >"$PNIX_ROOT/profiles/void/onlyprofile/onlyprofile-hooks.sh" <<'HOOKS'
post_install() { :; }
HOOKS
	cat >"$PNIX_ROOT/catalog/void/void-official.tsv" <<'CATALOG'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Bộ văn phòng		office,doc		
zathura	void	Đọc PDF		pdf,viewer		
CATALOG
	cat >"$PNIX_ROOT/catalog/keyword-map.tsv" <<'MAP'
phrase	expand
van ban	document
MAP

	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	cat >"$STUB/xbps-query" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_QUERY_LOG:-/dev/null}"
case "$1" in
  -l) printf 'ii foo-1.0_1 Foo\n' ;;
  -Rs)
    if [ "${MOCK_REPO_MULTI_HYPHEN:-0}" = "1" ]; then
      printf '[-] libreoffice-l10n-vi-1.0_1 Vietnamese language pack\n'
    else
      printf '[*] docpkg-1.0_1 Document tool\n'
    fi
    ;;
  -x)
    [ "${MOCK_DEPS_MODE:-}" = "unknown" ] && exit 1
    [ "${MOCK_DEPS_MODE:-}" = "repo" ] && exit 1
    printf 'dep-a-1.0_1\ndep-b-2.0_1\n'
    ;;
  -R)
    if [ "${2:-}" = "-x" ]; then
      [ "${MOCK_DEPS_MODE:-}" = "unknown" ] && exit 1
      printf 'repo-dep-1.0_1\n'
      exit 0
    fi
    exit 1
    ;;
  -p) exit 1 ;;
  *) exit 1 ;;
esac
EOF
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:-/dev/null}"
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
printf '%s\n' "${lines[@]}"
EOF
	cat >"$STUB/pnix-install" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_INSTALL_LOG:?}"
name="${2:-}"
if [ -n "${MOCK_INSTALL_FAIL:-}" ] && [[ " ${MOCK_INSTALL_FAIL} " == *" $name "* ]]; then
  exit 1
fi
exit 0
EOF
	chmod +x "$STUB"/*
	export PATH="$STUB:$PATH"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_INSTALL_BIN="$STUB/pnix-install"
	export MOCK_QUERY_LOG="$BATS_TEST_TMPDIR/query.log"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	export PNIX_UI=plain
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="$2" desc="$3" tags="$4"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="$desc"
DEPS="
  git>=0
"
TAGS="$tags"
EOF
}

@test "search: plain lists profiles before catalog" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain office
	[ "$status" -eq 0 ]
	profile_line="$(printf '%s\n' "$output" | grep -nE '(^|[[:space:]])office([[:space:]]|$)' | head -1 | cut -d: -f1)"
	catalog_line="$(printf '%s\n' "$output" | grep -nE '(^|[[:space:]])libreoffice([[:space:]]|$)' | head -1 | cut -d: -f1)"
	[ -n "$profile_line" ]
	[ -n "$catalog_line" ]
	[ "$profile_line" -lt "$catalog_line" ]
}

@test "search: --names prints unique names" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --names office
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	[[ "$output" == *"libreoffice"* ]]
	[ "$(printf '%s\n' "$output" | sort -u | wc -l)" -eq "$(printf '%s\n' "$output" | wc -l)" ]
}

@test "search: --scope void excludes profiles" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --scope void office
	[ "$status" -eq 0 ]
	[[ "$output" != *"profile"* ]]
	[[ "$output" == *"libreoffice"* ]]
}

@test "search: invalid --scope, --source, or --state fails fast" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --scope invalid office
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --source installed office
	[ "$status" -ne 0 ]
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --state bogus office
	[ "$status" -ne 0 ]
}

@test "search: no results exits non-zero" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain khongtontai
	[ "$status" -eq 1 ]
	[[ "$output" == *"No results"* ]]
}

@test "search: keyword-map expands to repo" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --yes "văn bản"
	[ "$status" -eq 0 ]
	[[ "$output" == *"docpkg"* ]]
	[[ "$output" == *"repo"* ]]
}

@test "search: --repo without an English expansion fails" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --repo khongtontai
	[ "$status" -eq 1 ]
	[[ "$output" == *"needs an English keyword"* ]]
}

@test "search: --no-repo never queries the repository" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo "văn bản"
	[ "$status" -eq 1 ]
	[[ "$output" != *"docpkg"* ]]
}

@test "search: --explain prints normalized, English terms, and TermGroups" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --explain --no-repo "văn bản"
	[ "$status" -eq 1 ]
	[[ "$output" == *"normalized: van ban"* ]]
	[[ "$output" == *"english: document"* ]]
	[[ "$output" == *"groups: [expanded: document]"* ]]

	run env PNIX_LANG=vi "$PNIX_ROOT/bin/pnix-search.sh" --plain --explain --no-repo "văn bản"
	[ "$status" -eq 1 ]
	[[ "$output" == *"van ban"* ]]
	[[ "$output" == *"document"* ]]
	[[ "$output" == *"[expanded: document]"* ]]
}

@test "search: #tag matches exact tag element only" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo "#pdf"
	[ "$status" -eq 0 ]
	[[ "$output" == *"zathura"* ]]
	[[ "$output" != *"libreoffice"* ]]

	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo "#pd"
	[ "$status" -eq 1 ]
}

@test "search: --repo with mapped non-English query searches backend repository" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --repo "văn bản"
	[ "$status" -eq 0 ]
	[[ "$output" == *"docpkg"* ]]
	[[ "$output" == *"repo"* ]]
}

@test "driver: parses installed repo rows" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-search.sh" --term doc
	[ "$status" -eq 0 ]
	[ "$output" = $'repo\tdocpkg\tDocument tool\t-\tyes\t-' ]
}

@test "driver: splits versions from multi-hyphen package names" {
	export MOCK_REPO_MULTI_HYPHEN=1
	run "$PNIX_ROOT/drivers/xbps/xbpsix-search.sh" --term vi
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice-l10n-vi"* ]]
}

@test "search: installs selected profiles with -y" {
	unset PNIX_NO_PROMPT
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes onlyprofile
	[ "$status" -eq 0 ]
	grep -q -- '-y onlyprofile' "$MOCK_INSTALL_LOG"
	[[ "$output" == *"1 profile(s) succeeded"* ]]
}

@test "search: reports failure when batch profile install fails" {
	unset PNIX_NO_PROMPT
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	mkdir -p "$PNIX_ROOT/profiles/void/cf1" "$PNIX_ROOT/profiles/void/cf2"
	make_conf "$PNIX_ROOT/profiles/void/cf1/cf1.conf" cf1 "Cf one" "cf"
	make_conf "$PNIX_ROOT/profiles/void/cf2/cf2.conf" cf2 "Cf two" "cf"
	export MOCK_INSTALL_FAIL="cf1"
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes cf
	[ "$status" -eq 1 ]
	grep -q -- '-y cf1 cf2' "$MOCK_INSTALL_LOG"
	[[ "$output" == *"failed"* ]]
}

@test "search: --no-install does not call pnix-install" {
	unset PNIX_NO_PROMPT
	export PNIX_UI=fzf
	export PNIX_ASSUME_TTY=1
	run "$PNIX_ROOT/bin/pnix-search.sh" --yes --no-install onlyprofile
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_INSTALL_LOG" ]
	[[ "$output" == *"onlyprofile"* ]]
}

@test "search: non-interactive runs print a table" {
	run "$PNIX_ROOT/bin/pnix-search.sh" office
	[ "$status" -eq 0 ]
	[[ "$output" == *"SOURCE"* ]]
	[ ! -s "$MOCK_FZF_LOG" ]
}

@test "search: empty query prints help and exits non-zero" {
	run "$PNIX_ROOT/bin/pnix-search.sh"
	[ "$status" -eq 1 ]
	[[ "$output" == *"pnix-search"* ]]
}

@test "preview: pnix-core preview --id renders profile details and catalog package" {
	local core_bin="$PNIX_ROOT/libexec/pnix-core"
	run "$core_bin" preview --distro void --id profile:onlyprofile
	[ "$status" -eq 0 ]
	[[ "$output" == *"onlyprofile"* ]]
	[[ "$output" == *"Only profile"* ]]

	run "$core_bin" preview --distro void --id void:libreoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]
}

@test "driver: --deps returns installed dependencies" {
	run "$PNIX_ROOT/drivers/xbps/xbpsix-search.sh" --deps foo
	[ "$status" -eq 0 ]
	[ "$output" = $'dep-a-1.0_1\ndep-b-2.0_1' ]
}

@test "driver: --deps falls back to repository dependencies" {
	export MOCK_DEPS_MODE=repo
	run "$PNIX_ROOT/drivers/xbps/xbpsix-search.sh" --deps foo
	[ "$status" -eq 0 ]
	[ "$output" = "repo-dep-1.0_1" ]
}

@test "search: additive ranking relative order for word and soan thao, --explain-score, and no recommend mixing" {
	mkdir -p "$PNIX_ROOT/catalog/void/lang/vi"
	cat >"$PNIX_ROOT/catalog/void/void-official.tsv" <<'CATALOG'
name	repo_id	desc	note	tags	repo_url	long_desc
libreoffice	void	Productivity suite compatible with Microsoft Office		office,doc		
onlyoffice-bin	void	Modern office suite for text documents		office,doc		
wps-office	void	WPS Office suite for documents		office,doc		
unrelated-rec-pkg	void	Only referenced in recommend.tsv		misc		
CATALOG
	cat >"$PNIX_ROOT/catalog/keyword-map.tsv" <<'MAP'
phrase	expand
word	#office,#doc,word,writer,libreoffice,onlyoffice,wps
soan thao	#office,#doc,libreoffice,onlyoffice,wps,writer
MAP
	cat >"$PNIX_ROOT/catalog/void/lang/vi/void-overlay.tsv" <<'OV'
scope	repo_id	name	desc_overlay	note_overlay
void		libreoffice	Bộ văn phòng đầy đủ, tương thích Word/Excel	
void		onlyoffice-bin	Bộ văn phòng giao diện hiện đại	
void		wps-office	Bộ văn phòng WPS	
OV
	cat >"$PNIX_ROOT/catalog/void/void-recommend.tsv" <<'REC'
source_kind	source	target_kind	target	weight	reason_key
tag	office	package	unrelated-rec-pkg	95	generic
REC

	# 1. Query "word" with VI desc_overlay: libreoffice ranks above onlyoffice-bin and wps-office.
	run env PNIX_LANG=vi "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo --scope void word
	[ "$status" -eq 0 ]
	lo_line="$(printf '%s\n' "$output" | grep -n 'libreoffice' | head -1 | cut -d: -f1)"
	oo_line="$(printf '%s\n' "$output" | grep -n 'onlyoffice-bin' | head -1 | cut -d: -f1)"
	wps_line="$(printf '%s\n' "$output" | grep -n 'wps-office' | head -1 | cut -d: -f1)"
	[ -n "$lo_line" ] && [ -n "$oo_line" ] && [ -n "$wps_line" ]
	[ "$lo_line" -lt "$oo_line" ]
	[ "$lo_line" -lt "$wps_line" ]
	# Search must NOT mix recommend.tsv targets into results.
	[[ "$output" != *"unrelated-rec-pkg"* ]]

	# 2. Query "soan thao" matches all 3 office suites without mixing recommend targets.
	run env PNIX_LANG=vi "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo --scope void "soan thao"
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]
	[[ "$output" == *"onlyoffice-bin"* ]]
	[[ "$output" == *"wps-office"* ]]
	[[ "$output" != *"unrelated-rec-pkg"* ]]

	# 3. --explain-score outputs additive breakdown with total= and base=.
	run env PNIX_LANG=vi "$PNIX_ROOT/bin/pnix-search.sh" --explain-score --no-repo --scope void word
	[ "$status" -eq 0 ]
	[[ "$output" == *"void:libreoffice"* ]]
	[[ "$output" == *"total="* ]]
	[[ "$output" == *"base="* ]]
}
