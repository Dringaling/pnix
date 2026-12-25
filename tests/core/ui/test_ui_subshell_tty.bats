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
	export PNIX_LANG=en
	export PNIX_UI=auto
	export PNIX_NO_SELF_UPDATE_CHECK=1
	unset PNIX_NO_PROMPT
	unset PNIX_ASSUME_TTY

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
case "${1:-}" in
  input)
    if [ -n "${MOCK_GUM_INPUT_QUEUE:-}" ] && [ -s "$MOCK_GUM_INPUT_QUEUE" ]; then
      val="$(head -n1 "$MOCK_GUM_INPUT_QUEUE")"
      tail -n +2 "$MOCK_GUM_INPUT_QUEUE" >"${MOCK_GUM_INPUT_QUEUE}.tmp"
      mv "${MOCK_GUM_INPUT_QUEUE}.tmp" "$MOCK_GUM_INPUT_QUEUE"
      printf '%s\n' "$val"
      exit 0
    fi
    printf '%s\n' "${MOCK_GUM_INPUT:-mock-input}"
    exit 0
    ;;
  choose)
    if [ -n "${MOCK_GUM_CHOOSE_QUEUE:-}" ] && [ -s "$MOCK_GUM_CHOOSE_QUEUE" ]; then
      val="$(head -n1 "$MOCK_GUM_CHOOSE_QUEUE")"
      tail -n +2 "$MOCK_GUM_CHOOSE_QUEUE" >"${MOCK_GUM_CHOOSE_QUEUE}.tmp"
      mv "${MOCK_GUM_CHOOSE_QUEUE}.tmp" "$MOCK_GUM_CHOOSE_QUEUE"
      printf '%s\n' "$val"
      exit 0
    fi
    # Return the first item after --
    while [ "$#" -gt 0 ]; do
      if [ "$1" = "--" ]; then
        shift
        printf '%s\n' "${1:-}"
        exit 0
      fi
      shift
    done
    exit 1
    ;;
  style | join)
    printf '%s\n' "${*: -1}"
    exit 0
    ;;
esac
exit 0
EOF
	chmod +x "$STUB/gum"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FZF_LOG:?}"
mapfile -t lines
[ "${#lines[@]}" -gt 0 ] || exit 1
if [ -n "${MOCK_FZF_QUEUE:-}" ] && [ -s "$MOCK_FZF_QUEUE" ]; then
  val="$(head -n1 "$MOCK_FZF_QUEUE")"
  tail -n +2 "$MOCK_FZF_QUEUE" >"${MOCK_FZF_QUEUE}.tmp"
  mv "${MOCK_FZF_QUEUE}.tmp" "$MOCK_FZF_QUEUE"
  printf '%s\n' "$val"
  exit 0
fi
if [[ "$*" == *"--header-lines"* ]] && [ "${#lines[@]}" -gt 1 ]; then
  printf '%s\n' "${lines[1]}"
else
  printf '%s\n' "${lines[0]}"
fi
EOF
	chmod +x "$STUB/fzf"

	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"

	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/office" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/fonts" \
		"$PNIX_PROFILES_ROOT/catalog/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/office/office.conf" <<'EOF'
NAME="office"
VERSION="1.0_1"
DESC="Office suite"
DEPS="libreoffice"
TAGS="office"
EOF
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/fonts/fonts.conf" <<'EOF'
NAME="fonts"
VERSION="1.0_1"
DESC="Base fonts"
DEPS="noto-fonts-ttf"
TAGS="fonts"
EOF
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\nprofile\toffice\tprofile\tfonts\t90\tfonts\n' \
		>"$PNIX_PROFILES_ROOT/catalog/void/void-recommend.tsv"
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\n' \
		>"$PNIX_PROFILES_ROOT/catalog/void/void-official.tsv"
}

teardown() {
	pnix_test_assert_clean_repo
}

# Run a bash snippet with real PTY attached to stdin/stderr (or stderr-only)
# and a pipe attached to stdout, mirroring var="$(...)" in a real terminal.
# Usage: run_in_capture_pty <mode: stdin_stderr|stderr_only|all_tty|no_tty> <bash_code>
run_in_capture_pty() {
	local mode="$1" code="$2"
	python3 - "$mode" "$code" <<'PY'
import os, pty, select, subprocess, sys

mode, code = sys.argv[1], sys.argv[2]
master = slave = None
try:
    if mode != "no_tty":
        master, slave = pty.openpty()

    if mode == "stdin_stderr":
        stdin_fd, stdout_fd, stderr_fd = slave, subprocess.PIPE, slave
    elif mode == "stderr_only":
        stdin_fd, stdout_fd, stderr_fd = subprocess.DEVNULL, subprocess.PIPE, slave
    elif mode == "all_tty":
        stdin_fd, stdout_fd, stderr_fd = slave, slave, slave
    else:
        stdin_fd, stdout_fd, stderr_fd = subprocess.DEVNULL, subprocess.PIPE, subprocess.PIPE

    proc = subprocess.Popen(
        ["bash", "-c", code],
        stdin=stdin_fd,
        stdout=stdout_fd,
        stderr=stderr_fd,
        close_fds=True,
    )
    if slave is not None:
        os.close(slave)
        slave = None

    # Drain PTY master while child runs so stderr output never blocks.
    pty_chunks = []
    out_chunks = []
    err_chunks = []
    watch = []
    if master is not None:
        watch.append(master)
    if proc.stdout is not None:
        watch.append(proc.stdout.fileno())
    if proc.stderr is not None:
        watch.append(proc.stderr.fileno())

    while watch:
        rlist, _, _ = select.select(watch, [], [], 0.2)
        if not rlist and proc.poll() is not None:
            break
        for fd in rlist:
            try:
                data = os.read(fd, 4096)
            except OSError:
                data = b""
            if not data:
                watch.remove(fd)
                continue
            if master is not None and fd == master:
                pty_chunks.append(data)
            elif proc.stdout is not None and fd == proc.stdout.fileno():
                out_chunks.append(data)
            else:
                err_chunks.append(data)

    rc = proc.wait()
    if out_chunks:
        sys.stdout.buffer.write(b"".join(out_chunks))
    if err_chunks:
        sys.stderr.buffer.write(b"".join(err_chunks))
    elif pty_chunks:
        sys.stderr.buffer.write(b"".join(pty_chunks))
    sys.exit(rc)
finally:
    if slave is not None:
        os.close(slave)
    if master is not None:
        os.close(master)
PY
}

