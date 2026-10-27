#!/usr/bin/env bats

setup() {
  export PNIX_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export PATH="$BATS_TEST_DIRNAME/mocks:$PATH"
  export PNIX_FORCE_DISTRO=void
  export PNIX_FORCE_BACKEND=xbps
  mkdir -p "$PNIX_ROOT/profiles/void" "$PNIX_ROOT/unused/void"
}

make_conf() {
  local path="$1" name="${2:-myapp}"
  cat > "$path" <<EOF
NAME=$name
VERSION=1.0
DESC=test profile
DEPS=""
TAGS="pnix"
EOF
}

@test "gc: -h prints help and exits 0" {
  run "$PNIX_ROOT/bin/pnix-gc.sh" -h
  [ "$status" -eq 0 ]
}

@test "gc: broken symlink removed" {
  ln -s "$BATS_TEST_TMPDIR/nonexistent" "$PNIX_ROOT/profiles/void/broken.conf"
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  [ ! -L "$PNIX_ROOT/profiles/void/broken.conf" ]
}

@test "gc: --dry-run keeps broken symlink" {
  ln -s "$BATS_TEST_TMPDIR/nonexistent" "$PNIX_ROOT/profiles/void/broken.conf"
  run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
  [ -L "$PNIX_ROOT/profiles/void/broken.conf" ]
}

@test "gc: ACTIVE_PACKAGES built from valid .conf" {
  make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
  make_conf "$PNIX_ROOT/profiles/void/bar.conf" bar
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  grep -q 'foo' "$BATS_TEST_TMPDIR/backend-args"
  grep -q 'bar' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: .conf missing NAME skipped" {
  echo "VERSION=1.0" > "$PNIX_ROOT/profiles/void/bad.conf"
  make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  [ "$status" -eq 0 ]
}

@test "gc: --active-list passed to backend" {
  make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  grep -q -- '--active-list' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: --dry-run forwarded to backend" {
  run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
  grep -q -- '--dry-run' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc: -u removes unused files" {
  touch "$PNIX_ROOT/unused/void/a.conf" "$PNIX_ROOT/unused/void/b.conf"
  run "$PNIX_ROOT/bin/pnix-gc.sh" -u
  [ -z "$(ls -A "$PNIX_ROOT/unused/void")" ]
}

@test "gc: --dry-run -u keeps unused files" {
  touch "$PNIX_ROOT/unused/void/a.conf"
  run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run -u
  [ -f "$PNIX_ROOT/unused/void/a.conf" ]
}

@test "gc backend: orphan metapackage removed" {
  make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
  export MOCK_MANUAL_PKGS="foo-1.0_1 bar-2.0_1 baz-3.0_1"
  export MOCK_PNIX_TAGS="foo baz"
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
  grep -q 'baz' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: --dry-run does not remove" {
  make_conf "$PNIX_ROOT/profiles/void/foo.conf" foo
  export MOCK_MANUAL_PKGS="foo-1.0_1 baz-3.0_1"
  export MOCK_PNIX_TAGS="foo baz"
  run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
  ! grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: orphans cleaned" {
  export MOCK_ORPHANS="orphan1 orphan2"
  run "$PNIX_ROOT/bin/pnix-gc.sh"
  grep -q 'xbps-remove' "$BATS_TEST_TMPDIR/backend-args"
}

@test "gc backend: --dry-run skips orphan cleanup" {
  export MOCK_ORPHANS="orphan1"
  run "$PNIX_ROOT/bin/pnix-gc.sh" --dry-run
  ! grep -q 'xbps-remove -yoO' "$BATS_TEST_TMPDIR/backend-args"
}
