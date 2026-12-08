#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Vendored Noto Sans fonts: SHA-256 check, user/system install, and uninstall.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

setup() {
	pnix_test_setup
	export PNIX_LANG=en
	export PNIX_NO_SELF_UPDATE_CHECK=1
	cp "$REAL_ROOT/install.sh" "$REAL_ROOT/uninstall.sh" "$PNIX_ROOT/"
	cp "$REAL_ROOT/.pnix.config" "$PNIX_ROOT/" 2>/dev/null || true

	FAKE_HOME="$BATS_TEST_TMPDIR/home"
	FAKE_DESTDIR="$BATS_TEST_TMPDIR/dest"
	mkdir -p "$FAKE_HOME" "$FAKE_DESTDIR"
	export HOME="$FAKE_HOME"

	STUB="$BATS_TEST_TMPDIR/stub-bin"
	mkdir -p "$STUB"
	export FC_CACHE_LOG="$BATS_TEST_TMPDIR/fc-cache.log"
	cat >"$STUB/fc-cache" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${FC_CACHE_LOG:?}"
exit 0
EOF
	chmod +x "$STUB/fc-cache"
	export PNIX_FC_CACHE_BIN="$STUB/fc-cache"

	# Create small synthetic fonts with matching SHA256SUMS in the sandbox repo
	rm -rf "$PNIX_ROOT/vendor/fonts"
	mkdir -p "$PNIX_ROOT/vendor/fonts"
	printf 'FAKE-TTF-MONO\n' >"$PNIX_ROOT/vendor/fonts/NotoSansMono-Regular.ttf"
	printf 'FAKE-OTF-CJK\n' >"$PNIX_ROOT/vendor/fonts/NotoSansCJKsc-Regular.otf"
	{
		if [ -f "$PNIX_ROOT/vendor/SHA256SUMS" ]; then
			grep -v 'vendor/fonts/' "$PNIX_ROOT/vendor/SHA256SUMS" || true
		fi
		printf '%s  vendor/fonts/NotoSansMono-Regular.ttf\n' \
			"$(sha256sum "$PNIX_ROOT/vendor/fonts/NotoSansMono-Regular.ttf" | awk '{print $1}')"
		printf '%s  vendor/fonts/NotoSansCJKsc-Regular.otf\n' \
			"$(sha256sum "$PNIX_ROOT/vendor/fonts/NotoSansCJKsc-Regular.otf" | awk '{print $1}')"
	} >"$PNIX_ROOT/vendor/SHA256SUMS.new"
	mv "$PNIX_ROOT/vendor/SHA256SUMS.new" "$PNIX_ROOT/vendor/SHA256SUMS"
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "vendor-fonts: install-fonts.sh --user verifies SHA256, installs fonts, updates fc-cache" {
	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user
	[ "$status" -eq 0 ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansMono-Regular.ttf" ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansCJKsc-Regular.otf" ]
	grep -q -- "-f $FAKE_HOME/.local/share/fonts/pnix" "$FC_CACHE_LOG"
}

@test "vendor-fonts: install-fonts.sh rejects removed --system option" {
	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --system --prefix /usr/local
	[ "$status" -eq 2 ]
}

@test "vendor-fonts: install-fonts.sh aborts on SHA-256 mismatch without copying" {
	printf 'CORRUPTED\n' >"$PNIX_ROOT/vendor/fonts/NotoSansMono-Regular.ttf"
	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user
	[ "$status" -eq 1 ]
	[[ "$output" == *"SHA-256 mismatch"* ]]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]
}

@test "vendor-fonts: install.sh --user --install-fonts installs fonts without prompting" {
	run bash "$PNIX_ROOT/install.sh" --user --install-fonts --no-rc --no-configure
	[ "$status" -eq 0 ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansMono-Regular.ttf" ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansCJKsc-Regular.otf" ]
}

@test "vendor-fonts: install.sh --user --no-fonts skips font installation" {
	run bash "$PNIX_ROOT/install.sh" --user --no-fonts --no-rc --no-configure
	[ "$status" -eq 0 ]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]
}

@test "vendor-fonts: install.sh interactive prompt defaults to No and installs on y" {
	unset PNIX_NO_PROMPT
	run bash -c 'printf "\nn\n" | PNIX_ASSUME_TTY=1 bash "$1/install.sh" --copy --no-rc --no-configure' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]

	run bash -c 'printf "\ny\n" | PNIX_ASSUME_TTY=1 bash "$1/install.sh" --copy --no-rc --no-configure' _ "$PNIX_ROOT"
	[ "$status" -eq 0 ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansMono-Regular.ttf" ]
	[ -f "$FAKE_HOME/.local/share/fonts/pnix/NotoSansCJKsc-Regular.otf" ]
}

