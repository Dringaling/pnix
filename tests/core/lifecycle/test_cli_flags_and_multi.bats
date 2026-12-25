#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Short CLI flag aliases and multi-profile support in pnix-install / pnix-remove.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
	export DRIVER_INSTALL_LOG="$BATS_TEST_TMPDIR/driver-install.log"
	export DRIVER_REMOVE_LOG="$BATS_TEST_TMPDIR/driver-remove.log"
	export GC_LOG="$BATS_TEST_TMPDIR/gc.log"

	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DRIVER_INSTALL_LOG:?}"
exit 0
EOF
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${DRIVER_REMOVE_LOG:?}"
exit 0
EOF
	cat >"$STUB/pnix-gc" <<'EOF'
#!/usr/bin/env bash
printf 'GC_RUN\n' >>"${GC_LOG:?}"
exit 0
EOF
	chmod +x \
		"$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" \
		"$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" \
		"$STUB/pnix-gc"
	export PNIX_GC_BIN="$STUB/pnix-gc"

	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/up-a" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/up-b" \
		"$PNIX_PROFILES_ROOT/catalog/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/unused/void"
	cp -a "$PROFILES_ROOT/templates" "$PNIX_PROFILES_ROOT/templates"

	for p in up-a up-b; do
		cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/$p/$p.conf" <<EOF
NAME="$p"
VERSION="1.0_1"
DESC="Upstream $p"
DEPS="pkg-$p"
TAGS="pkg"
EOF
	done
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a/loc-a.conf" <<'EOF'
NAME="loc-a"
VERSION="1.0_1"
DESC="Local loc-a"
DEPS="pkg-loc-a"
TAGS="pkg"
EOF
	printf 'pkg-up-a\tUpstream A pkg\ttest\t-\n' >"$PNIX_PROFILES_ROOT/catalog/void/void-catalog.tsv"
}

