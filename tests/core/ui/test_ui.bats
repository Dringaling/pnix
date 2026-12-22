#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

bats_require_minimum_version 1.5.0

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/snapshot.sh
	source "$PNIX_ROOT/utils/snapshot.sh"
	unset PNIX_NO_PROMPT
	export PNIX_UI=plain
	STUB_DIR="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB_DIR"
	make_stubs
}

teardown() {
	chmod -R u+w "${PNIX_STATE_DIR:-}" 2>/dev/null || true
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB_DIR/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_FZF_LOG:-/dev/null}"
mode="${MOCK_FZF_MODE:-select}"
case "$mode" in
	cancel) exit 130 ;;
	empty) exit 0 ;;
	all)
		mapfile -t lines
		[ ${#lines[@]} -gt 0 ] || exit 1
		printf '%s\n' "${lines[@]}"
		exit 0
		;;
esac
mapfile -t lines
[ ${#lines[@]} -gt 0 ] || exit 1
if [ -n "${MOCK_FZF_SELECT:-}" ]; then
	found=0
	for line in "${lines[@]}"; do
		case "$line" in
			*"$MOCK_FZF_SELECT"*)
				printf '%s\n' "$line"
				found=1
				;;
		esac
	done
	[ "$found" -eq 1 ] || exit 1
else
	printf '%s\n' "${lines[0]}"
fi
EOF
	cat >"$STUB_DIR/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_GUM_LOG:-/dev/null}"
cmd="${1:-}"
shift || true
case "$cmd" in
	confirm) exit "${MOCK_GUM_CONFIRM_RC:-1}" ;;
	input)
		[ "${MOCK_GUM_INPUT_RC:-0}" -eq 0 ] || exit "$MOCK_GUM_INPUT_RC"
		printf '%s\n' "${MOCK_GUM_INPUT:-}"
		;;
	choose)
		lines=()
		sep=0
		for arg in "$@"; do
			if [ "$sep" -eq 1 ]; then
				lines+=("$arg")
			elif [ "$arg" = "--" ]; then
				sep=1
			fi
		done
		[ "$sep" -eq 1 ] || mapfile -t lines
		[ ${#lines[@]} -gt 0 ] || exit 1
		case "${MOCK_GUM_CHOOSE_MODE:-first}" in
			all) printf '%s\n' "${lines[@]}" ;;
			cancel) exit 130 ;;
			select)
				found=0
				for line in "${lines[@]}"; do
					case "$line" in
						*"${MOCK_GUM_SELECT:-}"*)
							printf '%s\n' "$line"
							found=1
							;;
					esac
				done
				[ "$found" -eq 1 ] || exit 1
				;;
			*) printf '%s\n' "${lines[0]}" ;;
		esac
		;;
	spin)
		while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
			shift
		done
		[ "$#" -gt 0 ] && shift
		"$@"
		;;
esac
EOF
	chmod +x "$STUB_DIR/fzf" "$STUB_DIR/gum"
}

make_conf() {
	local path="$1" name="${2:-myapp}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME="$name"
VERSION="1.0"
DESC="test profile"
DEPS=""
TAGS="pnix"
EOF
}

@test "ui: explicit binary overrides win" {
	export PNIX_GUM_BIN="$STUB_DIR/gum"
	run pnix_ui_tool gum
	[ "$status" -eq 0 ]
	[ "$output" = "$STUB_DIR/gum" ]
}

@test "ui: vendor architecture slot is used" {
	arch="$(uname -m)"
	mkdir -p "$PNIX_ROOT/vendor/gum/$arch"
	cp "$STUB_DIR/gum" "$PNIX_ROOT/vendor/gum/$arch/gum"
	chmod +x "$PNIX_ROOT/vendor/gum/$arch/gum"
	unset PNIX_GUM_BIN
	run pnix_ui_tool gum
	[ "$status" -eq 0 ]
	[ "$output" = "$PNIX_ROOT/vendor/gum/$arch/gum" ]
}

