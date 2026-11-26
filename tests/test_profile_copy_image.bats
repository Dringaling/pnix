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
	export HOME="$BATS_TEST_TMPDIR/home"
	mkdir -p "$HOME"
	export PNIX_UI=plain
	export PNIX_NO_PROMPT=1
	STUB="$BATS_TEST_TMPDIR/bin"
	mkdir -p "$STUB"
	make_stubs
	export PATH="$STUB:$PATH"
	export MOCK_MIME=image/png
	export MOCK_XCLIP_LOG="$BATS_TEST_TMPDIR/xclip.log"
	export MOCK_XCLIP_STDIN="$BATS_TEST_TMPDIR/xclip.stdin"
	export MOCK_WL_LOG="$BATS_TEST_TMPDIR/wl.log"
	export MOCK_WL_STDIN="$BATS_TEST_TMPDIR/wl.stdin"
	export MOCK_MAGICK_LOG="$BATS_TEST_TMPDIR/magick.log"
	export MOCK_NOTIFY_LOG="$BATS_TEST_TMPDIR/notify.log"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/file" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_MIME:-image/png}"
EOF
	cat >"$STUB/xclip" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_XCLIP_LOG:?}"
cat >>"${MOCK_XCLIP_STDIN:?}"
EOF
	cat >"$STUB/wl-copy" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_WL_LOG:?}"
cat >>"${MOCK_WL_STDIN:?}"
EOF
	cat >"$STUB/magick" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_MAGICK_LOG:?}"
printf 'PNG'
EOF
	cat >"$STUB/convert" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_MAGICK_LOG:?}"
printf 'PNG'
EOF
	cat >"$STUB/notify-send" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_NOTIFY_LOG:?}"
EOF
	chmod +x "$STUB"/*
}

load_profile() {
	local name="$1"
	cp -a "$PROFILES_ROOT/cached_profiles/void/$name" "$PNIX_ROOT/cached_profiles/void/$name"
	export PNIX_PROFILE_DIR="$PNIX_ROOT/cached_profiles/void/$name"
	export PNIX_CONF_FILE="$PNIX_PROFILE_DIR/$name.conf"
	# shellcheck source=/dev/null
	source "$PNIX_PROFILE_DIR/$name-hooks.sh"
}

helper_path() {
	printf '%s\n' "$PNIX_PROFILE_DIR/assets/pnix-copy-image-${PNIX_PROFILE_DIR##*/copy-image-}"
}

@test "copy-image: PNG is copied without conversion" {
	load_profile copy-image-thunar
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	run "$PNIX_PROFILE_DIR/assets/pnix-copy-image-thunar" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -eq 0 ]
	grep -q -- '-selection clipboard -t image/png' "$MOCK_XCLIP_LOG"
	[ "$(cat "$MOCK_XCLIP_STDIN")" = "PNGDATA" ]
	[ ! -e "$MOCK_MAGICK_LOG" ]
}

@test "copy-image: JPEG is converted to PNG" {
	load_profile copy-image-thunar
	export MOCK_MIME=image/jpeg
	printf 'JPEGDATA' >"$BATS_TEST_TMPDIR/pic.jpg"
	run "$PNIX_PROFILE_DIR/assets/pnix-copy-image-thunar" "$BATS_TEST_TMPDIR/pic.jpg"
	[ "$status" -eq 0 ]
	grep -q 'png:-' "$MOCK_MAGICK_LOG"
	[ "$(cat "$MOCK_XCLIP_STDIN")" = "PNG" ]
}

@test "copy-image: Wayland prefers wl-copy" {
	load_profile copy-image-thunar
	export WAYLAND_DISPLAY=wayland-0
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	run "$PNIX_PROFILE_DIR/assets/pnix-copy-image-thunar" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -eq 0 ]
	grep -q -- '--type image/png' "$MOCK_WL_LOG"
	[ ! -e "$MOCK_XCLIP_LOG" ]
	[ "$(cat "$MOCK_WL_STDIN")" = "PNGDATA" ]
}

@test "copy-image: rejects multiple files and non-images" {
	load_profile copy-image-thunar
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/a.png"
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/b.png"
	run "$PNIX_PROFILE_DIR/assets/pnix-copy-image-thunar" \
		"$BATS_TEST_TMPDIR/a.png" "$BATS_TEST_TMPDIR/b.png"
	[ "$status" -ne 0 ]
	export MOCK_MIME=text/plain
	run "$PNIX_PROFILE_DIR/assets/pnix-copy-image-thunar" "$BATS_TEST_TMPDIR/a.png"
	[ "$status" -ne 0 ]
	grep -q 'not an image' "$MOCK_NOTIFY_LOG"
}

@test "copy-image thunar: adds the action and preserves existing actions" {
	load_profile copy-image-thunar
	mkdir -p "$HOME/.config/Thunar"
	cat >"$HOME/.config/Thunar/uca.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<actions>
<action>
  <name>Existing action</name>
  <unique-id>existing</unique-id>
  <command>true</command>
</action>
</actions>
EOF
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image-thunar" ]
	grep -q '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml"
	grep -q '<image-files/>' "$HOME/.config/Thunar/uca.xml"
	grep -q 'Existing action' "$HOME/.config/Thunar/uca.xml"
	[ -f "$HOME/.config/Thunar/uca.xml.pnix-bak" ]
}

@test "copy-image thunar: install is idempotent" {
	load_profile copy-image-thunar
	run post_install
	[ "$status" -eq 0 ]
	run post_install
	[ "$status" -eq 0 ]
	[ "$(grep -c '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml")" -eq 1 ]
}

@test "copy-image thunar: remove keeps other actions" {
	load_profile copy-image-thunar
	mkdir -p "$HOME/.config/Thunar"
	cat >"$HOME/.config/Thunar/uca.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<actions>
<action>
  <name>Existing action</name>
  <unique-id>existing</unique-id>
  <command>true</command>
</action>
</actions>
EOF
	run post_install
	[ "$status" -eq 0 ]
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-copy-image-thunar" ]
	grep -q 'Existing action' "$HOME/.config/Thunar/uca.xml"
	! grep -q 'pnix-copy-image' "$HOME/.config/Thunar/uca.xml"
}

@test "copy-image nemo: install and remove" {
	load_profile copy-image-nemo
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image-nemo" ]
	grep -q 'MimeType=image/\*;' "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	grep -q 'Selection=s' "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-copy-image-nemo" ]
	[ ! -e "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action" ]
}

@test "copy-image dolphin: install and remove" {
	load_profile copy-image-dolphin
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image-dolphin" ]
	grep -q 'X-KDE-ServiceTypes=KonqPopupMenu/Plugin' \
		"$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	grep -q 'MimeType=image/\*;' "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-copy-image-dolphin" ]
	[ ! -e "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop" ]
}

@test "copy-image: pnix-install runs the hook" {
	cp -a "$PROFILES_ROOT/cached_profiles/void/copy-image-thunar" \
		"$PNIX_ROOT/cached_profiles/void/copy-image-thunar"
	run "$PNIX_ROOT/bin/pnix-install.sh" copy-image-thunar
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image-thunar" ]
	grep -q '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml"
}
