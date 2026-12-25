#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 219: pnix-view read-only CLI and pnix-list sub-menu integration.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/upstream"
	export PNIX_LOCAL_PROFILES_ROOT="$BATS_TEST_TMPDIR/local"
	mkdir -p "$PNIX_PROFILES_ROOT/cached_profiles/void/alpha" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/beta"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/alpha/alpha.conf" <<'EOF'
NAME="alpha"
VERSION="1.0_1"
DESC="Upstream alpha"
DEPS="tmux"
TAGS="term"
EOF
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/alpha/alpha-hooks.sh" <<'EOF'
post_install() { echo "alpha hook"; }
EOF
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/beta/beta.conf" <<'EOF'
NAME="beta"
VERSION="1.0_1"
DESC="Upstream beta no hooks"
DEPS="git"
TAGS="vcs"
EOF
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	export PNIX_NO_PROMPT=1
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "view: zero side-effect on upstream profile and shows [REPO] + conf + hooks" {
	run "$PNIX_ROOT/bin/pnix-view.sh" alpha
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_LOCAL_PROFILES_ROOT" ]
	[[ "$output" == *"[REPO] alpha"* ]]
	[[ "$output" == *"=== alpha.conf ==="* ]]
	[[ "$output" == *"Upstream alpha"* ]]
	[[ "$output" == *"=== alpha-hooks.sh ==="* ]]
	[[ "$output" == *"alpha hook"* ]]
}

@test "view: distinguishes [LOCAL] override over [REPO]" {
	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha"
	cat >"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/alpha/alpha.conf" <<'EOF'
NAME="alpha"
VERSION="2.0_1"
DESC="Local override alpha"
DEPS="tmux"
TAGS="term"
EOF
	run "$PNIX_ROOT/bin/pnix-view.sh" alpha
	[ "$status" -eq 0 ]
	[[ "$output" == *"[LOCAL] alpha"* ]]
	[[ "$output" == *"Local override alpha"* ]]
	[[ "$output" != *"Upstream alpha"* ]]
}

@test "view: profile without hooks omits hooks separator cleanly" {
	run "$PNIX_ROOT/bin/pnix-view.sh" beta
	[ "$status" -eq 0 ]
	[[ "$output" == *"[REPO] beta"* ]]
	[[ "$output" == *"=== beta.conf ==="* ]]
	[[ "$output" != *"-hooks.sh"* ]]
}

@test "view: non-TTY pipe emits raw stdout without ANSI escape codes" {
	local out
	out="$("$PNIX_ROOT/bin/pnix-view.sh" alpha | cat)"
	[[ "$out" == *"[REPO] alpha"* ]]
	! printf '%s' "$out" | grep -q $'\x1b\['
}

@test "view: non-TTY without argument keeps stdout empty, prints list to stderr, exits non-zero" {
	local stdout_file="$BATS_TEST_TMPDIR/out"
	local stderr_file="$BATS_TEST_TMPDIR/err"
	local rc=0
	"$PNIX_ROOT/bin/pnix-view.sh" >"$stdout_file" 2>"$stderr_file" || rc=$?
	[ "$rc" -ne 0 ]
	[ ! -s "$stdout_file" ]
	grep -q 'alpha' "$stderr_file"
	grep -q 'beta' "$stderr_file"
}

@test "view: missing profile or multiple arguments exits non-zero with error on stderr" {
	run "$PNIX_ROOT/bin/pnix-view.sh" does-not-exist
	[ "$status" -ne 0 ]
	[[ "$output" == *"Profile not found"* ]]

	run "$PNIX_ROOT/bin/pnix-view.sh" alpha beta
	[ "$status" -ne 0 ]
	[[ "$output" == *"Only one profile"* ]]
}

@test "view: TTY with arg opens gum pager and falls back to less" {
	local gum_log="$BATS_TEST_TMPDIR/gum.log"
	local gum_stub="$BATS_TEST_TMPDIR/gum"
	cat >"$gum_stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$gum_log"
cat >>"$gum_log"
EOF
	chmod +x "$gum_stub"

	PNIX_VIEW_FORCE_TTY=1 PNIX_GUM_BIN="$gum_stub" run "$PNIX_ROOT/bin/pnix-view.sh" alpha
	[ "$status" -eq 0 ]
	grep -q 'pager --soft-wrap --show-line-numbers' "$gum_log"
	grep -q '\[REPO\] alpha' "$gum_log"

	local less_log="$BATS_TEST_TMPDIR/less.log"
	local less_stub="$BATS_TEST_TMPDIR/less"
	cat >"$less_stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$less_log"
cat >>"$less_log"
EOF
	chmod +x "$less_stub"

	PNIX_VIEW_FORCE_TTY=1 PNIX_UI=plain PNIX_LESS_BIN="$less_stub" run "$PNIX_ROOT/bin/pnix-view.sh" beta
	[ "$status" -eq 0 ]
	grep -q '\[REPO\] beta' "$less_log"
}

