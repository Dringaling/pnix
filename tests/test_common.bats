#!/usr/bin/env bats

setup() {
	export PNIX_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
	export PATH="$BATS_TEST_DIRNAME/mocks:$PATH"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

@test "elevate: root runs command directly" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[ "$output" = "hello" ]
}

@test "elevate: non-root with sudo uses sudo" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[[ "$output" == *"hello"* ]]
}

@test "elevate: non-root with only doas uses doas" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; command() { [ \"\$2\" = sudo ] && return 1; builtin command \"\$@\"; }; elevate echo hello"
	[ "$status" -eq 0 ]
	[[ "$output" == *"hello"* ]]
}

@test "elevate: no sudo/doas errors" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 1000; }; command() { return 1; }; elevate echo hello"
	[ "$status" -eq 1 ]
}

@test "elevate: preserves exit code of wrapped command" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate false"
	[ "$status" -eq 1 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate true"
	[ "$status" -eq 0 ]
}

@test "log_info: prints [INFO] to stdout" {
	run log_info "hello"
	[ "$status" -eq 0 ]
	[[ "$output" == *"[INFO]"* ]]
	[[ "$output" == *"hello"* ]]
}

@test "log_warn: prints [WARN] to stderr" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; log_warn 'careful' 2>&1 1>/dev/null"
	[[ "$output" == *"[WARN]"* ]]
	[[ "$output" == *"careful"* ]]
}

@test "log_err: prints [ERROR] to stderr" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; log_err 'boom' 2>&1 1>/dev/null"
	[[ "$output" == *"[ERROR]"* ]]
	[[ "$output" == *"boom"* ]]
}

@test "show_help: PNIX_LANG selects language" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=vi show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: LANG selects language" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; LANG=vi_VN.UTF-8 show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: PNIX_LANG takes precedence over LANG" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "VI HELP" >"$dir/pnix-test.vi.help"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=vi LANG=en_US.UTF-8 show_help pnix-test '$dir'"
	[[ "$output" == *"VI HELP"* ]]
}

@test "show_help: falls back to en when no lang set" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_LANG LANG; show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: unknown language falls back to en" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "EN HELP" >"$dir/pnix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=fr show_help pnix-test '$dir'"
	[[ "$output" == *"EN HELP"* ]]
}

@test "show_help: concatenates pnix and backend help" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "PNIX HELP" >"$dir/pnix-test.en.help"
	echo "BACKEND HELP" >"$dir/xbpsix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-test '$dir' xbpsix-test"
	[[ "$output" == *"PNIX HELP"* ]]
	[[ "$output" == *"BACKEND HELP"* ]]
}

@test "show_help: missing help files errors" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-missing '$dir'"
	[ "$status" -ne 0 ]
}

@test "show_help: backend-only help still prints" {
	local dir="$BATS_TEST_TMPDIR/help"
	mkdir -p "$dir"
	echo "BACKEND HELP" >"$dir/xbpsix-test.en.help"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; show_help pnix-missing '$dir' xbpsix-test"
	[[ "$output" == *"BACKEND HELP"* ]]
}

@test "elevate: passes multiple arguments" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; id() { echo 0; }; elevate echo a b c"
	[ "$status" -eq 0 ]
	[ "$output" = "a b c" ]
}