@test "vendor-fonts: install.sh non-interactive (-n) skips font installation safely" {
	run bash "$PNIX_ROOT/install.sh" --user -n --no-rc --no-configure
	[ "$status" -eq 0 ]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]
}

@test "vendor-fonts: uninstall.sh --user removes ~/.local/share/fonts/pnix and refreshes fc-cache" {
	bash "$PNIX_ROOT/install.sh" --user --install-fonts --no-rc --no-configure >/dev/null
	[ -d "$FAKE_HOME/.local/share/fonts/pnix" ]
	: >"$FC_CACHE_LOG"

	run bash "$PNIX_ROOT/uninstall.sh" --remove-fonts --no-rc
	[ "$status" -eq 0 ]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]
	grep -q -- "-f $FAKE_HOME/.local/share/fonts" "$FC_CACHE_LOG"
}

@test "vendor-fonts: install-fonts.sh honors XDG_DATA_HOME when --target-home matches HOME" {
	local xdg_data="$BATS_TEST_TMPDIR/xdg-data"
	export XDG_DATA_HOME="${xdg_data}/"

	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user --target-home "${FAKE_HOME}/"
	[ "$status" -eq 0 ]
	[ -f "${xdg_data}/fonts/pnix/NotoSansMono-Regular.ttf" ]
	[ -f "${xdg_data}/fonts/pnix/NotoSansCJKsc-Regular.otf" ]
	[ ! -d "$FAKE_HOME/.local/share/fonts/pnix" ]

	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user --target-home "$FAKE_HOME" --uninstall
	[ "$status" -eq 0 ]
	[ ! -d "${xdg_data}/fonts/pnix" ]
}

@test "vendor-fonts: install-fonts.sh falls back to target-home when --target-home differs from HOME" {
	local xdg_data="$BATS_TEST_TMPDIR/xdg-data"
	local other_home="$BATS_TEST_TMPDIR/other-home"
	mkdir -p "$other_home"
	export XDG_DATA_HOME="$xdg_data"

	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user --target-home "${other_home}/"
	[ "$status" -eq 0 ]
	[ -f "${other_home}/.local/share/fonts/pnix/NotoSansMono-Regular.ttf" ]
	[ -f "${other_home}/.local/share/fonts/pnix/NotoSansCJKsc-Regular.otf" ]
	[ ! -d "${xdg_data}/fonts/pnix" ]

	run bash "$PNIX_ROOT/scripts/install-fonts.sh" --user --target-home "$other_home" --uninstall
	[ "$status" -eq 0 ]
	[ ! -d "${other_home}/.local/share/fonts/pnix" ]
}

@test "vendor-fonts: real downloaded fonts match vendor/SHA256SUMS and vendor-lock.tsv" {
	local mono="$REAL_ROOT/vendor/fonts/NotoSansMono-Regular.ttf"
	local cjk="$REAL_ROOT/vendor/fonts/NotoSansCJKsc-Regular.otf"
	local jb="$REAL_ROOT/vendor/fonts/JetBrainsMonoNLNerdFontMono-Regular.ttf"
	[ -f "$mono" ]
	[ -f "$cjk" ]
	[ -f "$jb" ]

	local mono_sha cjk_sha jb_sha
	mono_sha="$(sha256sum "$mono" | awk '{print $1}')"
	cjk_sha="$(sha256sum "$cjk" | awk '{print $1}')"
	jb_sha="$(sha256sum "$jb" | awk '{print $1}')"

	grep -qx "${mono_sha}  vendor/fonts/NotoSansMono-Regular.ttf" "$REAL_ROOT/vendor/SHA256SUMS"
	grep -qx "${cjk_sha}  vendor/fonts/NotoSansCJKsc-Regular.otf" "$REAL_ROOT/vendor/SHA256SUMS"
	grep -qx "${jb_sha}  vendor/fonts/JetBrainsMonoNLNerdFontMono-Regular.ttf" "$REAL_ROOT/vendor/SHA256SUMS"
	grep -q "${mono_sha}" "$REAL_ROOT/../pnix-installer/vendor-lock.tsv"
	grep -q "${cjk_sha}" "$REAL_ROOT/../pnix-installer/vendor-lock.tsv"
	grep -q "${jb_sha}" "$REAL_ROOT/../pnix-installer/vendor-lock.tsv"
}
