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
	export REPO_SEARCH_LOG="$BATS_TEST_TMPDIR/repo-search.log"
	export RECOMMEND_SELECT_LOG="$BATS_TEST_TMPDIR/recommend-select.log"

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
case "${1:-}" in
  confirm)
    [ "${MOCK_GUM_CONFIRM:-1}" = "0" ] && exit 0
    exit 1
    ;;
  input)
    if [ -n "${MOCK_GUM_INPUT_QUEUE:-}" ] && [ -s "$MOCK_GUM_INPUT_QUEUE" ]; then
      val="$(head -n1 "$MOCK_GUM_INPUT_QUEUE")"
      tail -n +2 "$MOCK_GUM_INPUT_QUEUE" >"${MOCK_GUM_INPUT_QUEUE}.tmp"
      mv "${MOCK_GUM_INPUT_QUEUE}.tmp" "$MOCK_GUM_INPUT_QUEUE"
      printf '%s\n' "$val"
      exit 0
    fi
    printf '%s\n' "${MOCK_GUM_INPUT:-}"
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
    exit 130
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
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
mapfile -t lines
if [ -n "${MOCK_FZF_MENU_QUEUE:-}" ]; then
  if [ -s "$MOCK_FZF_MENU_QUEUE" ]; then
    val="$(head -n1 "$MOCK_FZF_MENU_QUEUE")"
    tail -n +2 "$MOCK_FZF_MENU_QUEUE" >"${MOCK_FZF_MENU_QUEUE}.tmp"
    mv "${MOCK_FZF_MENU_QUEUE}.tmp" "$MOCK_FZF_MENU_QUEUE"
    for line in "${lines[@]}"; do
      if [ "${line%%$'\t'*}" = "$val" ]; then
        printf '%s\n' "$line"
        exit 0
      fi
    done
    printf '%s\n' "$val"
    exit 0
  fi
  exit 130
fi
[ "${#lines[@]}" -gt 0 ] || exit 1
printf '%s\n' "${lines[0]}"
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
	cp -a "$PROFILES_ROOT/templates" "$PNIX_PROFILES_ROOT/templates"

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
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\nlibreoffice\tvoid\tOffice suite\t\toffice,doc\t\t\n' \
		>"$PNIX_PROFILES_ROOT/catalog/void/void-official.tsv"
	printf 'phrase\texpand\nvan ban\tdocument\n' \
		>"$PNIX_PROFILES_ROOT/catalog/keyword-map.tsv"
	printf 'source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key\nprofile\toffice\tprofile\tfonts\t90\tfonts\n' \
		>"$PNIX_PROFILES_ROOT/catalog/void/void-recommend.tsv"

	# Stub xbpsix-search.sh so repo queries and --deps work cleanly offline.
	cat >"$PNIX_ROOT/drivers/xbps/xbpsix-search.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--deps" ]; then
  printf 'dep-a\ndep-b\n'
  exit 0
fi
printf '%s\n' "$*" >>"${REPO_SEARCH_LOG:?}"
for term in "$@"; do
  if [ "$term" = "parallel" ]; then
    printf 'repo\tparallel\tGNU Parallel shell tool\t-\t-\t20250101_1\n'
  fi
done
exit 0
EOF
	chmod +x "$PNIX_ROOT/drivers/xbps/xbpsix-search.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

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

    watch = []
    if master is not None:
        watch.append(master)
    if proc.stdout is not None:
        watch.append(proc.stdout.fileno())
    if proc.stderr is not None:
        watch.append(proc.stderr.fileno())

    pty_chunks, out_chunks, err_chunks = [], [], []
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

@test "fix-1: pnix-core preview for catalog package emits no [ERROR] trap" {
	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id void:libreoffice
	[ "$status" -eq 0 ]
	[[ "$output" == *"libreoffice"* ]]
	[[ "$output" != *"[ERROR]"* ]]
	[[ "$output" != *"preview-fields.sh"* ]]
}

@test "fix-1: pnix-core preview for profile renders cleanly with no [ERROR] trap" {
	run "$PNIX_ROOT/libexec/pnix-core" preview --distro void --id profile:office
	[ "$status" -eq 0 ]
	[[ "$output" == *"office"* ]]
	[[ "$output" == *"Office suite"* ]]
	[[ "$output" != *"[ERROR]"* ]]
}

@test "fix-2: ASCII package query 'parallel' falls back to repo search with --yes" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --yes parallel
	[ "$status" -eq 0 ]
	[[ "$output" == *"parallel"* ]]
	[[ "$output" == *"GNU Parallel"* ]]
	grep -qx -- "--term parallel" "$REPO_SEARCH_LOG"
}

@test "fix-2: pnix-search --select-tsv parallel uses gum confirm inside subshell PTY" {
	MOCK_GUM_CONFIRM=0 run run_in_capture_pty stdin_stderr '
		sel="$("$PNIX_ROOT/bin/pnix-search.sh" --select-tsv parallel)"
		printf "SEL=%s\n" "$sel"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"SEL=repo	parallel	"* ]]
	grep -q '^confirm ' "$GUM_LOG"
	grep -qx -- "--term parallel" "$REPO_SEARCH_LOG"
}

