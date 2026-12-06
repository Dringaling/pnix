#!/usr/bin/env bats
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Module 120 tests: 6 bug fixes + 5-step interactive wizard for pnix-contribute.

load helper

setup_file() {
	pnix_test_purge_leftovers
	pnix_test_snapshot_repo
}

make_conf() {
	local path="$1" name="$2" desc="${3:-test profile}"
	mkdir -p "$(dirname "$path")"
	cat >"$path" <<EOF
NAME="${name}"
VERSION="1.0"
DESC="${desc}"
DEPS="libreoffice"
TAGS="pnix"
EOF
}

setup() {
	pnix_test_setup
	export PNIX_PROFILES_ROOT="$BATS_TEST_TMPDIR/profiles"
	export PNIX_LOCAL_PROFILES_ROOT="$PNIX_PROFILES_ROOT/local"
	export XDG_CACHE_HOME="$BATS_TEST_TMPDIR/cache"
	export PNIX_SELF_UPDATE_CHECK=0
	export PNIX_LANG=en

	mkdir -p "$BATS_TEST_TMPDIR/seed/cached_profiles/void/office"
	make_conf "$BATS_TEST_TMPDIR/seed/cached_profiles/void/office/office.conf" office "upstream office"
	git init -q -b main "$BATS_TEST_TMPDIR/seed"
	git -C "$BATS_TEST_TMPDIR/seed" config user.name Test
	git -C "$BATS_TEST_TMPDIR/seed" config user.email test@example.com
	git -C "$BATS_TEST_TMPDIR/seed" add -A
	git -C "$BATS_TEST_TMPDIR/seed" commit -q -m base
	git init -q --bare "$BATS_TEST_TMPDIR/upstream.git"
	git -C "$BATS_TEST_TMPDIR/seed" remote add origin "$BATS_TEST_TMPDIR/upstream.git"
	git -C "$BATS_TEST_TMPDIR/seed" push -q -u origin HEAD:main
	git -C "$BATS_TEST_TMPDIR/seed" checkout -qb contrib/review
	git -C "$BATS_TEST_TMPDIR/seed" push -q origin contrib/review
	git -C "$BATS_TEST_TMPDIR/seed" checkout -q main
	git clone -q "$BATS_TEST_TMPDIR/upstream.git" "$PNIX_PROFILES_ROOT"
	git -C "$PNIX_PROFILES_ROOT" config user.name Test
	git -C "$PNIX_PROFILES_ROOT" config user.email test@example.com
	git init -q --bare "$BATS_TEST_TMPDIR/fork.git"

	mkdir -p "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void" \
		"$PNIX_LOCAL_PROFILES_ROOT/profiles/void"
	make_conf "$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/office.conf" office "local office"
	printf 'commit=%s\npath=cached_profiles/void/office\n' \
		"$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD)" \
		>"$PNIX_LOCAL_PROFILES_ROOT/cached_profiles/void/office/.pnix-origin"

	STUB="$BATS_TEST_TMPDIR/stub"
	mkdir -p "$STUB"
	export FZF_LOG="$BATS_TEST_TMPDIR/fzf.log"
	export FZF_INPUT="$BATS_TEST_TMPDIR/fzf.input"
	export GUM_LOG="$BATS_TEST_TMPDIR/gum.log"
	export GUM_CHOOSE_ARGS="$BATS_TEST_TMPDIR/gum-choose.args"
	export GH_LOG="$BATS_TEST_TMPDIR/gh.log"
	export CONFIRM_SEQ_FILE="$BATS_TEST_TMPDIR/confirm.seq"
	export INPUT_SEQ_FILE="$BATS_TEST_TMPDIR/input.seq"

	cat >"$STUB/fzf" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >"${FZF_LOG:?}"
cat >"${FZF_INPUT:?}"
if [ "${MOCK_FZF_CANCEL:-0}" = "1" ]; then
  exit 130
fi
if [ -n "${MOCK_FZF_MATCH:-}" ]; then
  IFS=',' read -ra pats <<< "$MOCK_FZF_MATCH"
  for p in "${pats[@]}"; do
    grep -F "$p" "${FZF_INPUT:?}" | head -n 1 || true
  done
  exit 0
fi
head -n 1 "${FZF_INPUT:?}"
EOF

	cat >"$STUB/gum" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GUM_LOG:?}"
