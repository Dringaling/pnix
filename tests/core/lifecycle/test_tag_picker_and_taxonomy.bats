#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 218: taxonomy lint, 3-state --tags contract, fzf tag picker, and pnix-edit --tags/--no-tags.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/tag-picker.sh
	source "$PNIX_ROOT/utils/tag-picker.sh"
	export PNIX_LANG=en
	export PNIX_DISTRO=void
	export PNIX_NO_PROMPT=1
	export PNIX_TAXONOMY="$BATS_TEST_TMPDIR/taxonomy.toml"
	cat >"$PNIX_TAXONOMY" <<'EOF'
[tags]
browser = "Web browsers"
cli = "Command-line utilities"
db = "Databases"
dev = "Development tools"
gui = "GUI apps"
net = "Networking"
sys = "System utilities"
term = "Terminal emulators"
web = "Web tools"
EOF
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "taxonomy lint: catalog-taxonomy-check suggests closest tag on typo and checks community.tsv" {
	local tmp_prof="$BATS_TEST_TMPDIR/profiles"
	mkdir -p "$tmp_prof/catalog/void"
	cp "$PNIX_TAXONOMY" "$tmp_prof/catalog/taxonomy.toml"
	printf 'name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc\nfoo\td77void\tDemo\t\tbrowzer\t\t\n' \
		>"$tmp_prof/catalog/void/void-community.tsv"
	PNIX_PROFILES_ROOT="$tmp_prof" run "$PNIX_ROOT/scripts/catalog-taxonomy-check.sh" --distro void
	[ "$status" -ne 0 ]
	[[ "$output" == *"browzer"* ]]
	[[ "$output" == *"did you mean: browser?"* ]]
}

@test "taxonomy lint: rejects profile with 7 tags (>6)" {
	local tmp_prof="$BATS_TEST_TMPDIR/profiles"
	mkdir -p "$tmp_prof/catalog/void"
	cp "$PNIX_TAXONOMY" "$tmp_prof/catalog/taxonomy.toml"
	printf 'name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\np1\tD\t\t1.0\tdev,cli,gui,net,sys,web,db\tcached_profiles/void/p1/p1.conf\t\n' \
		>"$tmp_prof/catalog/void/void-profiles.tsv"
	PNIX_PROFILES_ROOT="$tmp_prof" run "$PNIX_ROOT/scripts/catalog-taxonomy-check.sh" --distro void
	[ "$status" -ne 0 ]
	[[ "$output" == *"2-6 tags"* ]]
}

@test "create-profile --tags contract: empty string fails fast even on TTY without opening fzf" {
	local fzf_log="$BATS_TEST_TMPDIR/fzf.called"
	local stub="$BATS_TEST_TMPDIR/fzf"
	cat >"$stub" <<EOF
#!/usr/bin/env bash
touch "$fzf_log"
printf 'cli\tCLI\n'
EOF
	chmod +x "$stub"
	export PNIX_FZF_BIN="$stub"
	export PNIX_ASSUME_TTY=1
	export PNIX_UI=fzf
	unset PNIX_NO_PROMPT

	run "$PNIX_ROOT/bin/pnix-create-profile.sh" --no-install --tags "" myprof pkg1
	[ "$status" -ne 0 ]
	[ ! -f "$fzf_log" ]
}

@test "tag-picker: passes --multi=6, orders valid tags first with load bind, warns on invalid tags" {
	local args_log="$BATS_TEST_TMPDIR/fzf.args"
	local in_log="$BATS_TEST_TMPDIR/fzf.in"
	local stub="$BATS_TEST_TMPDIR/fzf"
	cat >"$stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$args_log"
cat >"$in_log"
printf 'dev\tDev\ncli\tCLI\n'
EOF
	chmod +x "$stub"
	export PNIX_FZF_BIN="$stub"

	run pnix_pick_tags --current "dev,cli,bogus-old" --layout reverse
	[ "$status" -eq 0 ]
	[ "$output" = "dev,cli" ]
	grep -qx -- '--multi=6' "$args_log"
	grep -q -- 'load:toggle+down+toggle+down' "$args_log"
	grep -q 'FZF_SELECT_COUNT' "$args_log"
	[ "$(head -n1 "$in_log" | cut -f1)" = "dev" ]
	[ "$(sed -n '2p' "$in_log" | cut -f1)" = "cli" ]
}

@test "tag-picker: empty current tags omits load bind" {
	local args_log="$BATS_TEST_TMPDIR/fzf.args"
	local stub="$BATS_TEST_TMPDIR/fzf"
	cat >"$stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >"$args_log"
cat >/dev/null
printf 'cli\tCLI\n'
EOF
	chmod +x "$stub"
	export PNIX_FZF_BIN="$stub"

	run pnix_pick_tags --current ""
	[ "$status" -eq 0 ]
	! grep -q -- 'load:' "$args_log"
}

@test "pnix-edit: cancelling fzf tag picker creates zero local override; --tags updates only tags; --no-tags skips fzf" {
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/upstream"
	export PNIX_LOCAL_PROFILES_ROOT="$BATS_TEST_TMPDIR/local"
	mkdir -p "$PNIX_PROFILES_ROOT/cached_profiles/void/upprof"
	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/upprof/upprof.conf" <<'EOF'
NAME="upprof"
VERSION="1.0_1"
DESC="Upstream"
DEPS="tmux"
TAGS="term"
EOF

	local fzf_cancel="$BATS_TEST_TMPDIR/fzf-cancel"
	printf '#!/usr/bin/env bash\nexit 130\n' >"$fzf_cancel"
	chmod +x "$fzf_cancel"

	local ed_log="$BATS_TEST_TMPDIR/editor.called"
	local ed_stub="$BATS_TEST_TMPDIR/editor"
	printf '#!/usr/bin/env bash\ntouch "%s"\n' "$ed_log" >"$ed_stub"
	chmod +x "$ed_stub"

	export PNIX_EDITOR="$ed_stub"
	export PNIX_EDIT_HELP=0
	export PNIX_EDIT_HOOKS=0
	export PNIX_ASSUME_TTY=1
	export PNIX_UI=fzf
	unset PNIX_NO_PROMPT

	# 1. Cancel at fzf -> zero local override, editor not called.
	PNIX_FZF_BIN="$fzf_cancel" run "$PNIX_ROOT/bin/pnix-edit.sh" --no-install upprof
	[ "$status" -eq 0 ]
	[ ! -e "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/upprof" ]
	[ ! -f "$ed_log" ]

	# 2. --tags updates TAGS without invoking editor.
	local fzf_ok="$BATS_TEST_TMPDIR/fzf-ok"
	printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "term\\tT\\ncli\\tC\\n"\n' >"$fzf_ok"
	chmod +x "$fzf_ok"
	PNIX_FZF_BIN="$fzf_ok" run "$PNIX_ROOT/bin/pnix-edit.sh" --tags --no-install upprof
	[ "$status" -eq 0 ]
	[ ! -f "$ed_log" ]
	grep -qx 'TAGS="term cli"' "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/upprof/upprof.conf"

	# 3. --no-tags skips fzf and opens editor directly.
	PNIX_FZF_BIN="$fzf_cancel" run "$PNIX_ROOT/bin/pnix-edit.sh" --no-tags --no-install upprof
	[ "$status" -eq 0 ]
	[ -f "$ed_log" ]
}
