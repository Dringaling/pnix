#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

build_release_tarballs() {
	local ver="$1" arch="${2:-x86_64}"
	local out="${RELEASE_DIR}/v${ver}"
	local work="${BATS_TEST_TMPDIR}/build-${ver}"
	local cdir="${work}/pnix-cores-${ver}"
	local pdir="${work}/pnix-profiles-${ver}"
	mkdir -p "$cdir" "$pdir/cached_profiles/void/office" "$pdir/templates" "$out"

	cp -a "$PNIX_ROOT/." "$cdir/"
	rm -rf "$cdir/.git" "$cdir/.pnix.local.config" "$cdir/.pnix.state"
	cat >"$cdir/MANIFEST" <<EOF
format=1
name=pnix-cores
version=${ver}
tag=v${ver}
arch=${arch}
EOF
	cat >"$cdir/install.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf 'INSTALL_ARGS=%s\n' "$*" >> "${MOCK_INSTALL_LOG:?}"
if [ "${MOCK_INSTALL_FAIL:-0}" = "1" ]; then
  exit 1
fi
EOF
	chmod +x "$cdir/install.sh"

	cat >"$pdir/MANIFEST" <<EOF
format=1
name=pnix-profiles
version=${ver}
tag=v${ver}
EOF
	printf 'fzf_ver=%s\n' "$ver" >"$pdir/pnix.fzf.conf"
	printf 'NAME="office"\nVERSION="%s"\n' "$ver" >"$pdir/cached_profiles/void/office/office.conf"
	printf '# template %s\n' "$ver" >"$pdir/templates/void.conf"

	local ctar="${out}/pnix-cores-${ver}-${arch}.tar.gz"
	local ptar="${out}/pnix-profiles-${ver}.tar.gz"
	tar -czf "$ctar" -C "$work" "pnix-cores-${ver}"
	tar -czf "$ptar" -C "$work" "pnix-profiles-${ver}"
	printf '%s  %s\n' "$(sha256sum "$ctar" | awk '{print $1}')" "$(basename "$ctar")" >"${ctar}.sha256"
	printf '%s  %s\n' "$(sha256sum "$ptar" | awk '{print $1}')" "$(basename "$ptar")" >"${ptar}.sha256"
}

setup() {
	pnix_test_setup
	export PNIX_LANG=en
	export HOME="$BATS_TEST_TMPDIR/home"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	mkdir -p "$HOME/.local/share/pnix" "$XDG_CACHE_HOME"

	RELEASE_DIR="$BATS_TEST_TMPDIR/releases"
	export MOCK_INSTALL_LOG="$BATS_TEST_TMPDIR/install.log"
	: >"$MOCK_INSTALL_LOG"

	# Relocate sandbox PNIX_ROOT into a realistic user tarball layout.
	local tarball_cores="$HOME/.local/share/pnix/cores"
	local tarball_profiles="$HOME/.local/share/pnix/pnix-profiles"
	mv "$PNIX_ROOT" "$tarball_cores"
	export PNIX_ROOT="$tarball_cores"
	export PNIX_PROFILES_ROOT="$tarball_profiles"
	export PNIX_CONFIG_FILE="$HOME/.config/pnix/config"
	export PNIX_LOCAL_PROFILES_ROOT="$HOME/.config/pnix/local"

	rm -rf "$PNIX_ROOT/.git"
	cat >"$PNIX_ROOT/MANIFEST" <<'EOF'
format=1
name=pnix-cores
version=0.1.0
tag=v0.1.0
arch=x86_64
EOF
	mkdir -p "$HOME/.config/pnix"
	printf 'PNIX_LANG=en\nPNIX_EDITOR=@bundled\n' >"$PNIX_CONFIG_FILE"

	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/office" \
		"$PNIX_PROFILES_ROOT/templates" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/myprof" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	cat >"$PNIX_PROFILES_ROOT/MANIFEST" <<'EOF'
format=1
name=pnix-profiles
version=0.1.0
tag=v0.1.0
EOF
	printf 'fzf_ver=0.1.0\n' >"$PNIX_PROFILES_ROOT/pnix.fzf.conf"
	printf 'NAME="office"\nVERSION="0.1.0"\n' >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	printf 'NAME="myprof"\nVERSION="1.0"\n' >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/myprof/myprof.conf"

	build_release_tarballs "0.2.0" "x86_64"
	cat >"${RELEASE_DIR}/latest.json" <<'EOF'
{"tag_name": "v0.2.0", "draft": false}
EOF

	export PNIX_RELEASE_BASE_URL="file://${RELEASE_DIR}"
	export PNIX_RELEASE_API_URL="file://${RELEASE_DIR}/latest.json"
}