cmd="${1:-}"
shift || true
case "$cmd" in
  choose)
    sep=0
    : >"${GUM_CHOOSE_ARGS:?}"
    for arg in "$@"; do
      if [ "$sep" -eq 1 ]; then
        printf '%s\n' "$arg" >>"${GUM_CHOOSE_ARGS:?}"
      elif [ "$arg" = "--" ]; then
        sep=1
      fi
    done
    if [ -n "${MOCK_GUM_CHOOSE:-}" ]; then
      printf '%s\n' "$MOCK_GUM_CHOOSE"
      exit 0
    fi
    head -n 1 "${GUM_CHOOSE_ARGS:?}"
    ;;
  confirm)
    if [ -s "${CONFIRM_SEQ_FILE:-}" ]; then
      val="$(head -n 1 "$CONFIRM_SEQ_FILE")"
      tail -n +2 "$CONFIRM_SEQ_FILE" > "${CONFIRM_SEQ_FILE}.next"
      mv "${CONFIRM_SEQ_FILE}.next" "$CONFIRM_SEQ_FILE"
      exit "$val"
    fi
    exit "${MOCK_GUM_CONFIRM:-1}"
    ;;
  input)
    val_default=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --value)
          val_default="${2:-}"
          shift 2
          ;;
        *) shift ;;
      esac
    done
    if [ -s "${INPUT_SEQ_FILE:-}" ]; then
      ans="$(head -n 1 "$INPUT_SEQ_FILE")"
      tail -n +2 "$INPUT_SEQ_FILE" > "${INPUT_SEQ_FILE}.next"
      mv "${INPUT_SEQ_FILE}.next" "$INPUT_SEQ_FILE"
      if [ "$ans" = "__DEFAULT__" ]; then
        printf '%s\n' "$val_default"
      elif [ "$ans" = "__EMPTY__" ]; then
        printf '\n'
      else
        printf '%s\n' "$ans"
      fi
      exit 0
    fi
    printf '%s\n' "$val_default"
    exit 0
    ;;
  style)
    sep=0
    for arg in "$@"; do
      if [ "$sep" -eq 1 ]; then
        printf '%s\n' "$arg"
      elif [ "$arg" = "--" ]; then
        sep=1
      fi
    done
    ;;
  *)
    exit 0
    ;;
esac
EOF

	chmod +x "$STUB/fzf" "$STUB/gum"
	export PNIX_FZF_BIN="$STUB/fzf"
	export PNIX_GUM_BIN="$STUB/gum"
	export PNIX_UI=auto
	export PNIX_UI_PICKER=fzf
	export PNIX_ASSUME_TTY=1
	unset PNIX_NO_PROMPT
	unset MOCK_FZF_CANCEL MOCK_FZF_MATCH MOCK_GUM_CHOOSE MOCK_GUM_CONFIRM
}

teardown() {
	pnix_test_assert_clean_repo
}

@test "contribute-fix: default message preserves all names for multi-profile, mixed, >3, and multi-distro" {
	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/contribute.sh"
    pnix_contribute_default_message "void" "void/a, void/b" ""
    pnix_contribute_default_message "void" "" "void/x, void/y"
    pnix_contribute_default_message "void" "void/a" "void/b"
    pnix_contribute_default_message "void" "void/a, void/b, void/c, void/d, void/e" ""
    pnix_contribute_default_message "" "debian/d1" "void/v1"
  '
	[ "$status" -eq 0 ]
	[ "$output" = $'profile(void): add a, b\nprofile(void): update x, y\nprofile(void): add a; update b\nprofile(void): add a, b, c (+2 more)\nprofiles: add debian/d1; update void/v1' ]
}

@test "contribute-fix: pnix_contribute_gh_repo_arg normalizes GitHub URLs to OWNER/REPO and keeps local paths" {
	run bash -c '
    . "$PNIX_ROOT/utils/common.sh"
    . "$PNIX_ROOT/utils/contribute.sh"
    pnix_contribute_gh_repo_arg "https://github.com/Dringaling/pnix-profiles.git"
    pnix_contribute_gh_repo_arg "git@github.com:Dringaling/pnix-profiles.git"
    pnix_contribute_gh_repo_arg "/tmp/upstream.git"
  '
	[ "$status" -eq 0 ]
	[ "$output" = $'Dringaling/pnix-profiles\nDringaling/pnix-profiles\n/tmp/upstream.git' ]
}

@test "contribute-fix: gh pr create receives OWNER/REPO slug and surfaces stderr on failure" {
	cat >"$STUB/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GH_LOG:?}"
case "$*" in
  "auth status") exit 0 ;;
  "api user --jq .login") echo alice ;;
  "pr list"*) exit 0 ;;
  "pr create"*)
    printf 'GraphQL: branch protection rule failed\n' >&2
    exit 1
    ;;
  *) exit 0 ;;
