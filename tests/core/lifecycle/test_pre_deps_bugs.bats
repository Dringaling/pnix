#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Reproduction tests for PRE_DEPS / -rN stage bugs (discussions/031, Module 151).

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
}

teardown() {
	pnix_test_assert_clean_repo
}

make_staged_archive_conf() {
	local dir="$WORK/archive"
	mkdir -p "$dir"
	cat >"$dir/archive.conf" <<'EOF'
NAME="archive"
VERSION="1.0_1"
DESC="Archive & compression tools"
PRE_DEPS="
  # stage 1
  void-repo-nonfree
"
DEPS="
  tar
  7zip-unrar
"
TAGS="pnix archive"
EOF
	printf '%s\n' "$dir/archive.conf"
}

# Stateful xbps mocks backed by $BATS_TEST_TMPDIR/installed_pkgs so tests can
# observe what remains installed after partial install failure or removal.
setup_stateful_xbps_mocks() {
	local fail_on="${1:-}"
	local stub="$BATS_TEST_TMPDIR/stateful_bin"
	mkdir -p "$stub"
	: >"$BATS_TEST_TMPDIR/installed_pkgs"
	: >"$BATS_TEST_TMPDIR/manual_pkgs"

	cat >"$stub/xbps-install" <<EOF
#!/usr/bin/env bash
echo "xbps-install \$*" >>"$BATS_TEST_TMPDIR/backend-args"
pkg="\${!#}"
if [ -n "$fail_on" ] && [ "\$pkg" = "$fail_on" ]; then
	exit 1
fi
if ! grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs"; then
	printf '%s\n' "\$pkg" >>"$BATS_TEST_TMPDIR/installed_pkgs"
fi
if ! grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/manual_pkgs"; then
	printf '%s\n' "\$pkg" >>"$BATS_TEST_TMPDIR/manual_pkgs"
fi
exit 0
EOF

	cat >"$stub/xbps-remove" <<EOF
#!/usr/bin/env bash
echo "xbps-remove \$*" >>"$BATS_TEST_TMPDIR/backend-args"
for arg in "\$@"; do
	case "\$arg" in
	-*) continue ;;
	*)
		grep -vxF "\$arg" "$BATS_TEST_TMPDIR/installed_pkgs" >"$BATS_TEST_TMPDIR/installed_pkgs.tmp" || true
		mv "$BATS_TEST_TMPDIR/installed_pkgs.tmp" "$BATS_TEST_TMPDIR/installed_pkgs"
		grep -vxF "\$arg" "$BATS_TEST_TMPDIR/manual_pkgs" >"$BATS_TEST_TMPDIR/manual_pkgs.tmp" || true
		mv "$BATS_TEST_TMPDIR/manual_pkgs.tmp" "$BATS_TEST_TMPDIR/manual_pkgs"
		[ -n "\${PNIX_PKG_META_DIR:-}" ] && rm -f "\${PNIX_PKG_META_DIR}/\${arg}.meta"
		;;
	esac
done
exit 0
EOF

	cat >"$stub/xbps-query" <<EOF
#!/usr/bin/env bash
case "\$1" in
-l)
	while IFS= read -r p; do
		[ -n "\$p" ] && printf 'ii %s-1.0_1 test package\n' "\$p"
	done <"$BATS_TEST_TMPDIR/installed_pkgs"
	;;
-m)
	while IFS= read -r p; do
		[ -n "\$p" ] && printf '%s-1.0_1\n' "\$p"
	done <"$BATS_TEST_TMPDIR/manual_pkgs"
	;;
-p)
	pkg="\${3:-}"
	if [ "\$2" = "automatic-install" ]; then
		if grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs" && ! grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/manual_pkgs"; then
			printf 'yes\n'
		fi
		exit 0
	fi
	[ "\$2" = "pkgver" ] || exit 1
	if grep -qxF "\$pkg" "$BATS_TEST_TMPDIR/installed_pkgs"; then
		printf '%s-1.0.1700000000_1\n' "\$pkg"
		exit 0
	fi
	exit 1
	;;
*)
	if grep -qxF "\$1" "$BATS_TEST_TMPDIR/installed_pkgs"; then
		printf '%s-1.0_1\n' "\$1"
		exit 0
	fi
	exit 1
	;;
esac
EOF

	chmod +x "$stub/xbps-install" "$stub/xbps-remove" "$stub/xbps-query"
	export PATH="$stub:$PATH"
}