@test "view: TTY resolves vendored gum via pnix_ui_tool when gum is not in PATH" {
	local arch fake_root gum_log less_log less_stub
	arch="$(uname -m)"
	fake_root="$BATS_TEST_TMPDIR/fake-root"
	gum_log="$BATS_TEST_TMPDIR/vendor-gum.log"
	less_log="$BATS_TEST_TMPDIR/fallback-less.log"
	mkdir -p "$fake_root/bin" "$fake_root/vendor/gum/$arch"
	cp "$PNIX_ROOT/bin/pnix-view.sh" "$fake_root/bin/pnix-view.sh"
	chmod +x "$fake_root/bin/pnix-view.sh"
	ln -s "$PNIX_ROOT/utils" "$fake_root/utils"
	ln -s "$PNIX_ROOT/lang" "$fake_root/lang"

	cat >"$fake_root/vendor/gum/$arch/gum" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >"$gum_log"
cat >>"$gum_log"
EOF
	chmod +x "$fake_root/vendor/gum/$arch/gum"

	less_stub="$BATS_TEST_TMPDIR/less-trap"
	cat >"$less_stub" <<EOF
#!/usr/bin/env bash
printf 'LESS_CALLED\n' >"$less_log"
cat >>"$less_log"
EOF
	chmod +x "$less_stub"

	# Unset PNIX_GUM_BIN and keep gum off PATH; pnix-view must still use vendored gum, not less.
	env -u PNIX_GUM_BIN PNIX_VIEW_FORCE_TTY=1 PNIX_UI=auto PNIX_LESS_BIN="$less_stub" \
		PATH="/usr/bin:/bin" \
		"$fake_root/bin/pnix-view.sh" alpha
	[ -f "$gum_log" ]
	[ ! -f "$less_log" ]
	grep -q 'pager --soft-wrap --show-line-numbers' "$gum_log"
	grep -q '\[REPO\] alpha' "$gum_log"
}

@test "view: help works in EN and VI" {
	PNIX_LANG=en run "$PNIX_ROOT/bin/pnix-view.sh" -h
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-view"* ]]

	PNIX_LANG=vi run "$PNIX_ROOT/bin/pnix-view.sh" --help
	[ "$status" -eq 0 ]
	[[ "$output" == *"pnix-view"* ]]
}

@test "list integration: View is first item for single profile, loops back to sub-menu, and hides on multi-select" {
	export PNIX_ASSUME_TTY=1
	export PNIX_UI=fzf
	unset PNIX_NO_PROMPT
	local view_log="$BATS_TEST_TMPDIR/view.log"
	local view_stub="$BATS_TEST_TMPDIR/pnix-view-stub"
	printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\n' "$view_log" >"$view_stub"
	chmod +x "$view_stub"
	export PNIX_VIEW_BIN="$view_stub"

	local menu_log="$BATS_TEST_TMPDIR/menu.log"
	local fzf_queue="$BATS_TEST_TMPDIR/fzf.queue"
	local fzf_stub="$BATS_TEST_TMPDIR/fzf-stub"
	cat >"$fzf_stub" <<EOF
#!/usr/bin/env bash
mapfile -t in_lines
printf '===MENU===\n' >>"$menu_log"
printf '%s\n' "\${in_lines[@]}" >>"$menu_log"
choice="\$(head -n1 "$fzf_queue")"
tail -n +2 "$fzf_queue" >"${fzf_queue}.tmp"
mv "${fzf_queue}.tmp" "$fzf_queue"
printf '%s\n' "\$choice"
EOF
	chmod +x "$fzf_stub"
	export PNIX_FZF_BIN="$fzf_stub"

	# 1. Single profile selected: View is first -> opens pnix-view -> returns to sub-menu -> Cancel exits 0.
	printf 'profile:alpha\talpha\nView profile (read-only)\tRead\nCancel\tExit\n' >"$fzf_queue"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	grep -qx 'alpha' "$view_log"
	# Verify sub-menu was displayed TWICE (before View and after View returned).
	[ "$(grep -c '^View profile (read-only)' "$menu_log")" -eq 2 ]

	# 2. Multi-select (2 profiles): View must be hidden.
	: >"$menu_log"
	printf 'profile:alpha\talpha\nprofile:beta\tbeta\n' >"$BATS_TEST_TMPDIR/multi.pick"
	cat >"$fzf_stub" <<EOF
#!/usr/bin/env bash
mapfile -t in_lines
if [ ! -f "$BATS_TEST_TMPDIR/picked.once" ]; then
  touch "$BATS_TEST_TMPDIR/picked.once"
  cat "$BATS_TEST_TMPDIR/multi.pick"
  exit 0
fi
printf '%s\n' "\${in_lines[@]}" >"$menu_log"
printf 'Cancel\tExit\n'
EOF
	chmod +x "$fzf_stub"
	run "$PNIX_ROOT/bin/pnix-list.sh"
	[ "$status" -eq 0 ]
	! grep -q 'View profile (read-only)' "$menu_log"
}