esac
EOF
	chmod +x "$STUB/gh"

	# Use env-only git URL rewrite so clone works locally while upstream is a GitHub URL.
	export GIT_CONFIG_COUNT=1
	export GIT_CONFIG_KEY_0="url.${BATS_TEST_TMPDIR}/upstream.git.insteadOf"
	export GIT_CONFIG_VALUE_0="https://github.com/Dringaling/pnix-profiles.git"

	PNIX_GH_BIN="$STUB/gh" PNIX_NO_PROMPT=1 run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "https://github.com/Dringaling/pnix-profiles.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review --yes office
	[ "$status" -eq 1 ]
	grep -q -- 'pr create --repo Dringaling/pnix-profiles ' "$GH_LOG"
	grep -q -- 'pr list --repo Dringaling/pnix-profiles ' "$GH_LOG"
	[[ "$output" == *"branch protection rule failed"* ]]
	[[ "$output" == *"https://github.com/Dringaling/pnix-profiles/compare/"* ]]
}

@test "contribute-fix: auto-detects existing GitHub fork via gh repo view when fork is unset" {
	cat >"$STUB/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\${GH_LOG:?}"
case "\$*" in
  "auth status") exit 0 ;;
  "api user --jq .login") echo alice ;;
  "repo view alice/pnix-profiles --json url --jq .url") echo "https://github.com/alice/pnix-profiles" ;;
  "pr list"*) exit 0 ;;
  *) exit 0 ;;
esac
EOF
	chmod +x "$STUB/gh"

	git -C "$PNIX_PROFILES_ROOT" remote remove origin
	export GIT_CONFIG_COUNT=2
	export GIT_CONFIG_KEY_0="url.${BATS_TEST_TMPDIR}/upstream.git.insteadOf"
	export GIT_CONFIG_VALUE_0="https://github.com/Dringaling/pnix-profiles.git"
	export GIT_CONFIG_KEY_1="url.${BATS_TEST_TMPDIR}/fork.git.insteadOf"
	export GIT_CONFIG_VALUE_1="https://github.com/alice/pnix-profiles.git"

	PNIX_GH_BIN="$STUB/gh" PNIX_NO_PROMPT=1 run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "https://github.com/Dringaling/pnix-profiles.git" \
		--base contrib/review --dry-run office
	[ "$status" -eq 0 ]
	[[ "$output" == *"Detected existing GitHub fork: https://github.com/alice/pnix-profiles.git"* ]]
}

@test "contribute-wizard step 3 (GH_OK=1): offers gh repo fork menu and uses OWNER/REPO slug" {
	cat >"$STUB/gh" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >>"\${GH_LOG:?}"
case "\$*" in
  "auth status") exit 0 ;;
  "api user --jq .login") echo alice ;;
  "repo view"*) exit 1 ;;
  "repo fork Dringaling/pnix-profiles --clone=false") exit 0 ;;
  "pr list"*) exit 0 ;;
  "pr create"*) echo "https://example.invalid/pr/99" ;;
  *) exit 0 ;;
esac
EOF
	chmod +x "$STUB/gh"

	git -C "$PNIX_PROFILES_ROOT" remote remove origin
	export GIT_CONFIG_COUNT=2
	export GIT_CONFIG_KEY_0="url.${BATS_TEST_TMPDIR}/upstream.git.insteadOf"
	export GIT_CONFIG_VALUE_0="https://github.com/Dringaling/pnix-profiles.git"
	export GIT_CONFIG_KEY_1="url.${BATS_TEST_TMPDIR}/fork.git.insteadOf"
	export GIT_CONFIG_VALUE_1="https://github.com/alice/pnix-profiles.git"

	# Confirm sequence:
	# 1) Create fork? -> 0 (yes)
	# 2) Save fork to .pnix.local.config? -> 1 (no)
	# 3) Review full diff? -> 1 (no)
	# 4) Edit PR body? -> 1 (no)
	# 5) Final confirm? -> 0 (yes)
	printf '0\n1\n1\n1\n0\n' >"$CONFIRM_SEQ_FILE"
	printf '__DEFAULT__\n__DEFAULT__\n' >"$INPUT_SEQ_FILE"

	PNIX_GH_BIN="$STUB/gh" MOCK_GUM_CHOOSE="Create fork on GitHub now (gh repo fork)" \
		run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "https://github.com/Dringaling/pnix-profiles.git" \
		--base contrib/review office
	[ "$status" -eq 0 ]
	grep -qx -- 'repo fork Dringaling/pnix-profiles --clone=false' "$GH_LOG"
	[[ "$output" == *"https://example.invalid/pr/99"* ]]
	[ ! -f "$PNIX_ROOT/.pnix.local.config" ]
}