@test "PRE_DEPS regression guard: r1 stage includes normalized dependencies and installs before main" {
	local conf
	conf="$(make_staged_archive_conf)"
	run "$PNIX_ROOT/bin/pnix-install.sh" "$conf"
	[ "$status" -eq 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args" r1 main
	grep -q -- '-n pnix-deadbeef00-archive-r1-1.0.1700000000_1' "$args"
	grep -q -- '-D void-repo-nonfree>=0' "$args"
	r1=$(grep -n 'xbps-install .* pnix-deadbeef00-archive-r1$' "$args" | cut -d: -f1)
	main=$(grep -n 'xbps-install .* pnix-deadbeef00-archive$' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$main" ]
	[ "$r1" -lt "$main" ]
}

@test "PRE_DEPS bug 1.1a: failed main install rolls back already-installed -r1 stage and its .meta" {
	local conf
	conf="$(make_staged_archive_conf)"
	setup_stateful_xbps_mocks "pnix-deadbeef00-archive"

	run "$PNIX_ROOT/bin/pnix-install.sh" "$conf"
	[ "$status" -ne 0 ]

	# Expected after fix: -r1 and its .meta must not remain installed in the system.
	! grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
	[ ! -f "$PNIX_PKG_META_DIR/pnix-deadbeef00-archive-r1.meta" ]
}

@test "PRE_DEPS bug 1.1b: pnix-remove --no-cleanup removes orphaned -r1 when main package is absent" {
	setup_stateful_xbps_mocks
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/installed_pkgs"
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/manual_pkgs"

	run "$PNIX_ROOT/bin/pnix-remove.sh" archive --no-cleanup
	[ "$status" -eq 0 ]

	# Expected after fix: orphaned -r1 must be removed.
	! grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
}

@test "PRE_DEPS bug 1.1c: pnix-remove removes non-manual (automatic) -r1 helper alongside main" {
	setup_stateful_xbps_mocks
	printf '%s\n' "pnix-deadbeef00-archive" "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/installed_pkgs"
	printf '%s\n' "pnix-deadbeef00-archive" >"$BATS_TEST_TMPDIR/manual_pkgs"

	run "$PNIX_ROOT/bin/pnix-remove.sh" archive --no-cleanup
	[ "$status" -eq 0 ]

	! grep -qxF "pnix-deadbeef00-archive" "$BATS_TEST_TMPDIR/installed_pkgs"
	! grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
}

@test "PRE_DEPS rollback: removes stages in reverse order when the main install fails" {
	local dir="$WORK/two-stage"
	mkdir -p "$dir"
	cat >"$dir/archive.conf" <<'EOF'
NAME="archive"
VERSION="1.0_1"
DESC="Archive & compression tools"
PRE_DEPS="
  stage-one-pkg
  ---
  stage-two-pkg
"
DEPS="tar"
TAGS="pnix archive"
EOF
	setup_stateful_xbps_mocks "pnix-deadbeef00-archive"

	run "$PNIX_ROOT/bin/pnix-install.sh" "$dir/archive.conf"
	[ "$status" -ne 0 ]

	local args="$BATS_TEST_TMPDIR/backend-args" r1 r2
	r2=$(grep -n 'xbps-remove .* pnix-deadbeef00-archive-r2$' "$args" | cut -d: -f1)
	r1=$(grep -n 'xbps-remove .* pnix-deadbeef00-archive-r1$' "$args" | cut -d: -f1)
	[ -n "$r1" ] && [ -n "$r2" ]
	[ "$r2" -lt "$r1" ]
	! grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
	! grep -qxF "pnix-deadbeef00-archive-r2" "$BATS_TEST_TMPDIR/installed_pkgs"
}

@test "PRE_DEPS rollback: keeps stages that were installed before the failed run" {
	local conf
	conf="$(make_staged_archive_conf)"
	setup_stateful_xbps_mocks "pnix-deadbeef00-archive"
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/installed_pkgs"
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/manual_pkgs"

	run "$PNIX_ROOT/bin/pnix-install.sh" "$conf"
	[ "$status" -ne 0 ]

	grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
}

@test "PRE_DEPS orphan stages: driver removal skips pre_remove and post_remove hooks" {
	setup_stateful_xbps_mocks
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/installed_pkgs"
	printf '%s\n' "pnix-deadbeef00-archive-r1" >"$BATS_TEST_TMPDIR/manual_pkgs"

	local dir="$WORK/archive"
	mkdir -p "$dir"
	cat >"$dir/archive.conf" <<'EOF'
NAME="archive"
VERSION="1.0_1"
DESC="Archive & compression tools"
DEPS="tar"
TAGS="pkg"
EOF
	cat >"$dir/archive-hooks.sh" <<EOF
pre_remove() { : >"\$BATS_TEST_TMPDIR/pre_remove-ran"; }
post_remove() { : >"\$BATS_TEST_TMPDIR/post_remove-ran"; }
EOF

	run "$PNIX_ROOT/drivers/xbps/xbpsix-remove.sh" "$dir/archive.conf"
	[ "$status" -eq 0 ]

	! grep -qxF "pnix-deadbeef00-archive-r1" "$BATS_TEST_TMPDIR/installed_pkgs"
	[ ! -e "$BATS_TEST_TMPDIR/pre_remove-ran" ]
	[ ! -e "$BATS_TEST_TMPDIR/post_remove-ran" ]
}
