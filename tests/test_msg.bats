#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Message catalogues: lookup, language fallback and format placeholders.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "msg: English catalog formats printf arguments" {
	[ "$(PNIX_LANG=en pnix_msg msg.skipped_profile myapp)" = "Skipped profile 'myapp'." ]
}

@test "msg: Vietnamese catalog is selected by PNIX_LANG" {
	[ "$(PNIX_LANG=vi pnix_msg msg.skipped_profile myapp)" = "Đã bỏ qua profile 'myapp'." ]
}

@test "msg: unknown language falls back to English" {
	[ "$(PNIX_LANG=fr pnix_msg msg.skipped_profile myapp)" = "Skipped profile 'myapp'." ]
}

@test "msg: missing key is visible instead of empty" {
	run pnix_msg msg.definitely_missing_key
	[ "$status" -eq 1 ]
	[ "$output" = "??msg.definitely_missing_key??" ]
}

@test "msg: log_*_t keeps level, stream and src prefix" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; log_warn_t msg.skipped_pnix_gc; log_err_t msg.cancelled; src_info_t msg.artifact /tmp/x"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[WARN] Skipped pnix-gc."* ]]
	[[ "$output" == *"[ERROR] Cancelled."* ]]
	[[ "$output" == *"[INFO][pnix:src] Artifact: /tmp/x"* ]]
}

@test "msg: en and vi catalogs contain the same keys and placeholders" {
	run python3 - "$REAL_ROOT/lang" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
def read(lang):
    data = {}
    for p in sorted((root / lang / 'log').rglob('*.log')):
        for line in p.read_text().splitlines():
            if not line or line.startswith('#'):
                continue
            key, text = line.split('|', 1)
            if key in data:
                raise SystemExit(f'duplicate key {key} in {lang}')
            data[key] = text
    if not data:
        raise SystemExit(f'no log catalogs found for {lang}')
    return data
en = read('en')
vi = read('vi')
missing = sorted(set(en) - set(vi))
extra = sorted(set(vi) - set(en))
bad = sorted(k for k in en if k in vi and en[k].count('%s') != vi[k].count('%s'))
if missing or extra or bad:
    print('missing:', missing)
    print('extra:', extra)
    print('placeholder mismatch:', bad)
    sys.exit(1)
print(len(en), 'keys in sync')
PY
	[ "$status" -eq 0 ]
	[[ "$output" == *"keys in sync"* ]]
}

@test "msg: production code has no uncatalogued log_* literals" {
	run grep -RInE '\b(log_(info|warn|err)|src_(info|warn|err))[[:space:]]+"' \
		"$REAL_ROOT/bin" "$REAL_ROOT/drivers" "$REAL_ROOT/scripts" \
		"$REAL_ROOT/utils/common.sh" "$REAL_ROOT/utils/detect.sh"
	[ "$status" -eq 1 ]
}
