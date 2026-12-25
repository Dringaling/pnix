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
	export DISPLAY=:0
	export MOCK_PYTHON_LOG="$BATS_TEST_TMPDIR/python.log"
	export MOCK_PYTHON_STDIN="$BATS_TEST_TMPDIR/python.stdin"
	export MOCK_PYTHON_ENV="$BATS_TEST_TMPDIR/python.env"
	export MOCK_NOTIFY_LOG="$BATS_TEST_TMPDIR/notify.log"
	# shellcheck source=../utils/common.sh
	source "$PNIX_ROOT/utils/common.sh"
	# shellcheck source=../utils/hook.sh
	source "$PNIX_ROOT/utils/hook.sh"
}

teardown() {
	pnix_test_assert_clean_repo
}

make_stubs() {
	cat >"$STUB/python3" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${MOCK_PYTHON_LOG:?}"
printf 'keep=%s\n' "${PNIX_COPY_IMAGE_KEEP_MS:-}" >>"${MOCK_PYTHON_ENV:?}"
cat >>"${MOCK_PYTHON_STDIN:?}"
exit "${MOCK_PYTHON_EXIT:-0}"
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
	printf '%s\n' "$PNIX_PROFILE_DIR/assets/pnix-copy-image"
}

@test "copy-image: passes the image to the GTK helper" {
	load_profile copy-image-to-clipboard
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	run "$(helper_path)" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -eq 0 ]
	grep -qF -- "$BATS_TEST_TMPDIR/pic.png" "$MOCK_PYTHON_LOG"
	grep -q 'Gtk.Clipboard' "$MOCK_PYTHON_STDIN"
	grep -q 'set_image' "$MOCK_PYTHON_STDIN"
	[ ! -e "$MOCK_NOTIFY_LOG" ]
}

@test "copy-image: reports a failed GTK copy" {
	load_profile copy-image-to-clipboard
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	export MOCK_PYTHON_EXIT=1
	run "$(helper_path)" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -ne 0 ]
	[[ "$output" == *"could not copy"* ]]
	grep -q 'Copy image' "$MOCK_NOTIFY_LOG"
}

@test "copy-image: forwards the keep-alive timeout" {
	load_profile copy-image-to-clipboard
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	export PNIX_COPY_IMAGE_KEEP_MS=150
	run "$(helper_path)" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -eq 0 ]
	grep -q '^keep=150$' "$MOCK_PYTHON_ENV"
}

@test "copy-image: rejects multiple files and missing paths" {
	load_profile copy-image-to-clipboard
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/a.png"
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/b.png"
	run "$(helper_path)" "$BATS_TEST_TMPDIR/a.png" "$BATS_TEST_TMPDIR/b.png"
	[ "$status" -ne 0 ]
	run "$(helper_path)" "$BATS_TEST_TMPDIR/missing.png"
	[ "$status" -ne 0 ]
	[ ! -e "$MOCK_PYTHON_LOG" ]
}

@test "copy-image: fails without a graphical session" {
	load_profile copy-image-to-clipboard
	printf 'PNGDATA' >"$BATS_TEST_TMPDIR/pic.png"
	unset DISPLAY WAYLAND_DISPLAY
	run "$(helper_path)" "$BATS_TEST_TMPDIR/pic.png"
	[ "$status" -ne 0 ]
	[[ "$output" == *"no graphical session"* ]]
	[ ! -e "$MOCK_PYTHON_LOG" ]
}

@test "copy-image: installs only the detected manager" {
	load_profile copy-image-to-clipboard
	export PNIX_COPY_IMAGE_MANAGERS=thunar
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image" ]
	grep -q '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml"
	grep -q '<image-files/>' "$HOME/.config/Thunar/uca.xml"
	[ ! -e "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action" ]
	[ ! -e "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop" ]
	[[ "$output" == *"thunar"* ]]
}

@test "copy-image: installs Nemo and Dolphin actions" {
	load_profile copy-image-to-clipboard
	export PNIX_COPY_IMAGE_MANAGERS="nemo dolphin"
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image" ]
	grep -q 'MimeType=image/\*;' "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	grep -q 'Selection=s' "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	grep -q 'X-KDE-ServiceTypes=KonqPopupMenu/Plugin' \
		"$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	grep -q 'Exec=".*/pnix-copy-image" %f' \
		"$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	grep -q 'Exec=".*/pnix-copy-image" %f' \
		"$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	[ ! -e "$HOME/.config/Thunar/uca.xml" ]
}

