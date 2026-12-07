#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

make_git_repo() {
	local dir="$1"
	git init -q -b main "$dir"
	git -C "$dir" config user.name Test
	git -C "$dir" config user.email test@example.com
}

commit_repo() {
	local dir="$1" message="$2"
	git -C "$dir" add -A
	git -C "$dir" commit -q -m "$message"
}

make_remote() {
	local bare="$1" seed="$2"
	git init -q --bare "$bare"
	git -C "$seed" remote add origin "$bare"
	git -C "$seed" push -q -u origin HEAD:main
}

advance_remote() {
	local bare="$1" work="$2" file="$3" text="$4"
	rm -rf "$work"
	git clone -q "$bare" "$work"
	git -C "$work" config user.name Test
	git -C "$work" config user.email test@example.com
	mkdir -p "$(dirname "$work/$file")"
	printf '%s\n' "$text" >"$work/$file"
	git -C "$work" add -A
	git -C "$work" commit -q -m "upstream: $text"
	git -C "$work" push -q origin HEAD:main
}

# Install a git wrapper that records the environment of every call and fails
# fetch on purpose, so tests never touch a real remote.
write_git_mock() {
	local mock="$BATS_TEST_TMPDIR/git-mock"
	REAL_GIT="$(command -v git)"
	export REAL_GIT
	export GIT_LOG="$BATS_TEST_TMPDIR/git.log"
	cat >"$mock" <<'EOF'
#!/usr/bin/env bash
printf 'CALL argv=%s prompt=%s askpass=%s ssh=%s stdin=%s\n' \
	"$*" "${GIT_TERMINAL_PROMPT-<unset>}" "${GIT_ASKPASS-<unset>}" \
	"${GIT_SSH_COMMAND-<unset>}" \
	"$(readlink /proc/self/fd/0 2> /dev/null || printf unknown)" >>"$GIT_LOG"
if [ "${1:-}" = "-C" ] && [ "${3:-}" = "fetch" ]; then
	exit "${GIT_FETCH_STATUS:-1}"
fi
exec "$REAL_GIT" "$@"
EOF
	chmod +x "$mock"
	export PNIX_GIT_BIN="$mock"
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_PROFILES_ROOT/local/profiles/void" \
		"$PNIX_PROFILES_ROOT/local/cached_profiles/void" \
		"$PNIX_PROFILES_ROOT/local/unused/void"
	make_git_repo "$PNIX_ROOT"
	make_git_repo "$PNIX_PROFILES_ROOT"
	printf 'seed\n' >"$PNIX_PROFILES_ROOT/cached_profiles/void/seed.txt"
	commit_repo "$PNIX_ROOT" "cores base"
	commit_repo "$PNIX_PROFILES_ROOT" "profiles base"
	make_remote "$BATS_TEST_TMPDIR/cores.git" "$PNIX_ROOT"
	make_remote "$BATS_TEST_TMPDIR/profiles.git" "$PNIX_PROFILES_ROOT"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "update: -h prints help and exits 0" {
	run "$PNIX_ROOT/bin/pnix-update.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"--check"* ]]
}

@test "update: up-to-date exits 0" {
	run "$PNIX_ROOT/bin/pnix-update.sh" -y
	[ "$status" -eq 0 ]
	[[ "$output" == *"up to date"* ]]
}

@test "update: cores behind pulls with -y" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/update-marker.txt" ]
}

@test "update: profiles behind pulls with -y" {
	advance_remote "$BATS_TEST_TMPDIR/profiles.git" "$BATS_TEST_TMPDIR/profileswork" cached_profiles/void/new.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	[ -f "$PNIX_PROFILES_ROOT/cached_profiles/void/new.txt" ]
}

@test "update: --check exits 1 when behind and does not pull" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" --check --no-profiles
	[ "$status" -eq 1 ]
	[ ! -f "$PNIX_ROOT/update-marker.txt" ]
}

@test "update: --check exits 0 when up to date" {
	run "$PNIX_ROOT/bin/pnix-update.sh" --check
	[ "$status" -eq 0 ]
}

@test "update: --dry-run does not pull" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" --dry-run --no-profiles
	[ "$status" -eq 0 ]
	[ ! -f "$PNIX_ROOT/update-marker.txt" ]
}

@test "update: dirty tracked file refuses the update" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	printf '\n# local\n' >>"$PNIX_ROOT/bin/pnix-list.sh"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 1 ]
	[ ! -f "$PNIX_ROOT/update-marker.txt" ]
}

@test "update: untracked file does not block the update" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	printf 'note\n' >"$PNIX_ROOT/notes.txt"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 0 ]
	[ -f "$PNIX_ROOT/update-marker.txt" ]
	[ -f "$PNIX_ROOT/notes.txt" ]
}

@test "update: diverged history refuses the update" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	printf '\n# local\n' >>"$PNIX_ROOT/bin/pnix-list.sh"
	commit_repo "$PNIX_ROOT" "local change"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 1 ]
}

@test "update: --assume-no does not pull" {
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" --assume-no --no-profiles
	[ "$status" -eq 0 ]
	[ ! -f "$PNIX_ROOT/update-marker.txt" ]
}

@test "update: --no-profiles leaves profiles alone" {
	advance_remote "$BATS_TEST_TMPDIR/profiles.git" "$BATS_TEST_TMPDIR/profileswork" cached_profiles/void/new.txt new
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	[ "$status" -eq 0 ]
	[ ! -f "$PNIX_PROFILES_ROOT/cached_profiles/void/new.txt" ]
}

