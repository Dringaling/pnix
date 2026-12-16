#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/config"
	export PNIX_VUP_BINPKGS_DIR="$BATS_TEST_TMPDIR/vup-binpkgs"
	export VURU_LOG="$BATS_TEST_TMPDIR/vuru-args"
	export MOCK_VUP_VER="${MOCK_VUP_VER:-0.0.4_1}"

	VUP_MOCK_BIN="$BATS_TEST_TMPDIR/vup-mock-bin"
	mkdir -p "$VUP_MOCK_BIN"
	cat >"$VUP_MOCK_BIN/vuru" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "${VURU_LOG}"
if [ "${MOCK_VURU_FAIL:-0}" = "1" ]; then
  echo "mock vuru failure" >&2
  exit 1
fi
# Simulate vuru producing a .xbps artifact in PNIX_VUP_BINPKGS_DIR or installing it
cmd="${1:-}"
shift || true
pkg=""
for arg in "$@"; do
  case "$arg" in
    -*) ;;
    *) pkg="$arg" ;;
  esac
done
ver="${MOCK_VUP_VER:-0.0.4_1}"
if [ -n "$pkg" ]; then
  if [ -n "${PNIX_VUP_BINPKGS_DIR:-}" ]; then
    mkdir -p "$PNIX_VUP_BINPKGS_DIR"
    printf 'mock-xbps-%s-%s\n' "$pkg" "$ver" > "$PNIX_VUP_BINPKGS_DIR/${pkg}-${ver}.x86_64.xbps"
  fi
  if [ -n "${MOCK_DB:-}" ]; then
    mkdir -p "$(dirname "$MOCK_DB")"
    touch "$MOCK_DB"
    grep -v "^${pkg} " "$MOCK_DB" > "${MOCK_DB}.tmp" || true
    mv "${MOCK_DB}.tmp" "$MOCK_DB"
    printf '%s %s manual\n' "$pkg" "$ver" >> "$MOCK_DB"
  fi
fi
exit 0
EOF
	chmod +x "$VUP_MOCK_BIN/vuru"
	export PATH="${VUP_MOCK_BIN}:${PATH}"

	# Provide the upstream vup-tools profile in the sandbox when present.
	if [ -d "$PROFILES_ROOT/cached_profiles/void/vup-tools" ]; then
		cp -a "$PROFILES_ROOT/cached_profiles/void/vup-tools" \
			"$PNIX_ROOT/local/cached_profiles/void/vup-tools"
	fi
}

teardown() {
	pnix_test_assert_clean_repo
}

make_conf() {
	local path="$1" name="${2:-myapp}" extra="${3:-}"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0_1"
DESC="test profile"
DEPS="base-pkg"
TAGS="pnix"
$extra
EOF
}

@test "vup: pnix_vup_deps_list strips comments/blanks, deduplicates, rejects invalid names" {
	run bash -c '
    set -euo pipefail
    . "$PNIX_ROOT/utils/common.sh"
    out="$(pnix_vup_deps_list $'\''# comment\n  v-analyzer  \n\nvlang # inline\nv-analyzer\n'\'')"
    printf "%s\n" "$out"
  '
	[ "$status" -eq 0 ]
	[ "$output" = $'v-analyzer\nvlang' ]

	run bash -c '
    set -euo pipefail
    . "$PNIX_ROOT/utils/common.sh"
    pnix_vup_deps_list "v-analyzer>=1"
  '
	[ "$status" -ne 0 ]
	[[ "$output" == *"VUP_DEPS"* ]]
}

@test "vup: pnix_vup_record_get/set/del manages VUP state records" {
	run bash -c '
    set -euo pipefail
    . "$PNIX_ROOT/utils/detect.sh"
    . "$PNIX_ROOT/utils/common.sh"
    pnix_detect_env
    pnix_vup_record_set "v-analyzer" "0.0.4_1" "/tmp/vup-binpkgs"
    got="$(pnix_vup_record_get "v-analyzer")"
    [ "$got" = "0.0.4_1 /tmp/vup-binpkgs" ]
    pnix_vup_record_del "v-analyzer"
    ! pnix_vup_record_get "v-analyzer"
  '
	[ "$status" -eq 0 ]
}

@test "vup: bin/pnix-install.sh auto-prepends vup-tools when VUP_DEPS is non-empty" {
	make_conf "$WORK/myapp.conf" myapp 'VUP_DEPS="v-analyzer"'
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	# vup-tools must have been installed as a pre-dep before myapp.
	grep -q 'vup-tools' "$BATS_TEST_TMPDIR/backend-args"
}

@test "vup: xbpsix-vup.sh rejects non-xbps backend" {
	run env PNIX_FORCE_DISTRO=debian PNIX_FORCE_BACKEND=apt "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" run v-analyzer
	[ "$status" -ne 0 ]
}

@test "vup: xbpsix-vup.sh enforces lockfile guard" {
	mkdir -p "${PNIX_VUP_BINPKGS_DIR}.pnix-lock"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" run v-analyzer
	[ "$status" -ne 0 ]
	rmdir "${PNIX_VUP_BINPKGS_DIR}.pnix-lock"
}

@test "vup: xbpsix-vup.sh ensures non-interactive vuru config.conf exists" {
	rm -rf "$XDG_CONFIG_HOME/vuru"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" run v-analyzer
	[ "$status" -eq 0 ]
	[ -f "$XDG_CONFIG_HOME/vuru/config.conf" ]
	grep -q 'build_local' "$XDG_CONFIG_HOME/vuru/config.conf"
}