@test "copy-image: replaces an action that points to the previous helper" {
	load_profile copy-image-to-clipboard
	mkdir -p "$HOME/.config/Thunar"
	cat >"$HOME/.config/Thunar/uca.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<actions>
<action>
  <name>Existing action</name>
  <unique-id>existing</unique-id>
  <command>true</command>
</action>
<action>
  <name>Copy image to clipboard</name>
  <unique-id>pnix-copy-image</unique-id>
  <command>"/home/user/.local/bin/pnix-copy-image-thunar" %f</command>
</action>
</actions>
EOF
	export PNIX_COPY_IMAGE_MANAGERS=thunar
	run post_install
	[ "$status" -eq 0 ]
	grep -q "<command>\"$HOME/.local/bin/pnix-copy-image\" %f</command>" \
		"$HOME/.config/Thunar/uca.xml"
	! grep -q 'pnix-copy-image-thunar' "$HOME/.config/Thunar/uca.xml"
	grep -q 'Existing action' "$HOME/.config/Thunar/uca.xml"
	[ "$(grep -c '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml")" -eq 1 ]
}

@test "copy-image: overwrites stale Nemo and Dolphin actions" {
	load_profile copy-image-to-clipboard
	mkdir -p "$HOME/.local/share/nemo/actions" "$HOME/.local/share/kio/servicemenus"
	printf 'Exec="/home/user/.local/bin/pnix-copy-image-nemo" %%f\n' \
		>"$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	printf 'Exec="/home/user/.local/bin/pnix-copy-image-dolphin" %%f\n' \
		>"$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	export PNIX_COPY_IMAGE_MANAGERS="nemo dolphin"
	run post_install
	[ "$status" -eq 0 ]
	grep -q "Exec=\"$HOME/.local/bin/pnix-copy-image\" %f" \
		"$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	grep -q "Exec=\"$HOME/.local/bin/pnix-copy-image\" %f" \
		"$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
	! grep -q 'pnix-copy-image-nemo' "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action"
	! grep -q 'pnix-copy-image-dolphin' "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop"
}

@test "copy-image: installs all three actions" {
	load_profile copy-image-to-clipboard
	export PNIX_COPY_IMAGE_MANAGERS="thunar nemo dolphin"
	run post_install
	[ "$status" -eq 0 ]
	grep -q '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml"
	[ -f "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action" ]
	[ -f "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop" ]
}

@test "copy-image: warns when no manager is detected" {
	load_profile copy-image-to-clipboard
	export PNIX_COPY_IMAGE_MANAGERS=none
	run post_install
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image" ]
	[ ! -e "$HOME/.config/Thunar/uca.xml" ]
	[ ! -e "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action" ]
	[ ! -e "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop" ]
	[[ "$output" == *"No supported file manager"* ]]
}

@test "copy-image: install is idempotent" {
	load_profile copy-image-to-clipboard
	export PNIX_COPY_IMAGE_MANAGERS="thunar nemo dolphin"
	run post_install
	[ "$status" -eq 0 ]
	run post_install
	[ "$status" -eq 0 ]
	[ "$(grep -c '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml")" -eq 1 ]
}

@test "copy-image: remove keeps other Thunar actions" {
	load_profile copy-image-to-clipboard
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
	export PNIX_COPY_IMAGE_MANAGERS="thunar nemo dolphin"
	run post_install
	[ "$status" -eq 0 ]
	run post_remove
	[ "$status" -eq 0 ]
	[ ! -e "$HOME/.local/bin/pnix-copy-image" ]
	[ ! -e "$HOME/.local/share/nemo/actions/pnix-copy-image.nemo_action" ]
	[ ! -e "$HOME/.local/share/kio/servicemenus/pnix-copy-image.desktop" ]
	grep -q 'Existing action' "$HOME/.config/Thunar/uca.xml"
	! grep -q 'pnix-copy-image' "$HOME/.config/Thunar/uca.xml"
}

@test "copy-image: profile declares GTK dependencies and owned paths" {
	local conf="$PROFILES_ROOT/cached_profiles/void/copy-image-to-clipboard/copy-image-to-clipboard.conf"
	for package in libnotify python3 python3-gobject gtk+3 gdk-pixbuf webp-pixbuf-loader; do
		grep -q "^  $package$" "$conf"
	done
	! grep -q 'ImageMagick' "$conf"
	! grep -q 'xclip' "$conf"
	! grep -q 'wl-clipboard' "$conf"
	grep -Eq '(~|\$HOME)/\.local/bin/pnix-copy-image$' "$conf"
	grep -q 'nemo/actions/pnix-copy-image.nemo_action$' "$conf"
	grep -q 'servicemenus/pnix-copy-image.desktop$' "$conf"
	! grep -q 'uca.xml' "$conf"
}

@test "copy-image: pnix-install runs the hook" {
	cp -a "$PROFILES_ROOT/cached_profiles/void/copy-image-to-clipboard" \
		"$PNIX_ROOT/cached_profiles/void/copy-image-to-clipboard"
	export PNIX_COPY_IMAGE_MANAGERS=thunar
	run "$PNIX_ROOT/bin/pnix-install.sh" copy-image-to-clipboard
	[ "$status" -eq 0 ]
	[ -x "$HOME/.local/bin/pnix-copy-image" ]
	grep -q '<unique-id>pnix-copy-image</unique-id>' "$HOME/.config/Thunar/uca.xml"
}
