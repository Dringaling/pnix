#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 168: Go read-only core integration tests.

load ../../helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1

	mkdir -p "$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing" \
		"$PNIX_PROFILES_ROOT/catalog" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void"

	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing/vn-typing.conf" <<'EOF'
NAME="vn-typing"
VERSION="1.0"
DESC="Vietnamese input method"
TAGS="vietnamese, input"
DEPS="fcitx5-unikey"
EOF
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/vn-typing"

	cat >"$PNIX_PROFILES_ROOT/catalog/keyword-map.tsv" <<'EOF'
# lang	term	en_keywords	note
vi	go tieng viet	vietnamese	-
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-official.tsv" <<'EOF'
# keywords	package	desc	tags	profiles	note
go tieng viet,unikey	fcitx5-unikey	Bo go Unikey	input,vietnamese	vn-typing	-
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-community.tsv" <<'EOF'
pkg	repo_id	repo_url	desc	long_desc	tags
Bottles	osowoso	https://repo.osowoso.org/x86_64	Run Windows software	-	osowoso,wine
librewolf	librewolf	https://example.org/librewolf	Privacy browser	-	browser,librewolf
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-community-repos.tsv" <<'EOF'
repo_id	repo_url	crc_profile	arch	notes
osowoso	https://repo.osowoso.org/x86_64	-	x86_64	oSoWoSo repo
librewolf	https://example.org/librewolf	crc-librewolf	x86_64	LibreWolf repo
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "7. unified tag/keyword search across pnix-search, pnix-list, and pnix-core query" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo "gõ tiếng việt"
	[ "$status" -eq 0 ]
	[[ "$output" == *"vn-typing"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain "gõ tiếng việt"
	[ "$status" -eq 0 ]
	[[ "$output" == *"vn-typing"* ]]

	run "$PNIX_ROOT/libexec/pnix-core" query --distro void --scope profile --source available --state enabled --query "gõ tiếng việt" --format fzf
	[ "$status" -eq 0 ]
	[[ "$output" == *"vn-typing"* ]]
}

@test "8. community catalog search shows repo_id/repo_url and filters with --repo" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --no-repo "Bottles"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Bottles"* ]]
	[[ "$output" == *"community"* ]]

	run "$PNIX_ROOT/libexec/pnix-core" query --distro void --scope community --repo librewolf --query "browser" --format tsv
	[ "$status" -eq 0 ]
	[[ "$output" == *"librewolf"* ]]
	[[ "$output" != *"Bottles"* ]]
}

@test "9. dynamic version preview succeeds with mock driver and degrades gracefully on failure" {
	local mock_driver="$BATS_TEST_TMPDIR/mock-search.sh"
	cat >"$mock_driver" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--version" ]; then
  printf 'Bottles-51.13_1\n'
  exit 0
fi
exit 1
EOF
	chmod +x "$mock_driver"

	run env PNIX_SEARCH_DRIVER="$mock_driver" \
		"$PNIX_ROOT/libexec/pnix-core" preview --kind package --target Bottles --repo-url https://repo.osowoso.org/x86_64
	[ "$status" -eq 0 ]
	[[ "$output" == *"Bottles"* ]]
	[[ "$output" == *"Bottles-51.13_1"* ]]

	cat >"$mock_driver" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
	chmod +x "$mock_driver"

	run env PNIX_SEARCH_DRIVER="$mock_driver" \
		"$PNIX_ROOT/libexec/pnix-core" preview --kind package --target Bottles --repo-url https://repo.osowoso.org/x86_64
	[ "$status" -eq 0 ]
	[[ "$output" == *"Bottles"* ]]
	[[ "$output" == *"unavailable"* ]]
}

@test "10. missing pnix-core binary prints clear i18n error" {
	run env PNIX_CORE_BIN="/nonexistent/pnix-core" "$PNIX_ROOT/bin/pnix-list.sh" --plain
	[ "$status" -ne 0 ]
	[[ "$output" == *"make build-core"* ]]
}

@test "11. Makefile build-core warns cleanly when go is missing from PATH" {
	local no_go_bin="$BATS_TEST_TMPDIR/no-go-bin"
	mkdir -p "$no_go_bin"
	run env PATH="$no_go_bin" /usr/bin/make -C "$REAL_ROOT" build-core
	[ "$status" -ne 0 ]
	[[ "$output" == *"pnix-dev"* ]]
}