teardown() {
	[ -d "${PNIX_STATE_DIR:-}" ] && chmod -R u+w "$PNIX_STATE_DIR" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_installed_profile() {
	local name="$1" src_dir="$2"
	ln -s "$src_dir" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/$name"
	# Build a valid sealed snapshot using pnix-install first
	"$PNIX_ROOT/bin/pnix-install.sh" -y "$name" >/dev/null
}

@test "cli-flags: pnix-remove -f bypasses a snapshot hash mismatch" {
	make_installed_profile "loc-a" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a"
	local snap="$PNIX_STATE_DIR/void/installed/loc-a"
	chmod -R u+w "$snap"
	printf '\n# tampered\n' >>"$snap/loc-a.conf"
	chmod 0400 "$snap"/*
	chmod 0500 "$snap"

	run "$PNIX_ROOT/bin/pnix-remove.sh" -f -y loc-a
	[ "$status" -eq 0 ]
	[ ! -d "$snap" ]
	grep -q 'loc-a.conf' "$DRIVER_REMOVE_LOG"
}

@test "cli-flags: -y, -n, -q aliases work on create-profile, update-profile, and add-profile" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" demo-dry --tags cli --packages pkg1 -n -q --no-install --no-enable
	[ "$status" -eq 0 ]
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo-dry" ]

	run "$PNIX_ROOT/bin/pnix-create-profile.sh" demo-real --tags cli --packages pkg1 -y -q --no-install --no-enable
	[ "$status" -eq 0 ]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo-real/demo-real.conf" ]

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" demo-real --packages pkg2 -n --no-install
	[ "$status" -eq 0 ]
	! grep -q 'pkg2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo-real/demo-real.conf"

	run "$PNIX_ROOT/bin/pnix-add-profile.sh" demo-real --packages pkg2 -y --no-install
	[ "$status" -eq 0 ]
	grep -q 'pkg2' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo-real/demo-real.conf"
}

@test "cli-flags: -y and -a aliases are accepted by search, select, cart, contribute, profile-sync" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain -a -y up-a
	[ "$status" -eq 0 ]
	[[ "$output" == *"up-a"* ]]

	run "$PNIX_ROOT/bin/pnix-select.sh" --plain -y --scope profile
	[ "$status" -eq 0 ]

	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.list"
	printf 'profile:up-a\n' >"$PNIX_CART_FILE"
	run "$PNIX_ROOT/bin/pnix-cart.sh" clear -y
	[ "$status" -eq 0 ]

	run "$PNIX_ROOT/bin/pnix-profile-sync.sh" --check -a -y
	[ "$status" -eq 0 ]

	run "$PNIX_ROOT/bin/pnix-contribute.sh" -a -n --no-gh --no-pr
	# May exit 1 due to no upstream git remote in sandbox, but must NOT fail with Unknown option
	[[ "$output" != *"Unknown option"* ]]
}

@test "cli-multi: pnix-install installs multiple profiles given on CLI" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -y up-a up-b
	[ "$status" -eq 0 ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-a" ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-b" ]
	[ -d "$PNIX_STATE_DIR/void/installed/up-a" ]
	[ -d "$PNIX_STATE_DIR/void/installed/up-b" ]
	[ "$(wc -l <"$DRIVER_INSTALL_LOG" | tr -d ' ')" -eq 2 ]
}

@test "cli-multi: pnix-install continues after a missing profile and exits 1" {
	run "$PNIX_ROOT/bin/pnix-install.sh" -y no-such-prof up-b
	[ "$status" -eq 1 ]
	[ -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-b" ]
	[ -d "$PNIX_STATE_DIR/void/installed/up-b" ]
	[ "$(wc -l <"$DRIVER_INSTALL_LOG" | tr -d ' ')" -eq 1 ]
}

@test "cli-multi: pnix-install picker --multi installs every picked profile" {
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-a"
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/up-b" "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-b"
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf 'up-a\tenabled\nup-b\tenabled\n'
EOF
	chmod +x "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	run "$PNIX_ROOT/bin/pnix-install.sh" -y
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$DRIVER_INSTALL_LOG" | tr -d ' ')" -eq 2 ]
}

@test "cli-multi: pnix-remove removes multiple profiles and runs pnix-gc only once" {
	make_installed_profile "up-a" "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a"
	make_installed_profile "up-b" "$PNIX_PROFILES_ROOT/cached_profiles/void/up-b"

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y up-a up-b
	[ "$status" -eq 0 ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-a" ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-b" ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/up-a" ]
	[ ! -d "$PNIX_STATE_DIR/void/installed/up-b" ]
	[ "$(wc -l <"$DRIVER_REMOVE_LOG" | tr -d ' ')" -eq 2 ]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "cli-multi: pnix-remove -u archives local profile only and keeps upstream intact" {
	make_installed_profile "loc-a" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a"
	make_installed_profile "up-a" "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a"

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y -u loc-a up-a
	[ "$status" -eq 0 ]
	[ ! -d "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a" ]
	[ -d "$PNIX_LOCAL_PROFILES_ROOT/unused/void/loc-a" ]
	[ -d "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a" ]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "cli-multi: pnix-remove continues after a missing profile, runs GC once, and exits 1" {
	make_installed_profile "up-b" "$PNIX_PROFILES_ROOT/cached_profiles/void/up-b"

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y no-such-prof up-b
	[ "$status" -eq 1 ]
	[ ! -L "$PNIX_LOCAL_PROFILES_ROOT/profiles/void/up-b" ]
	[ "$(wc -l <"$DRIVER_REMOVE_LOG" | tr -d ' ')" -eq 1 ]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "cli-multi: pnix-remove picker --multi removes every picked profile" {
	make_installed_profile "loc-a" "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/loc-a"
	make_installed_profile "up-a" "$PNIX_PROFILES_ROOT/cached_profiles/void/up-a"
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-loc-a\tloc-a\tdeadbeef00\t1000\tuser\tinstalled\n'
printf 'pnix-deadbeef00-up-a\tup-a\tdeadbeef00\t1000\tuser\tinstalled\n'
EOF
	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf 'loc-a\nup-a\n'
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" "$STUB/fzf"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_UI=auto
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT

	run "$PNIX_ROOT/bin/pnix-remove.sh" -y
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$DRIVER_REMOVE_LOG" | tr -d ' ')" -eq 2 ]
	[ "$(wc -l <"$GC_LOG" | tr -d ' ')" -eq 1 ]
}

@test "cli-multi: pnix-remove --no-cleanup cleans up all temporary dirs across multiple profiles" {
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-list.sh" <<'EOF'
#!/usr/bin/env bash
printf 'pnix-deadbeef00-up-a\tup-a\tdeadbeef00\t1000\tuser\tinstalled\n'
printf 'pnix-deadbeef00-up-b\tup-b\tdeadbeef00\t1000\tuser\tinstalled\n'
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-list.sh"

	run "$PNIX_ROOT/bin/pnix-remove.sh" --no-cleanup -y up-a up-b
	[ "$status" -eq 0 ]
	[ "$(wc -l <"$DRIVER_REMOVE_LOG" | tr -d ' ')" -eq 2 ]
	leftovers="$(find "$TMPDIR" -maxdepth 1 -name 'pnix-remove-*' | wc -l | tr -d ' ')"
	[ "$leftovers" -eq 0 ]
}

@test "cli-flags: trailing value options without arguments exit 1 cleanly and allow empty strings" {
	local -a cases=(
		"pnix-contribute.sh --distro"
		"pnix-contribute.sh --upstream"
		"pnix-contribute.sh --fork"
		"pnix-contribute.sh --branch"
		"pnix-contribute.sh --base"
		"pnix-contribute.sh --title"
		"pnix-contribute.sh --body"
		"pnix-contribute.sh --message"
		"pnix-create-profile.sh --desc"
		"pnix-create-profile.sh --tags"
		"pnix-create-profile.sh --packages"
		"pnix-create-profile.sh --from-file"
		"pnix-create-profile.sh --template"
		"pnix-create-profile.sh --hooks-template"
		"pnix-create-profile.sh --local-link"
		"pnix-search.sh --source"
		"pnix-search.sh --scope"
		"pnix-search.sh --state"
		"pnix-search.sh --limit"
		"pnix-search.sh --map-file"
		"pnix-update-profile.sh --packages"
		"pnix-update-profile.sh --from-file"
		"pnix-select.sh --source"
	)
	local spec script flag
	for spec in "${cases[@]}"; do
		script="${spec%% *}"
		flag="${spec#* }"
		run "$PNIX_ROOT/bin/$script" "$flag"
		[ "$status" -eq 1 ]
		[[ "$output" == *"needs a value"* ]]
		[[ "$output" != *"shift"* ]]
		[[ "$output" != *"Command failed"* ]]
	done

	run "$PNIX_ROOT/bin/pnix-create-profile.sh" demo-empty --packages pkg1 --tags cli --desc "" -y -q --no-install --no-enable
	[ "$status" -eq 0 ]
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/demo-empty/demo-empty.conf" ]
}
