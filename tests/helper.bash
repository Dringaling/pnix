#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared BATS helpers for the pnix test suite.
#
# Every test runs inside a throw-away sandbox under $BATS_TEST_TMPDIR, which
# bats creates and removes itself, so the suite only writes in /tmp.
# Leftovers owned by the suite (stale bats tempdirs) are purged once per run
# from setup_file(); tests/cleanup.sh stays available as the manual tool for
# the rest. Backend build dirs are user state: a live pnix-install keeps its
# local repository there, so the suite must never purge $TMPDIR/pnix-build-*.

# Reverse helper location resolution (follows symlinked tests/<subdir>/helper.bash).
_pnix_tests_self="${BASH_SOURCE[0]}"
while [ -L "$_pnix_tests_self" ]; do
  _pnix_tests_dir="$(cd -P "$(dirname "$_pnix_tests_self")" > /dev/null 2>&1 && pwd)"
  _pnix_tests_self="$(readlink "$_pnix_tests_self")"
  [[ $_pnix_tests_self != /* ]] && _pnix_tests_self="${_pnix_tests_dir}/${_pnix_tests_self}"
done
PNIX_TESTS_DIR="$(cd -P "$(dirname "$_pnix_tests_self")" > /dev/null 2>&1 && pwd)"
export PNIX_TESTS_DIR
unset _pnix_tests_self _pnix_tests_dir

# Remove artifacts left behind by previous runs. Call from setup_file().
# Only suite-owned paths are touched; backend build dirs may belong to an
# install that is running right now. The current run's bats tempdir is
# skipped so a purge never deletes the sandbox of the run in progress.
pnix_test_purge_leftovers() {
  local root="${TMPDIR:-/tmp}" dir
  rm -rf "${root}"/pnix-tests-* 2> /dev/null || true
  for dir in "${root}"/bats-run-*; do
    if [ -d "$dir" ] && [ "$dir" != "${BATS_RUN_TMPDIR:-}" ]; then
      chmod -R u+w "$dir" 2> /dev/null || true
      rm -rf "$dir"
    fi
  done
}

# Resolve the pnix-profiles repository next to (or inside) the cores checkout.
pnix_test_profiles_root() {
  local cand
  if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
    printf '%s\n' "$PNIX_PROFILES_ROOT"
    return 0
  fi
  for cand in "$REAL_ROOT" "$REAL_ROOT/pnix-profiles" "$REAL_ROOT/../pnix-profiles"; do
    if [ -d "$cand/profiles" ] || [ -d "$cand/cached_profiles" ] || [ -d "$cand/templates" ]; then
      (cd "$cand" && pwd -P)
      return 0
    fi
  done
  printf '%s\n' "$REAL_ROOT"
}

# Record the repository state so teardown() can prove tests never write to it.
pnix_test_snapshot_repo() {
  REAL_ROOT="$(cd -P "$PNIX_TESTS_DIR/.." && pwd)"
  export REAL_ROOT
  PROFILES_ROOT="$(pnix_test_profiles_root)"
  export PROFILES_ROOT
  git -C "$PROFILES_ROOT" status --porcelain -- profiles cached_profiles unused templates \
    > "$BATS_FILE_TMPDIR/repo.snapshot" 2> /dev/null || true
}

# Create the per-test sandbox and point pnix at it.
pnix_test_setup() {
  REAL_ROOT="${REAL_ROOT:-$(cd -P "$PNIX_TESTS_DIR/.." && pwd)}"
  export REAL_ROOT
  PROFILES_ROOT="$(pnix_test_profiles_root)"
  export PROFILES_ROOT
  unset PNIX_PROFILES_ROOT
  export PNIX_ROOT="$BATS_TEST_TMPDIR/pnix"
  # State, config and local profiles live under XDG dirs; tests that exercise
  # the real XDG defaults unset these overrides. Keeping them inside the
  # sandbox prevents legacy tests from touching $HOME.
  export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/pnix-state"
  export PNIX_STATE_FILE="$PNIX_ROOT/.pnix.state"
  export PNIX_CONFIG_FILE="$PNIX_ROOT/.pnix.local.config"
  export PNIX_LOCAL_PROFILES_ROOT="$PNIX_ROOT/local"
  export PNIX_PKG_META_DIR="$BATS_TEST_TMPDIR/pkg-meta"
  # Backend build dirs follow TMPDIR, so keep them inside the sandbox.
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$PNIX_ROOT" "$TMPDIR"
  cp -a "$REAL_ROOT/bin" "$REAL_ROOT/utils" "$REAL_ROOT/drivers" "$PNIX_ROOT/"
  for _readme in "$REAL_ROOT"/README*.md; do
    [ -f "$_readme" ] && cp -a "$_readme" "$PNIX_ROOT/"
  done
  if [ -d "$REAL_ROOT/scripts" ]; then
    cp -a "$REAL_ROOT/scripts" "$PNIX_ROOT/"
  fi
  if [ -d "$REAL_ROOT/lang" ]; then
    cp -a "$REAL_ROOT/lang" "$PNIX_ROOT/"
  fi
  if [ -d "$PROFILES_ROOT/templates" ]; then
    cp -a "$PROFILES_ROOT/templates" "$PNIX_ROOT/"
  fi
  mkdir -p "$PNIX_ROOT/local/profiles/void" \
    "$PNIX_ROOT/local/cached_profiles/void" \
    "$PNIX_ROOT/local/unused/void"
  # Compatibility aliases for tests written against the old layout. Production
  # code only reads local/; the aliases keep the test suite focused on behavior.
  ln -sfn local/profiles "$PNIX_ROOT/profiles"
  ln -sfn local/cached_profiles "$PNIX_ROOT/cached_profiles"
  ln -sfn local/unused "$PNIX_ROOT/unused"
  export PATH="$PNIX_TESTS_DIR/mocks:$PATH"
  # Ensure mocks are executable regardless of repo file modes.
  chmod +x "$PNIX_TESTS_DIR"/mocks/* 2> /dev/null || true
  export PNIX_FORCE_DISTRO=void
  export PNIX_FORCE_BACKEND=xbps
  export PNIX_NO_PROMPT=1
  export PNIX_SELF_UPDATE_CHECK=0
  export PNIX_INDEX_CACHE_DIR="$BATS_TEST_TMPDIR/index"
  export PNIX_GC_BIN="$PNIX_TESTS_DIR/mocks/pnix-gc"
  # Deterministic identity: token prefixes every package name, epoch goes into
  # the version. Tests that exercise token creation must unset PNIX_TOKEN.
  export PNIX_TOKEN=deadbeef00
  export PNIX_BUILD_EPOCH=1700000000
  # Source builds: keep the xbps-src workspace inside the sandbox and never warn
  # about disk space during tests.
  export PNIX_SRC_DIR="$BATS_TEST_TMPDIR/src"
  export PNIX_SRC_MIN_FREE_MB=0
  # Mocks rely on these; bats does not export them to child processes.
  export BATS_TEST_TMPDIR
  export BATS_TEST_DIRNAME
  export WORK="$BATS_TEST_TMPDIR/work"
  mkdir -p "$WORK"
  cd "$WORK" || return 1
}

# Fail when a test leaves files behind in the repository.
pnix_test_assert_clean_repo() {
  local current
  # Unseal read-only snapshots inside the test sandbox so BATS teardown can
  # remove $BATS_TEST_TMPDIR without Permission denied errors.
  if [ -n "${BATS_TEST_TMPDIR:-}" ] && [ -d "$BATS_TEST_TMPDIR" ]; then
    chmod -R u+w "$BATS_TEST_TMPDIR" 2> /dev/null || true
  fi
  current="$(mktemp)"
  git -C "$PROFILES_ROOT" status --porcelain -- profiles cached_profiles unused templates \
    > "$current" 2> /dev/null || true
  if ! diff -u "$BATS_FILE_TMPDIR/repo.snapshot" "$current"; then
    rm -f "$current"
    echo "tests wrote into the repository; use the sandbox at \$PNIX_ROOT instead" >&2
    return 1
  fi
  rm -f "$current"
}