@test "ui: vendor flat slot is used" {
	mkdir -p "$PNIX_ROOT/vendor/fzf"
	cp "$STUB_DIR/fzf" "$PNIX_ROOT/vendor/fzf/fzf"
	chmod +x "$PNIX_ROOT/vendor/fzf/fzf"
	unset PNIX_FZF_BIN
	run pnix_ui_tool fzf
	[ "$status" -eq 0 ]
	[ "$output" = "$PNIX_ROOT/vendor/fzf/fzf" ]
}

@test "ui: PATH is not searched for gum or fzf" {
	mkdir -p "$STUB_DIR/pathonly"
	cp "$STUB_DIR/gum" "$STUB_DIR/pathonly/gum"
	chmod +x "$STUB_DIR/pathonly/gum"
	unset PNIX_GUM_BIN
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PATH='$STUB_DIR/pathonly:$PATH' pnix_ui_tool gum"
	[ "$status" -eq 1 ]
}

@test "ui: plain and non-TTY disable the UI, forced modes enable it" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=plain; pnix_ui_enabled"
	[ "$status" -eq 1 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=auto; unset PNIX_ASSUME_TTY; pnix_ui_enabled"
	[ "$status" -eq 1 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=auto PNIX_ASSUME_TTY=1; pnix_ui_enabled"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=gum; pnix_ui_enabled"
	[ "$status" -eq 0 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=gum PNIX_NO_PROMPT=1; pnix_ui_enabled"
	[ "$status" -eq 1 ]
}

@test "ui: plain confirm defaults to no and accepts yes" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf '\n' | pnix_ui_confirm --prompt 'Proceed?'"
	[ "$status" -eq 1 ]
	[[ "$output" == *"Proceed? [y/N]"* ]]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf 'y\n' | pnix_ui_confirm --prompt 'Proceed?'"
	[ "$status" -eq 0 ]
}

@test "ui: plain confirm default yes accepts Enter and rejects n" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf '\n' | pnix_ui_confirm --default yes --prompt 'Open?'"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Open? [Y/n]"* ]]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf 'n\n' | pnix_ui_confirm --default yes --prompt 'Open?'"
	[ "$status" -eq 1 ]
}

@test "ui: PNIX_NO_PROMPT returns the safe default without reading" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_NO_PROMPT=1 PNIX_UI=plain; pnix_ui_confirm --default no --prompt x"
	[ "$status" -eq 1 ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_NO_PROMPT=1 PNIX_UI=plain; pnix_ui_confirm --default yes --prompt x"
	[ "$status" -eq 0 ]
}

@test "ui: gum confirm receives the default and labels" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log" MOCK_GUM_CONFIRM_RC=0
	run pnix_ui_confirm --default yes --prompt 'Proceed?'
	[ "$status" -eq 0 ]
	grep -q -- '--default' "$MOCK_GUM_LOG"
	! grep -q -- '--default=false' "$MOCK_GUM_LOG"
	grep -q 'Proceed?' "$MOCK_GUM_LOG"

	: >"$MOCK_GUM_LOG"
	export MOCK_GUM_CONFIRM_RC=1
	run pnix_ui_confirm --default no --prompt 'Dangerous?'
	[ "$status" -eq 1 ]
	grep -q -- '--default=false' "$MOCK_GUM_LOG"
	grep -q 'Dangerous?' "$MOCK_GUM_LOG"
}

@test "ui: gum confirm cancel returns 130 (distinct from no=1)" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log" MOCK_GUM_CONFIRM_RC=130
	run pnix_ui_confirm --default yes --prompt 'Proceed?'
	[ "$status" -eq 130 ]
}

@test "ui: pick passes fzf flags and returns the selected line" {
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log" MOCK_FZF_SELECT=beta
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; printf 'alpha,1\nbeta,2\n' | pnix_ui_pick --multi --prompt Pick --header Head --query be --delimiter , --with-nth 1 --preview 'echo {1}' --height 25%"
	[ "$status" -eq 0 ]
	[ "$output" = "beta,2" ]
	grep -q -- '--multi' "$MOCK_FZF_LOG"
	grep -q -- '--prompt Pick' "$MOCK_FZF_LOG"
	grep -q -- '--header Head' "$MOCK_FZF_LOG"
	grep -q -- '--query be' "$MOCK_FZF_LOG"
	grep -q -- '--delimiter ,' "$MOCK_FZF_LOG"
	grep -q -- '--with-nth 1' "$MOCK_FZF_LOG"
	grep -q -- '--preview echo' "$MOCK_FZF_LOG"
	grep -q -- '--height 25%' "$MOCK_FZF_LOG"
}