@test "contribute-wizard step 1: bare run on TTY opens local picker; Esc exits 0; --no-wizard exits 1" {
	MOCK_FZF_CANCEL=1 run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" --base contrib/review --no-gh
	[ "$status" -eq 0 ]
	[[ "$output" == *"Cancelled"* ]]

	run "$PNIX_ROOT/bin/pnix-contribute.sh" --no-wizard \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" --base contrib/review --no-gh
	[ "$status" -eq 1 ]
	[[ "$output" == *"Select profile names"* ]]
}

@test "contribute-wizard steps 2-5: full TTY flow enters fork, saves config, customizes commit, and pushes" {
	# Confirm sequence:
	# 1) Save fork to .pnix.local.config? -> 0 (yes)
	# 2) Review full diff? -> 1 (no)
	# 3) Final commit & push confirm? -> 0 (yes)
	printf '0\n1\n0\n' >"$CONFIRM_SEQ_FILE"
	# Input sequence:
	# 1) Fork URL -> local bare fork repo
	# 2) Commit message -> custom message
	printf '%s\ncustom: update office profile\n' "$BATS_TEST_TMPDIR/fork.git" >"$INPUT_SEQ_FILE"

	MOCK_FZF_MATCH="office" run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--base contrib/review --no-gh
	[ "$status" -eq 0 ]
	[[ "$output" == *"Contribution plan:"* ]]
	grep -qx "PNIX_CONTRIBUTE_FORK=$BATS_TEST_TMPDIR/fork.git" "$PNIX_ROOT/.pnix.local.config"

	git clone -q --branch contrib/profiles "$BATS_TEST_TMPDIR/fork.git" "$BATS_TEST_TMPDIR/verify"
	[ "$(git -C "$BATS_TEST_TMPDIR/verify" log -1 --format='%s')" = "custom: update office profile" ]
}

@test "contribute-wizard step 3: empty fork URL without gh cancels cleanly with exit 0" {
	printf '__EMPTY__\n' >"$INPUT_SEQ_FILE"

	run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--base contrib/review --no-gh office
	[ "$status" -eq 0 ]
	[[ "$output" == *"Cancelled"* ]]
	[ ! -f "$PNIX_ROOT/.pnix.local.config" ]
}

@test "contribute-wizard step 4: PR title and optional EDITOR body work when gh creates PR" {
	cat >"$STUB/gh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${GH_LOG:?}"
case "$*" in
  "auth status") exit 0 ;;
  "api user --jq .login") echo alice ;;
  "pr list"*) exit 0 ;;
  "pr create"*) echo "https://example.invalid/pr/42" ;;
  *) exit 0 ;;
esac
EOF
	cat >"$STUB/body-editor" <<'EOF'
#!/usr/bin/env bash
printf 'Custom edited PR body\n' >"$1"
EOF
	chmod +x "$STUB/gh" "$STUB/body-editor"

	# Confirm sequence:
	# 1) Review full diff? -> 1 (no)
	# 2) Edit PR body in editor? -> 0 (yes)
	# 3) Final confirm commit & push? -> 0 (yes)
	printf '1\n0\n0\n' >"$CONFIRM_SEQ_FILE"
	# Input sequence:
	# 1) Commit message -> __DEFAULT__
	# 2) PR title -> Custom PR Title
	printf '__DEFAULT__\nCustom PR Title\n' >"$INPUT_SEQ_FILE"

	PNIX_GH_BIN="$STUB/gh" PNIX_EDITOR="$STUB/body-editor" \
		run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review office
	[ "$status" -eq 0 ]
	[[ "$output" == *"https://example.invalid/pr/42"* ]]
	grep -q -- '--title Custom PR Title' "$GH_LOG"
	grep -q -- '--body Custom edited PR body' "$GH_LOG"
}

@test "contribute-wizard: --assume-no wins over -y on TTY without prompting, pushing, or saving config" {
	run "$PNIX_ROOT/bin/pnix-contribute.sh" \
		--upstream "$BATS_TEST_TMPDIR/upstream.git" \
		--fork "$BATS_TEST_TMPDIR/fork.git" \
		--base contrib/review --no-gh -y --assume-no office
	[ "$status" -eq 0 ]
	[ ! -e "$GUM_LOG" ]
	[ -z "$(git ls-remote "$BATS_TEST_TMPDIR/fork.git" refs/heads/contrib/profiles)" ]
}
