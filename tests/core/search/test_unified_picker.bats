#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Unified fzf live-reload picker & frontend query integration tests.

load ../../helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_DISTRO=void
	export PNIX_BACKEND=xbps
	export PNIX_UI=auto
	export PNIX_NO_PROMPT=0
	export PNIX_ASSUME_TTY=1

	mkdir -p \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing" \
		"$PNIX_PROFILES_ROOT/cached_profiles/void/my-browser" \
		"$PNIX_PROFILES_ROOT/catalog" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void"

	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing/vn-typing.conf" <<'EOF'
NAME="vn-typing"
VERSION="1.0"
DESC="Vietnamese input method"
TAGS="vietnamese, input"
DEPS="fcitx5-unikey"
EOF

	cat >"$PNIX_PROFILES_ROOT/cached_profiles/void/my-browser/my-browser.conf" <<'EOF'
NAME="my-browser"
VERSION="2.0"
DESC="Fast privacy web browser"
TAGS="browser, web"
DEPS="brave"
EOF

	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/vn-typing" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/vn-typing"
	ln -s "$PNIX_PROFILES_ROOT/cached_profiles/void/my-browser" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void/my-browser"

	cat >"$PNIX_PROFILES_ROOT/catalog/keyword-map.tsv" <<'EOF'
# lang	term	en_keywords	note
vi	gõ tiếng việt	vietnamese	-
vi	trình duyệt	browser	-
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-catalog.tsv" <<'EOF'
# keywords	package	desc	tags	profiles	note
gõ tiếng việt,unikey	fcitx5-unikey	Bộ gõ Unikey	input,vietnamese	vn-typing	-
trình duyệt	brave-bin	Trình duyệt Brave	browser,web	my-browser	-
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-community-catalog.tsv" <<'EOF'
pkg	repo_id	repo_url	desc	long_desc	tags
librewolf	librewolf	https://example.org/librewolf	Privacy browser	-	browser,librewolf
EOF

	cat >"$PNIX_PROFILES_ROOT/catalog/void-community-repos.tsv" <<'EOF'
repo_id	repo_url	arch	pkg_count	note
librewolf	https://example.org/librewolf	x86_64	1	-
EOF
}

teardown() {
	pnix_test_purge_leftovers
}

_make_mock_fzf() {
	local args_log="$1"
	local mock_bin="$BATS_TEST_TMPDIR/mock-fzf"
	cat >"$mock_bin" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" > "$args_log"
# Read stdin, skip header line (line 1), pick first data row (line 2).
sed -n '2p'
EOF
	chmod +x "$mock_bin"
	printf '%s\n' "$mock_bin"
}

@test "profile-picker uses unified fzf live-reload flags and extracts payload from column 1" {
	local args_log="$BATS_TEST_TMPDIR/fzf-args.log"
	export PNIX_FZF_BIN
	PNIX_FZF_BIN="$(_make_mock_fzf "$args_log")"
	export PNIX_UI=fzf

	run bash -c '
    . "$PNIX_ROOT/utils/bootstrap.sh"
    pnix_bootstrap_frontend
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_pick_profiles --source available --single --prompt "Pick"
  '
	[ "$status" -eq 0 ]
	# Must return clean profile name (extracted from column 1 payload), no brackets or tabs.
	[[ "$output" == "my-browser" || "$output" == "vn-typing" ]]

	# Verify fzf received unified live-reload flags.
	grep -Fxq -- "--disabled" "$args_log"
	grep -Fxq -- "--delimiter" "$args_log"
	grep -Fxq -- "--with-nth" "$args_log"
	grep -Fxq -- "2.." "$args_log"
	grep -Fxq -- "--header-lines" "$args_log"
	grep -Fxq -- "1" "$args_log"
	grep -q -- "change:reload" "$args_log"
}

@test "Vietnamese keyword and tag queries return target profile consistently across list, search, and query" {
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1

	run "$PNIX_ROOT/bin/pnix-search.sh" --plain "gõ tiếng việt"
	[ "$status" -eq 0 ]
	[[ "$output" == *"vn-typing"* ]]

	run "$PNIX_ROOT/bin/pnix-list.sh" --plain "gõ tiếng việt"
	[ "$status" -eq 0 ]
	[[ "$output" == *"vn-typing"* ]]

	run "$PNIX_ROOT/libexec/pnix-core" query --distro void --scope profiles --source enabled --query "gõ tiếng việt" --format fzf
	[ "$status" -eq 0 ]
	[[ "$output" == *"profile:vn-typing"* ]]
}

@test "candidates-file restricts picker to listed profiles while still matching tags and desc" {
	local cand_file="$BATS_TEST_TMPDIR/candidates.txt"
	printf 'vn-typing\n' >"$cand_file"

	local args_log="$BATS_TEST_TMPDIR/fzf-cand-args.log"
	export PNIX_FZF_BIN
	PNIX_FZF_BIN="$(_make_mock_fzf "$args_log")"
	export PNIX_UI=fzf

	run bash -c '
    . "$PNIX_ROOT/utils/bootstrap.sh"
    pnix_bootstrap_frontend
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_pick_profiles --candidates-file "'"$cand_file"'" --query "vietnamese" --single
  '
	[ "$status" -eq 0 ]
	[ "$output" = "vn-typing" ]
	grep -q -- "--candidates-file" "$args_log"
}

@test "fzf live-reload width calculation subtracts preview pane and borders from COLUMNS" {
	local args_log="$BATS_TEST_TMPDIR/fzf-width-args.log"
	export PNIX_FZF_BIN
	PNIX_FZF_BIN="$(_make_mock_fzf "$args_log")"
	export PNIX_UI=fzf
	export COLUMNS=120

	run bash -c '
    . "$PNIX_ROOT/utils/bootstrap.sh"
    pnix_bootstrap_frontend
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_pick_profiles --source available --single
  '
	[ "$status" -eq 0 ]
	# Extract --width <N> from the reload command logged in fzf args.
	local width
	width="$(grep -oE -- '--width [0-9]+' "$args_log" | head -n 1 | awk '{print $2}')"
	[ -n "$width" ]
	# With 60% right preview on 120 cols, list pane is <= 48 cols (minus border/pointer).
	[ "$width" -lt 80 ]
	[ "$width" -ge 20 ]
}

@test "profile-picker returns exit code 1 cleanly when non-interactive or PNIX_NO_PROMPT=1" {
	export PNIX_NO_PROMPT=1
	export PNIX_ASSUME_TTY=0

	run bash -c '
    . "$PNIX_ROOT/utils/bootstrap.sh"
    pnix_bootstrap_frontend
    . "$PNIX_ROOT/utils/profile-picker.sh"
    pnix_pick_profiles --source available --single
  '
	[ "$status" -eq 1 ]
}