@test "subshell-tty: capture_enabled is true when stdin+stderr are PTY and stdout is a pipe" {
	run run_in_capture_pty stdin_stderr '
		source "$PNIX_ROOT/utils/common.sh"
		if pnix_ui_enabled; then
			echo "enabled=1"
		else
			echo "enabled=0"
		fi
		if pnix_ui_capture_enabled; then
			echo "capture=1"
		else
			echo "capture=0"
		fi
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"enabled=0"* ]]
	[[ "$output" == *"capture=1"* ]]
}

@test "subshell-tty: capture_enabled and use_tool_capture fzf succeed with stderr-only PTY" {
	run run_in_capture_pty stderr_only '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_ui_capture_enabled && pnix_ui_use_tool_capture fzf && echo "ok"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"ok"* ]]
}

@test "subshell-tty: capture_enabled returns false when no descriptor is a PTY" {
	run run_in_capture_pty no_tty '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_ui_capture_enabled
	'
	[ "$status" -ne 0 ]
}

@test "subshell-tty: plain mode and PNIX_NO_PROMPT disable capture_enabled even on PTY" {
	PNIX_UI=plain run run_in_capture_pty stdin_stderr '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_ui_capture_enabled
	'
	[ "$status" -ne 0 ]

	PNIX_NO_PROMPT=1 run run_in_capture_pty stdin_stderr '
		source "$PNIX_ROOT/utils/common.sh"
		pnix_ui_use_tool_capture gum
	'
	[ "$status" -ne 0 ]
}

@test "subshell-tty: pnix_ui_ask uses gum input inside command substitution under PNIX_UI=auto" {
	MOCK_GUM_INPUT="office" run run_in_capture_pty stdin_stderr '
		source "$PNIX_ROOT/utils/common.sh"
		ans="$(pnix_ui_ask --prompt "Search")"
		printf "ANS=%s\n" "$ans"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"ANS=office"* ]]
	[ -s "$GUM_LOG" ]
	grep -q '^input ' "$GUM_LOG"
}

@test "subshell-tty: pnix-search --select-tsv works inside command substitution under PNIX_UI=auto" {
	run run_in_capture_pty stdin_stderr '
		selected="$("$PNIX_ROOT/bin/pnix-search.sh" --no-repo --select-tsv office)"
		printf "SELECTED=%s\n" "$selected"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"SELECTED=profile	office	"* ]]
	[ -s "$FZF_LOG" ]
}

@test "subshell-tty: pnix-search without --select-tsv stays plain when stdout is piped" {
	run run_in_capture_pty stdin_stderr '
		"$PNIX_ROOT/bin/pnix-search.sh" --no-repo office
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	[ ! -s "$FZF_LOG" ]
}

@test "subshell-tty: pnix-search --select-tsv still fails when completely non-interactive" {
	run run_in_capture_pty no_tty '
		"$PNIX_ROOT/bin/pnix-search.sh" --no-repo --select-tsv office
	'
	[ "$status" -ne 0 ]
	[[ "$output" == *"--select-tsv"* ]]
}

@test "subshell-tty: pnix-recommend --select works inside command substitution under PNIX_UI=auto" {
	run run_in_capture_pty stdin_stderr '
		picked="$("$PNIX_ROOT/bin/pnix-recommend.sh" --select office)"
		printf "PICKED=%s\n" "$picked"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"PICKED="* ]]
	[ -s "$FZF_LOG" ]
}

@test "subshell-tty: pnix-flow survives a failed search and returns to the main menu" {
	local fzf_q="$BATS_TEST_TMPDIR/fzf.queue"
	local input_q="$BATS_TEST_TMPDIR/input.queue"
	export MOCK_FZF_QUEUE="$fzf_q"
	export MOCK_GUM_INPUT_QUEUE="$input_q"
	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.list"

	# 1) Pick Search, search for non-existent keyword (fails), then 2) Pick Exit.
	printf 'Search and add\nExit\n' >"$fzf_q"
	printf 'zzz-no-such-package-xyz\n' >"$input_q"

	run run_in_capture_pty all_tty '
		"$PNIX_ROOT/bin/pnix-flow.sh"
	'
	[ "$status" -eq 0 ]
	# fzf menu was invoked at least twice (Search, then Exit after surviving failed search)
	[ "$(wc -l <"$FZF_LOG")" -ge 2 ]
}