@test "vup: xbpsix-vup.sh run supports prebuilt and build modes and indexes binpkgs" {
	run env PNIX_VUP_MODE=prebuilt "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" run v-analyzer
	[ "$status" -eq 0 ]
	grep -q -- '--prebuilt' "$VURU_LOG"
	grep -q -- 'xbps-rindex' "$BATS_TEST_TMPDIR/backend-args"

	: >"$VURU_LOG"
	run env PNIX_VUP_MODE=build "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" run vlang
	[ "$status" -eq 0 ]
	grep -q -- '--build' "$VURU_LOG"
}

@test "vup: xbpsix-vup.sh update supports prebuilt and build modes" {
	run env PNIX_VUP_MODE=prebuilt "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" update v-analyzer
	[ "$status" -eq 0 ]
	grep -q -- '--prebuilt' "$VURU_LOG"

	: >"$VURU_LOG"
	run env PNIX_VUP_MODE=build "$PNIX_ROOT/drivers/xbps/xbpsix-vup.sh" update v-analyzer
	[ "$status" -eq 0 ]
	grep -q -- '--build' "$VURU_LOG"
}

@test "vup: xbpsix-install.sh adds VUP_DEPS to metapackage, passes binpkgs repo, and marks auto" {
	make_conf "$WORK/myapp.conf" myapp 'VUP_DEPS="v-analyzer"'
	# Mock xbps-query: v-analyzer is installed at 0.0.4_1 (matching MOCK_VUP_VER) once vuru runs.
	# Use MOCK_INSTALLED="" initially so xbpsix-vup.sh runs vuru, then check mark_vup_dependencies
	# with MOCK_PKG_VERSIONS="v-analyzer=0.0.4_1" and MOCK_INSTALLED="v-analyzer" on a second pass or
	# via a wrapper. Here we let vuru record VUP 0.0.4_1 and mock xbps-query to see it after install.
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- "--repository=${PNIX_VUP_BINPKGS_DIR}" "$BATS_TEST_TMPDIR/backend-args"
	grep -q -- 'v-analyzer>=0' "$BATS_TEST_TMPDIR/backend-args"

	# Re-run with v-analyzer installed at the recorded version (0.0.4_1) and myapp installed:
	# mark_vup_dependencies flips it to auto.
	local state_file="${PNIX_STATE_FILE:-$PNIX_STATE_DIR/void/state}"
	local token="${PNIX_TOKEN:-$(grep '^PNIX_TOKEN=' "$state_file" | cut -d= -f2)}"
	local rec_ver
	rec_ver="$(grep "^BUILD pnix-${token}-myapp " "$state_file" | awk '{print $4}')"
	export MOCK_INSTALLED="pnix-${token}-myapp v-analyzer"
	export MOCK_PKG_VERSIONS="pnix-${token}-myapp=${rec_ver} v-analyzer=0.0.4_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- 'xbps-pkgdb -m auto v-analyzer' "$BATS_TEST_TMPDIR/backend-args"
}

@test "vup: xbpsix-install.sh leaves pre-existing manual user packages untouched" {
	export MOCK_INSTALLED="v-analyzer"
	export MOCK_PKG_VERSIONS="v-analyzer=0.0.3_1"
	make_conf "$WORK/myapp.conf" myapp 'VUP_DEPS="v-analyzer"'
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	# Because v-analyzer was already installed manually before pnix recorded it, pnix must not flip it to auto.
	! grep -q -- 'xbps-pkgdb -m auto v-analyzer' "$BATS_TEST_TMPDIR/backend-args"
}

@test "vup: pnix-install -u updates VUP_DEPS on idempotent skip" {
	make_conf "$WORK/myapp.conf" myapp 'VUP_DEPS="v-analyzer"'
	run "$PNIX_ROOT/bin/pnix-install.sh" -y "$WORK/myapp.conf"
	[ "$status" -eq 0 ]

	local state_file="${PNIX_STATE_FILE:-$PNIX_STATE_DIR/void/state}"
	local token="${PNIX_TOKEN:-$(grep '^PNIX_TOKEN=' "$state_file" | cut -d= -f2)}"
	local rec_ver
	rec_ver="$(grep "^BUILD pnix-${token}-myapp " "$state_file" | awk '{print $4}')"
	export MOCK_INSTALLED="pnix-${token}-myapp v-analyzer"
	export MOCK_PKG_VERSIONS="pnix-${token}-myapp=${rec_ver} v-analyzer=0.0.4_1"
	: >"$VURU_LOG"
	: >"$BATS_TEST_TMPDIR/backend-args"
	export MOCK_VUP_VER="0.0.5_1"
	run "$PNIX_ROOT/bin/pnix-install.sh" -y -u "$WORK/myapp.conf"
	[ "$status" -eq 0 ]
	grep -q -- 'update' "$VURU_LOG"
	grep -q -- "--repository=${PNIX_VUP_BINPKGS_DIR}" "$BATS_TEST_TMPDIR/backend-args"
}

@test "vup: check-profiles.sh validates vup-tools and rejects invalid VUP_MODE or VUP_DEPS" {
	run "$PNIX_ROOT/scripts/check-profiles.sh" --distro void "$PROFILES_ROOT"
	[ "$status" -eq 0 ]

	local bad_root="$BATS_TEST_TMPDIR/bad-profiles"
	mkdir -p "$bad_root/cached_profiles/void/badvup"
	make_conf "$bad_root/cached_profiles/void/badvup/badvup.conf" badvup 'VUP_MODE="invalid"'
	run "$PNIX_ROOT/scripts/check-profiles.sh" --distro void "$bad_root"
	[ "$status" -ne 0 ]

	make_conf "$bad_root/cached_profiles/void/badvup/badvup.conf" badvup 'VUP_DEPS="bad>=1"'
	run "$PNIX_ROOT/scripts/check-profiles.sh" --distro void "$bad_root"
	[ "$status" -ne 0 ]
}