teardown() {
	chmod -R u+w "$HOME/.local/share/pnix" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

@test "update-release: version_cmp compares SemVer numerically" {
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		source "$PNIX_ROOT/utils/update-release.sh"
		pnix_release_version_cmp 0.1.0 0.2.0; r1=$?
		pnix_release_version_cmp 0.1.9 0.1.10; r2=$?
		pnix_release_version_cmp 0.2.0 0.2.0; r3=$?
		pnix_release_version_cmp 1.0.0 0.9.9; r4=$?
		printf "%d %d %d %d\n" "$r1" "$r2" "$r3" "$r4"
	'
	[ "$status" -eq 0 ]
	[ "$output" = "0 0 1 2" ]
}

@test "update-release: directory with both .git and MANIFEST uses git mode" {
	git init -q -b main "$PNIX_ROOT"
	git -C "$PNIX_ROOT" config user.name Test
	git -C "$PNIX_ROOT" config user.email test@example.com
	git -C "$PNIX_ROOT" add -A
	git -C "$PNIX_ROOT" commit -q -m init
	run env PNIX_GIT_BIN=/nonexistent "$PNIX_ROOT/bin/pnix-update.sh" --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"git"* ]]
}

@test "update-release: directory with neither .git nor MANIFEST reports not a git checkout" {
	rm -f "$PNIX_ROOT/MANIFEST"
	run "$PNIX_ROOT/bin/pnix-update.sh" --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"git"* ]]
}

@test "update-release: up-to-date tarball exits 0 for --check and -y" {
	sed -i 's/version=0.1.0/version=0.2.0/' "$PNIX_ROOT/MANIFEST" "$PNIX_PROFILES_ROOT/MANIFEST"
	run "$PNIX_ROOT/bin/pnix-update.sh" --check
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]

	run "$PNIX_ROOT/bin/pnix-update.sh" -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "update-release: --check exits 1 when newer release exists without modifying files" {
	run "$PNIX_ROOT/bin/pnix-update.sh" --check
	[ "$status" -eq 1 ]
	[[ "$output" == *"0.1.0 -> 0.2.0"* ]]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
	grep -qx "version=0.1.0" "$PNIX_PROFILES_ROOT/MANIFEST"
}

@test "update-release: --dry-run reports upgrade without modifying files" {
	run "$PNIX_ROOT/bin/pnix-update.sh" --dry-run
	[ "$status" -eq 0 ]
	[[ "$output" == *"0.1.0 -> 0.2.0"* ]]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
	[ ! -d "$HOME/.local/share/pnix/cores.prev" ]
}

@test "update-release: --assume-no skips both cores and profiles" {
	run "$PNIX_ROOT/bin/pnix-update.sh" --assume-no
	[ "$status" -eq 0 ]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
	grep -qx "version=0.1.0" "$PNIX_PROFILES_ROOT/MANIFEST"
}

@test "update-release: -y --no-profiles upgrades only cores and keeps XDG config + cores.prev" {
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 0 ]
	grep -qx "version=0.2.0" "$PNIX_ROOT/MANIFEST"
	grep -qx "version=0.1.0" "$HOME/.local/share/pnix/cores.prev/MANIFEST"
	grep -qx "PNIX_EDITOR=@bundled" "$PNIX_CONFIG_FILE"
	grep -qx "version=0.1.0" "$PNIX_PROFILES_ROOT/MANIFEST"
	grep -q -- "--no-configure" "$MOCK_INSTALL_LOG"
}