@test "update: non-git cores is reported" {
	rm -rf "$PNIX_ROOT/.git"
	run "$PNIX_ROOT/bin/pnix-update.sh" --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"git"* ]]
}

@test "update: missing git is reported" {
	run env PNIX_GIT_BIN=/nonexistent "$PNIX_ROOT/bin/pnix-update.sh" --no-profiles
	[ "$status" -eq 1 ]
	[[ "$output" == *"git"* ]]
}

@test "update: both repositories disabled is an error" {
	run "$PNIX_ROOT/bin/pnix-update.sh" --no-cores --no-profiles
	[ "$status" -eq 1 ]
}

@test "update: install.sh includes the new command" {
	grep -q 'SCRIPTS=.*update' "$REAL_ROOT/install.sh"
}

@test "update: config documents the self-update keys" {
	grep -q 'PNIX_SELF_UPDATE_CHECK' "$PNIX_ROOT/.pnix.config" 2>/dev/null ||
		grep -q 'PNIX_SELF_UPDATE_CHECK' "$REAL_ROOT/.pnix.config"
}

@test "update: every frontend calls the autocheck hook" {
	local missing
	missing="$(grep -L 'pnix_self_update_autocheck' "$REAL_ROOT"/bin/pnix-*.sh |
		grep -v 'pnix-update.sh' | grep -v 'pnix-add-profile.sh' || true)"
	[ -z "$missing" ]
}

@test "update: autocheck is disabled by config" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=0
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[ ! -e "$XDG_CACHE_HOME/pnix/update-check" ]
}

@test "update: autocheck notices a behind repository" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[[ "$output" == *"Updates available"* ]]
	[ -f "$XDG_CACHE_HOME/pnix/update-check" ]
}

@test "update: autocheck is throttled" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	mkdir -p "$XDG_CACHE_HOME/pnix"
	date +%s >"$XDG_CACHE_HOME/pnix/update-check"
	advance_remote "$BATS_TEST_TMPDIR/cores.git" "$BATS_TEST_TMPDIR/corework" update-marker.txt new
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[[ "$output" != *"Updates available"* ]]
}

@test "update: autocheck fetch never prompts for credentials" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	unset GIT_TERMINAL_PROMPT GIT_ASKPASS GIT_SSH_COMMAND
	write_git_mock
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'prompt=0'
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'askpass= '
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'stdin=/dev/null'
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'ssh=ssh -o BatchMode=yes'
}

@test "update: autocheck keeps a custom GIT_SSH_COMMAND" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	export GIT_SSH_COMMAND="ssh -i custom"
	unset GIT_TERMINAL_PROMPT GIT_ASKPASS
	write_git_mock
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'ssh=ssh -i custom'
	! grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'BatchMode'
}

@test "update: autocheck survives a failed fetch" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	export GIT_FETCH_STATUS=1
	write_git_mock
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[[ "$output" != *"Username for"* ]]
	[ -f "$XDG_CACHE_HOME/pnix/update-check" ]
}

@test "update: a failed fetch still throttles the next run" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=1
	export PNIX_SELF_UPDATE_PROMPT=0
	export PNIX_NO_PROMPT=1
	export GIT_FETCH_STATUS=1
	write_git_mock
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	: >"$GIT_LOG"
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[ ! -s "$GIT_LOG" ]
}

@test "update: disabled autocheck makes no git call" {
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=0
	write_git_mock
	run bash -c '. "$PNIX_ROOT/utils/common.sh"; . "$PNIX_ROOT/utils/update.sh"; pnix_self_update_autocheck'
	[ "$status" -eq 0 ]
	[ ! -s "$GIT_LOG" ]
}

@test "update: pnix-update keeps interactive credential prompts" {
	export GIT_FETCH_STATUS=0
	unset GIT_TERMINAL_PROMPT GIT_ASKPASS GIT_SSH_COMMAND
	write_git_mock
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-profiles
	grep 'argv=-C .* fetch ' "$GIT_LOG" | grep -q 'prompt=<unset>'
}

@test "update: user guide documents the non-interactive autocheck" {
	grep -q 'never prompts for git credentials' \
		"$REAL_ROOT/docs/user-guide.en.md"
}

@test "update: vietnamese guide documents the non-interactive autocheck" {
	grep -q 'không bao giờ hỏi credential' \
		"$REAL_ROOT/docs/user-guide.vi.md"
}

@test "update: --no-sync suppresses the sync hint" {
	advance_remote "$BATS_TEST_TMPDIR/profiles.git" "$BATS_TEST_TMPDIR/profileswork" cached_profiles/void/new.txt new
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office"
	printf 'NAME="office"\nVERSION="1"\nDESC="d"\nDEPS=""\nTAGS="pnix"\n' \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores --no-sync
	[ "$status" -eq 0 ]
	[[ "$output" != *"pnix-profile-sync"* ]]
}

@test "update: suggests sync after a profile update with local profiles" {
	advance_remote "$BATS_TEST_TMPDIR/profiles.git" "$BATS_TEST_TMPDIR/profileswork" cached_profiles/void/new.txt new
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office"
	printf 'NAME="office"\nVERSION="1"\nDESC="d"\nDEPS=""\nTAGS="pnix"\n' \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf"
	run "$PNIX_ROOT/bin/pnix-update.sh" -y --no-cores
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-profile-sync"* ]]
}