@test "ui: pick returns multiple lines and handles cancel/empty" {
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export MOCK_FZF_MODE=all
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; printf 'a\nb\n' | pnix_ui_pick --multi"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "a" ]
	[ "${lines[1]}" = "b" ]

	export MOCK_FZF_MODE=cancel
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; printf 'a\nb\n' | pnix_ui_pick --multi"
	[ "$status" -eq 1 ]
	[ -z "$output" ]

	rm -f "$MOCK_FZF_LOG"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '' | pnix_ui_pick --multi"
	[ "$status" -eq 1 ]
	[ ! -e "$MOCK_FZF_LOG" ]
}

@test "ui: pick falls back to plain menu when fzf is unavailable" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	run --separate-stderr setsid -w bash -c "source '$PNIX_ROOT/utils/common.sh'; printf 'alpha\nbeta\n' | PNIX_ROOT='$BATS_TEST_TMPDIR/no-vendor' pnix_ui_pick --multi --header Head" </dev/null
	[ "$status" -eq 1 ]
	[ ! -s "$MOCK_GUM_LOG" ]
	[[ "$stderr" == *"1) alpha"* ]]
	[[ "$stderr" == *"2) beta"* ]]
}

@test "ui: plain menu selects one or many items" {
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '1\n' | pnix_ui_menu --plain -- a b c"
	[ "$status" -eq 0 ]
	[ "$output" = "a" ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '1,3\n' | pnix_ui_menu --plain --multi -- a b c"
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "a" ]
	[ "${lines[1]}" = "c" ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '9\n' | pnix_ui_menu --plain -- a b c"
	[ "$status" -eq 1 ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; pnix_ui_menu --plain </dev/null"
	[ "$status" -eq 1 ]
}

@test "ui: fzf menu receives multi, header and height" {
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log" MOCK_FZF_MODE=all
	export PNIX_UI_HEIGHT=40%
	run --separate-stderr pnix_ui_menu --multi --header Head -- a b
	[ "$status" -eq 0 ]
	[ "${lines[0]}" = "a" ]
	[ "${lines[1]}" = "b" ]
	grep -q -- '--multi' "$MOCK_FZF_LOG"
	grep -q -- '--header Head' "$MOCK_FZF_LOG"
	grep -q -- '--height ~40%' "$MOCK_FZF_LOG"
}

@test "ui: fzf menu cancel (exit 130) returns 1 without falling back" {
	export PNIX_UI=fzf PNIX_GUM_BIN="$STUB_DIR/gum" PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log" MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export MOCK_GUM_CHOOSE_MODE=cancel MOCK_FZF_MODE=cancel
	run _pnix_ui_run_gum_choose 0 "" "" a b
	[ "$status" -eq 1 ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; printf '1\n' | pnix_ui_menu -- a b"
	[ "$status" -eq 1 ]
	[ -z "$output" ]
	[ -s "$MOCK_FZF_LOG" ]
	[[ "$stderr" != *"1) a"* ]]
}

@test "ui: plain menu writes header to stderr only and keeps stdout clean" {
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '1\n' | pnix_ui_menu --plain --header 'Pick action' -- A B"
	[ "$status" -eq 0 ]
	[ "$output" = "A" ]
	[[ "$stderr" == *"Pick action"* ]]
	[[ "$stderr" == *"1) A"* ]]
	[[ "$stderr" == *"2) B"* ]]
}

@test "ui: piped menu without TTY skips gum/fzf in auto mode and uses plain menu" {
	export PNIX_UI=auto PNIX_GUM_BIN="$STUB_DIR/gum" PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log" MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	unset PNIX_ASSUME_TTY
	run --separate-stderr setsid -w bash -c "source '$PNIX_ROOT/utils/common.sh'; printf '2\n' | pnix_ui_menu --header 'Pick action' -- A B" </dev/null
	[ "$status" -eq 0 ]
	[ "$output" = "B" ]
	[ ! -s "$MOCK_GUM_LOG" ]
	[ ! -s "$MOCK_FZF_LOG" ]
	[[ "$stderr" == *"Pick action"* ]]
	[[ "$stderr" == *"1) A"* ]]
	[[ "$stderr" == *"2) B"* ]]
}

@test "ui: ask returns input, default and handles EOF" {
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf 'myapp\n' | pnix_ui_ask --prompt Name"
	[ "$status" -eq 0 ]
	[ "$output" = "myapp" ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf '\n' | pnix_ui_ask --default xfce --prompt Name"
	[ "$status" -eq 0 ]
	[ "$output" = "xfce" ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf '\n' | pnix_ui_ask --prompt Name"
	[ "$status" -eq 1 ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; unset PNIX_NO_PROMPT; export PNIX_UI=plain; printf '' | pnix_ui_ask --default xfce --prompt Name"
	[ "$status" -eq 1 ]
	run --separate-stderr bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_NO_PROMPT=1 PNIX_UI=plain; pnix_ui_ask --default xfce --prompt Name"
	[ "$status" -eq 0 ]
	[ "$output" = "xfce" ]
}

@test "ui: gum ask passes prompt, placeholder and password" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log" MOCK_GUM_INPUT=secret
	run pnix_ui_ask --prompt Name
	[ "$status" -eq 0 ]
	[ "$output" = "secret" ]
	grep -q 'input' "$MOCK_GUM_LOG"
	grep -q -- '--prompt Name' "$MOCK_GUM_LOG"
}

@test "ui: run streams output in plain mode and preserves the exit code" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=plain; pnix_ui_run -- sh -c 'echo hello'"
	[ "$status" -eq 0 ]
	[[ "$output" == *"hello"* ]]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=plain; pnix_ui_run -- sh -c 'echo out; echo err >&2; exit 3'"
	[ "$status" -eq 3 ]
	[[ "$output" == *"out"* ]]
	[[ "$output" == *"err"* ]]
}

@test "ui: run with gum captures a log and reports failures" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	log="$BATS_TEST_TMPDIR/run.log"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=gum PNIX_GUM_BIN='$STUB_DIR/gum' MOCK_GUM_LOG='$BATS_TEST_TMPDIR/gum.log'; pnix_ui_run --title T --log '$log' -- sh -c 'echo hi'"
	[ "$status" -eq 0 ]
	grep -q 'spin' "$MOCK_GUM_LOG"
	grep -q 'hi' "$log"

	log="$BATS_TEST_TMPDIR/fail.log"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=gum PNIX_GUM_BIN='$STUB_DIR/gum' MOCK_GUM_LOG='$BATS_TEST_TMPDIR/gum.log'; pnix_ui_run --log '$log' --tail 2 -- sh -c 'echo one; echo two; echo three; exit 4'"
	[ "$status" -eq 4 ]
	[[ "$output" == *"two"* ]]
	[[ "$output" == *"three"* ]]
	[[ "$output" != *"one"* ]]
	[[ "$output" == *"Full log"* ]]
	[ -f "$log" ]
}

@test "ui: run removes the default log on success and rejects no command" {
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	before="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'pnix-ui-run-*.log' | wc -l)"
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=gum PNIX_GUM_BIN='$STUB_DIR/gum' MOCK_GUM_LOG='$BATS_TEST_TMPDIR/gum.log'; pnix_ui_run -- sh -c 'true'"
	[ "$status" -eq 0 ]
	after="$(find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'pnix-ui-run-*.log' | wc -l)"
	[ "$before" -eq "$after" ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; export PNIX_UI=plain; pnix_ui_run --"
	[ "$status" -eq 1 ]
}

@test "ui: height defaults and invalid values fall back" {
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log" MOCK_FZF_MODE=select
	export PNIX_UI_HEIGHT=bad
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; printf 'a\n' | pnix_ui_pick"
	[ "$status" -eq 0 ]
	grep -q -- '--height 40%' "$MOCK_FZF_LOG"
}

@test "ui: English and Vietnamese UI messages are available" {
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=en pnix_msg msg.ui_yes"
	[ "$output" = "Yes" ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=vi pnix_msg msg.ui_yes"
	[ "$output" = "Có" ]
	run bash -c "source '$PNIX_ROOT/utils/common.sh'; PNIX_LANG=vi pnix_msg msg.ui_run_gc_now"
	[[ "$output" == *"pnix-gc"* ]]
}

@test "install: no args uses the picker and installs the selected profile" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log" MOCK_FZF_SELECT=myapp
	run "$PNIX_ROOT/bin/pnix-install.sh"
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
	[ -f "$PNIX_ROOT/cached_profiles/void/myapp/myapp.conf" ]
}

@test "install: cancelling the picker exits cleanly" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf" MOCK_FZF_MODE=cancel
	run "$PNIX_ROOT/bin/pnix-install.sh"
	[ "$status" -eq 0 ]
	[[ "$output" == *"Cancelled"* ]]
	[ ! -e "$PNIX_ROOT/cached_profiles/void/myapp" ]
}

@test "install: no profiles falls back to asking for a path" {
	make_conf "$WORK/myapp.conf"
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	run bash -c "printf '%s\n' '$WORK/myapp.conf' | '$PNIX_ROOT/bin/pnix-install.sh'"
	[ "$status" -eq 0 ]
	[ -L "$PNIX_ROOT/profiles/void/myapp" ]
}

@test "install: no args stays non-interactive without a TTY" {
	run bash -c "unset PNIX_UI; export PNIX_NO_PROMPT=1; '$PNIX_ROOT/bin/pnix-install.sh'"
	[ "$status" -ne 0 ]
}

@test "remove: no args picks an installed profile and removes it" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export PNIX_STATE_DIR="$BATS_TEST_TMPDIR/state"
	export PNIX_DISTRO=void PNIX_BACKEND=xbps PNIX_TOKEN=deadbeef00
	pnix_snapshot_write "$PNIX_ROOT/profiles/void/myapp.conf" pnix-deadbeef00-myapp deadbeef00 0
	pnix_snapshot_commit myapp
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf"
	export MOCK_FZF_LOG="$BATS_TEST_TMPDIR/fzf.log" MOCK_FZF_SELECT=myapp
	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp"
	run "$PNIX_ROOT/bin/pnix-remove.sh"
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_ROOT/profiles/void/myapp.conf" ]
	grep -q 'xbps-remove -y' "$BATS_TEST_TMPDIR/backend-args"
	grep -q 'pnix-deadbeef00-myapp' "$BATS_TEST_TMPDIR/backend-args"
}

@test "remove: cancelling the picker leaves the profile alone" {
	make_conf "$PNIX_ROOT/profiles/void/myapp.conf"
	export PNIX_UI=fzf PNIX_FZF_BIN="$STUB_DIR/fzf" MOCK_FZF_MODE=cancel
	export MOCK_INSTALLED="pnix-deadbeef00-myapp"
	export MOCK_MANUAL_PKGS="pnix-deadbeef00-myapp"
	run "$PNIX_ROOT/bin/pnix-remove.sh"
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/profiles/void/myapp.conf" ]
	[[ "$output" == *"Cancelled"* ]]
}

@test "remove: no args stays non-interactive without a TTY" {
	run bash -c "unset PNIX_UI; export PNIX_NO_PROMPT=1; '$PNIX_ROOT/bin/pnix-remove.sh'"
	[ "$status" -ne 0 ]
}

@test "xbps install: elevated commands bypass the gum spinner" {
	make_conf "$WORK/app.conf" app
	export PNIX_UI=gum PNIX_GUM_BIN="$STUB_DIR/gum"
	export MOCK_GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	run "$PNIX_ROOT/drivers/xbps/xbpsix-install.sh" "$WORK/app.conf"
	[ "$status" -eq 0 ]
	[ ! -s "$MOCK_GUM_LOG" ]
	grep -q 'xbps-install -Suy' "$BATS_TEST_TMPDIR/backend-args"
}