@test "update-release: -y --no-cores upgrades only profiles, keeps XDG local/ and updates pnix.fzf.conf" {
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	grep -qx "version=0.2.0" "$PNIX_PROFILES_ROOT/MANIFEST"
	grep -qx "fzf_ver=0.2.0" "$PNIX_PROFILES_ROOT/pnix.fzf.conf"
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/myprof/myprof.conf" ]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
}

@test "update-release: -y upgrades both cores and profiles without git installed" {
	run env PNIX_GIT_BIN=/nonexistent "$PNIX_ROOT/bin/pnix-update.sh" -y
	[ "$status" -eq 0 ]
	grep -qx "version=0.2.0" "$PNIX_ROOT/MANIFEST"
	grep -qx "version=0.2.0" "$PNIX_PROFILES_ROOT/MANIFEST"
	grep -qx "PNIX_EDITOR=@bundled" "$PNIX_CONFIG_FILE"
	[ -f "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/myprof/myprof.conf" ]
	grep -q -- "--no-configure" "$MOCK_INSTALL_LOG"
}

@test "update-release: checksum mismatch aborts before touching installed cores" {
	printf '0000000000000000000000000000000000000000000000000000000000000000  pnix-cores-0.2.0-x86_64.tar.gz\n' \
		>"${RELEASE_DIR}/v0.2.0/pnix-cores-0.2.0-x86_64.tar.gz.sha256"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"SHA-256"* ]]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
}

@test "update-release: unsafe archive prefix is rejected before unpacking" {
	local bad_work="$BATS_TEST_TMPDIR/bad-tar"
	mkdir -p "$bad_work/evil-prefix"
	printf 'bad\n' >"$bad_work/evil-prefix/file"
	local ctar="${RELEASE_DIR}/v0.2.0/pnix-cores-0.2.0-x86_64.tar.gz"
	tar -czf "$ctar" -C "$bad_work" "evil-prefix"
	printf '%s  %s\n' "$(sha256sum "$ctar" | awk '{print $1}')" "$(basename "$ctar")" >"${ctar}.sha256"

	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 1 ]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
}

@test "update-release: failing cores/install.sh rolls back to 0.1.0" {
	MOCK_INSTALL_FAIL=1 run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 1 ]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
}

@test "update-release: unwritable install parent prints permission error and exits 1" {
	chmod 0555 "$HOME/.local/share/pnix"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	chmod 0755 "$HOME/.local/share/pnix"
	[ "$status" -eq 1 ]
	[[ "$output" == *"No write permission"* ]]
	grep -qx "version=0.1.0" "$PNIX_ROOT/MANIFEST"
}

@test "update-release: updating profiles hints pnix-profile-sync when local profiles exist" {
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-profile-sync"* ]]
}

@test "update-release: autocheck notices newer release on tarball install without git" {
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	run env PNIX_GIT_BIN=/nonexistent bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[[ "$output" == *"0.1.0 -> 0.2.0"* ]]
	[ -f "$XDG_CACHE_HOME/pnix/update-check" ]
}

@test "update-release: autocheck respects throttle interval on tarball install" {
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	mkdir -p "$XDG_CACHE_HOME/pnix"
	date +%s >"$XDG_CACHE_HOME/pnix/update-check"
	run env PNIX_GIT_BIN=/nonexistent bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[ -z "$output" ]
}

@test "update-release: autocheck survives failed API query and still throttles" {
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	export PNIX_RELEASE_API_URL="file://${BATS_TEST_TMPDIR}/does-not-exist.json"
	run env PNIX_GIT_BIN=/nonexistent bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[ -f "$XDG_CACHE_HOME/pnix/update-check" ]
}