@test "fix-2: plain pnix_ui_confirm writes prompt to stderr, keeping captured stdout clean" {
	run bash -c '
		source "$PNIX_ROOT/utils/common.sh"
		export PNIX_UI=plain
		unset PNIX_NO_PROMPT
		captured="$(printf "y\n" | pnix_ui_confirm --prompt "Search repo?")"
		printf "CAPTURED=[%s]\n" "$captured"
	'
	[ "$status" -eq 0 ]
	[[ "$output" == *"CAPTURED=[]"* ]]
	[[ "$output" == *"Search repo? [y/N]"* ]]
}

@test "fix-2: non-ASCII query absent from keyword-map does not query repo" {
	run "$PNIX_ROOT/bin/pnix-search.sh" --plain --yes "gói không tồn tại"
	[ "$status" -eq 1 ]
	[ ! -s "$REPO_SEARCH_LOG" ]
}

@test "fix-3: pnix-flow asks before opening recommendations after create; declining skips --select" {
	local choose_q="$BATS_TEST_TMPDIR/choose.queue"
	local input_q="$BATS_TEST_TMPDIR/input.queue"
	export MOCK_FZF_MENU_QUEUE="$choose_q"
	export MOCK_GUM_INPUT_QUEUE="$input_q"
	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.list"

	cat >"$PNIX_ROOT/bin/pnix-search.sh" <<'EOF'
#!/usr/bin/env bash
printf 'catalog\tlibreoffice\tOffice\toffice\t-\t-\n'
EOF
	cat >"$PNIX_ROOT/bin/pnix-recommend.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--tsv" ]; then
  printf 'package\tlibreoffice-i18n-vi\t4\tgeneric\tfallback\tVietnamese pack\n'
  exit 0
fi
printf '%s\n' "$*" >>"${RECOMMEND_SELECT_LOG:?}"
exit 0
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-search.sh" "$PNIX_ROOT/bin/pnix-recommend.sh"

	printf 'Search and add\nCreate profile from 1 package(s)\nExit\n' >"$choose_q"
	printf 'office\nmy-office\nMy Office\noffice\n' >"$input_q"

	MOCK_GUM_CONFIRM=1 run run_in_capture_pty all_tty '"$PNIX_ROOT/bin/pnix-flow.sh"'
	[ "$status" -eq 0 ]
	grep -q 'confirm .*recommendation' "$GUM_LOG"
	[ ! -s "$RECOMMEND_SELECT_LOG" ]
}

@test "fix-3: pnix-flow opens recommendations after create when user confirms yes" {
	local choose_q="$BATS_TEST_TMPDIR/choose.queue"
	local input_q="$BATS_TEST_TMPDIR/input.queue"
	export MOCK_FZF_MENU_QUEUE="$choose_q"
	export MOCK_GUM_INPUT_QUEUE="$input_q"
	export PNIX_CART_FILE="$BATS_TEST_TMPDIR/cart.list"

	cat >"$PNIX_ROOT/bin/pnix-search.sh" <<'EOF'
#!/usr/bin/env bash
printf 'catalog\tlibreoffice\tOffice\toffice\t-\t-\n'
EOF
	cat >"$PNIX_ROOT/bin/pnix-recommend.sh" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = "--tsv" ]; then
  printf 'profile\tfonts\t90\tfonts\texplicit\tBase fonts\n'
  exit 0
fi
printf '%s\n' "$*" >>"${RECOMMEND_SELECT_LOG:?}"
printf 'profile\tfonts\t90\tfonts\texplicit\tBase fonts\n'
exit 0
EOF
	chmod +x "$PNIX_ROOT/bin/pnix-search.sh" "$PNIX_ROOT/bin/pnix-recommend.sh"

	printf 'Search and add\nCreate profile from 1 package(s)\nExit\n' >"$choose_q"
	printf 'office\nmy-office\nMy Office\noffice\n' >"$input_q"

	MOCK_GUM_CONFIRM=0 run run_in_capture_pty all_tty '"$PNIX_ROOT/bin/pnix-flow.sh"'
	[ "$status" -eq 0 ]
	[ -s "$RECOMMEND_SELECT_LOG" ]
	grep -qx 'profile:fonts' "$PNIX_CART_FILE"
}

@test "fix-4: cancelling pnix-recommend --select with Esc exits 0 with no [ERROR]" {
	MOCK_FZF_CANCEL=1 run run_in_capture_pty stdin_stderr '
		"$PNIX_ROOT/bin/pnix-recommend.sh" --select office
	'
	[ "$status" -eq 0 ]
	[[ "$output" != *"[ERROR]"* ]]
	[[ "$output" != *"pnix-recommend.sh"* ]]
}

@test "fix-4: pnix-recommend --select passes dedicated recommendation instruction to fzf" {
	run run_in_capture_pty stdin_stderr '
		"$PNIX_ROOT/bin/pnix-recommend.sh" --select office
	'
	[ "$status" -eq 0 ]
	grep -q 'Related recommendations' "$FZF_LOG"
}

@test "fix-5: pnix-create-profile and pnix-update-profile preserve single and trailing --packages items" {
	run "$PNIX_ROOT/bin/pnix-create-profile.sh" single-pkg --tags office --packages libreoffice --no-install --no-enable
	[ "$status" -eq 0 ]
	grep -q 'libreoffice' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/single-pkg/single-pkg.conf"

	run "$PNIX_ROOT/bin/pnix-update-profile.sh" single-pkg --packages "foo,bar" --yes --no-install
	[ "$status" -eq 0 ]
	grep -q 'foo' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/single-pkg/single-pkg.conf"
	grep -q 'bar' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/single-pkg/single-pkg.conf"
}
