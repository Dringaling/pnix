#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# pnix-contribute - send local profile forks to upstream through a pull request.

set -Eeuo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/detect.sh
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
# shellcheck source=../utils/contribute.sh
. "${PNIX_ROOT}/utils/contribute.sh"
# shellcheck source=../utils/profile-picker.sh
. "${PNIX_ROOT}/utils/profile-picker.sh"

pnix_detect_env
pnix_trap_errors
pnix_header_show "$@"
pnix_self_update_autocheck "$@"
pnix_require_nonroot || exit 1

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
DISTRO_ARG=""
UPSTREAM_ARG=""
FORK_ARG=""
BASE_ARG=""
BRANCH_ARG=""
TITLE=""
BODY=""
MESSAGE=""
TITLE_GIVEN=0
BODY_GIVEN=0
MESSAGE_GIVEN=0
ALL=0
ALL_DISTRO=0
DRY_RUN=0
NO_GH=0
NO_PR=0
NO_WIZARD=0
KEEP=0
ASSUME_YES=0
ASSUME_NO=0
CREATE_FORK=0
ALLOW_AUTHOR_MISMATCH=0
NAMES=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --distro)
      DISTRO_ARG="${2:-}"
      shift 2
      continue
      ;;
    --upstream)
      UPSTREAM_ARG="${2:-}"
      shift 2
      continue
      ;;
    --fork)
      FORK_ARG="${2:-}"
      shift 2
      continue
      ;;
    --create-fork) CREATE_FORK=1 ;;
    --branch)
      BRANCH_ARG="${2:-}"
      shift 2
      continue
      ;;
    --base)
      BASE_ARG="${2:-}"
      shift 2
      continue
      ;;
    --title)
      TITLE="${2:-}"
      TITLE_GIVEN=1
      shift 2
      continue
      ;;
    --body)
      BODY="${2:-}"
      BODY_GIVEN=1
      shift 2
      continue
      ;;
    --message)
      MESSAGE="${2:-}"
      MESSAGE_GIVEN=1
      shift 2
      continue
      ;;
    -a | --all) ALL=1 ;;
    --all-distro) ALL_DISTRO=1 ;;
    -n | --dry-run) DRY_RUN=1 ;;
    --no-gh) NO_GH=1 ;;
    --no-pr) NO_PR=1 ;;
    --no-wizard) NO_WIZARD=1 ;;
    --keep) KEEP=1 ;;
    -y | --yes | --assume-yes | --no-confirm) ASSUME_YES=1 ;;
    --assume-no) ASSUME_NO=1 ;;
    --allow-author-mismatch) ALLOW_AUTHOR_MISMATCH=1 ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    -*)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
    *) NAMES+=("$1") ;;
  esac
  shift
done

if [ "$DRY_RUN" -eq 1 ]; then
  pnix_workspace_ensure --best-effort --no-token
else
  pnix_workspace_ensure || exit 1
fi

pnix_cli_resolve_yes_no ASSUME_YES "$ASSUME_NO"
if [ "$KEEP" -eq 1 ]; then
  PNIX_CONTRIBUTE_KEEP=1
fi
export PNIX_CONTRIBUTE_KEEP

WIZARD=0
if [ "$NO_WIZARD" -eq 0 ] && pnix_is_interactive && pnix_ui_enabled; then
  WIZARD=1
fi

DISTRO="${DISTRO_ARG:-${PNIX_DISTRO:-}}"
[ -n "$DISTRO" ] || {
  log_err_t msg.contribute_distro_missing
  exit 1
}

# Wizard Step 1: pick local profiles interactively when none were passed.
if [ "$ALL_DISTRO" -eq 1 ]; then
  if [ -n "$DISTRO_ARG" ] || [ "$ALL" -eq 1 ] || [ ${#NAMES[@]} -gt 0 ]; then
    log_err_t msg.contribute_all_distro_conflict
    exit 1
  fi
elif [ "$ALL" -eq 0 ] && [ ${#NAMES[@]} -eq 0 ]; then
  if [ "$WIZARD" -eq 1 ]; then
    if PICKED="$(pnix_pick_profiles --source local --multi \
      --prompt "$(pnix_msg msg.contribute_pick_prompt)" \
      --header "$(pnix_msg msg.list_pick_header)")"; then
      mapfile -t NAMES <<< "$PICKED"
    else
      PICK_RC=$?
      if [ "$PICK_RC" -eq 2 ]; then
        log_info_t msg.contribute_cancelled
        exit 0
      fi
      log_info_t msg.contribute_no_profiles
      exit 0
    fi
  else
    log_err_t msg.contribute_requires_selection
    exit 1
  fi
fi

# ------------------------------------------------------------------------------
# 4. SELECT AND VALIDATE LOCAL PROFILES
# ------------------------------------------------------------------------------
PROFILE_DISTROS=()
PROFILE_NAMES=()
PROFILE_NEW=()
declare -A SEEN=()

add_profile() {
  local distro="$1" name="$2" dir key
  key="${distro}/${name}"
  [ -n "${SEEN[$key]:-}" ] && return 0
  SEEN["$key"]=1
  dir="$(pnix_local_profiles_root)/cached_profiles/${distro}/${name}"
  if [ ! -d "$dir" ]; then
    log_err_t msg.contribute_profile_not_local "$key"
    return 1
  fi
  if ! pnix_contribute_validate_profile "$dir"; then
    log_err_t msg.contribute_invalid_profile "$key"
    return 1
  fi
  PROFILE_DISTROS+=("$distro")
  PROFILE_NAMES+=("$name")
  if [ -d "${PNIX_PROFILES_ROOT}/cached_profiles/${distro}/${name}" ]; then
    PROFILE_NEW+=(0)
  else
    PROFILE_NEW+=(1)
  fi
  return 0
}

if [ "$ALL_DISTRO" -eq 1 ]; then
  for dir in "$(pnix_local_profiles_root)/cached_profiles"/*; do
    [ -d "$dir" ] || continue
    distro="$(basename "$dir")"
    for profile_dir in "$dir"/*; do
      [ -d "$profile_dir" ] || continue
      add_profile "$distro" "$(basename "$profile_dir")" || exit 1
    done
  done
elif [ "$ALL" -eq 1 ]; then
  for profile_dir in "$(pnix_local_profiles_root)/cached_profiles/${DISTRO}"/*; do
    [ -d "$profile_dir" ] || continue
    add_profile "$DISTRO" "$(basename "$profile_dir")" || exit 1
  done
else
  for name in "${NAMES[@]}"; do
    add_profile "$DISTRO" "$name" || exit 1
  done
fi

if [ ${#PROFILE_NAMES[@]} -eq 0 ]; then
  log_info_t msg.contribute_no_profiles
  exit 0
fi

# ------------------------------------------------------------------------------
# 5. RESOLVE UPSTREAM, FORK, BASE, BRANCH
# ------------------------------------------------------------------------------
upstream=""
if [ -n "$UPSTREAM_ARG" ]; then
  upstream="$(pnix_contribute_resolve_remote "$UPSTREAM_ARG" "$PNIX_PROFILES_ROOT" || true)"
else
  upstream="$(pnix_setting PNIX_CONTRIBUTE_UPSTREAM "")"
  if [ -z "$upstream" ]; then
    upstream="$(pnix_contribute_remote_url "$PNIX_PROFILES_ROOT" upstream || true)"
  fi
  if [ -z "$upstream" ]; then
    upstream="$(pnix_contribute_remote_url "$PNIX_PROFILES_ROOT" origin || true)"
  fi
  if [ -z "$upstream" ] && [ ! -e "${PNIX_PROFILES_ROOT}/.git" ]; then
    upstream="$(pnix_release_manifest_get "$PNIX_PROFILES_ROOT" upstream 2> /dev/null || true)"
    if [ -z "$upstream" ]; then
      upstream="${PNIX_CONTRIBUTE_DEFAULT_UPSTREAM:-https://github.com/Dringaling/pnix-profiles.git}"
    fi
  fi
fi
if [ -z "$upstream" ]; then
  log_err_t msg.contribute_upstream_missing
  exit 1
fi

fork=""
if [ -n "$FORK_ARG" ]; then
  fork="$(pnix_contribute_resolve_remote "$FORK_ARG" "$PNIX_PROFILES_ROOT" || true)"
else
  fork="$(pnix_setting PNIX_CONTRIBUTE_FORK "")"
  if [ -z "$fork" ]; then
    origin_url="$(pnix_contribute_remote_url "$PNIX_PROFILES_ROOT" origin || true)"
    [ -z "$origin_url" ] || [ "$origin_url" = "$upstream" ] || fork="$origin_url"
  fi
fi

GH_OK=0
if [ "$NO_GH" -eq 0 ] && pnix_contribute_gh_ready; then
  GH_OK=1
fi
GH_USER=""
if [ "$GH_OK" -eq 1 ]; then
  GH_USER="$("$(pnix_contribute_gh)" api user --jq .login 2> /dev/null || true)"
fi

# Auto-detect an existing GitHub fork owned by the authenticated user.
if [ -z "$fork" ] && [ "$GH_OK" -eq 1 ] && [ -n "$GH_USER" ]; then
  if detected_fork="$(pnix_contribute_detect_gh_fork "$upstream" "$GH_USER" 2> /dev/null)"; then
    fork="$detected_fork"
    log_info_t msg.contribute_fork_detected "$fork"
  fi
fi

create_fork_via_gh() {
  local repo_arg slug
  repo_arg="$(pnix_contribute_gh_repo_arg "$upstream")"
  if [ "$DRY_RUN" -eq 0 ]; then
    if [ "$ASSUME_NO" -eq 1 ]; then
      log_err_t msg.contribute_fork_missing
      return 1
    fi
    if [ "$ASSUME_YES" -ne 1 ]; then
      pnix_ui_confirm --default no --prompt "$(pnix_msg msg.contribute_create_fork_confirm "$upstream")" || {
        log_err_t msg.contribute_fork_missing
        return 1
      }
    fi
    if ! "$(pnix_contribute_gh)" repo fork "$repo_arg" --clone=false > /dev/null 2>&1; then
      log_err_t msg.contribute_create_fork_failed "$upstream"
      return 1
    fi
  fi
  slug="$(pnix_contribute_github_slug "$upstream" 2> /dev/null || true)"
  if [ -n "$slug" ] && [ -n "$GH_USER" ]; then
    fork="https://github.com/${GH_USER}/${slug#*/}.git"
  fi
  return 0
}

FORK_FROM_WIZARD=0
if [ -z "$fork" ] && [ "$CREATE_FORK" -eq 1 ]; then
  if [ "$GH_OK" -eq 0 ]; then
    log_err_t msg.contribute_create_fork_needs_gh
    exit 1
  fi
  create_fork_via_gh || exit 1
fi

# Wizard Step 3: resolve missing fork interactively and optionally save it.
if [ -z "$fork" ] && [ "$WIZARD" -eq 1 ] && [ "$DRY_RUN" -eq 0 ] && [ "$ASSUME_NO" -eq 0 ]; then
  if [ "$GH_OK" -eq 1 ]; then
    opt_create="$(pnix_msg msg.contribute_fork_menu_create)"
    opt_enter="$(pnix_msg msg.contribute_fork_menu_enter)"
    opt_cancel="$(pnix_msg msg.contribute_fork_menu_cancel)"
    fork_choice="$(pnix_ui_menu \
      --header "$(pnix_msg msg.contribute_fork_menu_header)" \
      -- "$opt_create" "$opt_enter" "$opt_cancel")" || {
      log_info_t msg.contribute_cancelled
      exit 0
    }
    case "$fork_choice" in
      "$opt_create")
        create_fork_via_gh || exit 1
        [ -n "$fork" ] && FORK_FROM_WIZARD=1
        ;;
      "$opt_enter")
        raw_fork="$(pnix_ui_ask --prompt "$(pnix_msg msg.contribute_fork_url_prompt)" || true)"
        if [ -z "$raw_fork" ]; then
          log_info_t msg.contribute_cancelled
          exit 0
        fi
        fork="$(pnix_contribute_resolve_remote "$raw_fork" "$PNIX_PROFILES_ROOT" || true)"
        [ -n "$fork" ] && FORK_FROM_WIZARD=1
        ;;
      *)
        log_info_t msg.contribute_cancelled
        exit 0
        ;;
    esac
  else
    log_info_t msg.contribute_fork_no_gh_hint
    raw_fork="$(pnix_ui_ask --prompt "$(pnix_msg msg.contribute_fork_url_prompt)" || true)"
    if [ -z "$raw_fork" ]; then
      log_info_t msg.contribute_cancelled
      exit 0
    fi
    fork="$(pnix_contribute_resolve_remote "$raw_fork" "$PNIX_PROFILES_ROOT" || true)"
    [ -n "$fork" ] && FORK_FROM_WIZARD=1
  fi
fi

if [ -z "$fork" ]; then
  log_err_t msg.contribute_fork_missing
  log_info_t msg.contribute_fork_hint
  exit 1
fi

if [ "$FORK_FROM_WIZARD" -eq 1 ] && [ "$DRY_RUN" -eq 0 ] && [ "$ASSUME_NO" -eq 0 ]; then
  if pnix_ui_confirm --default no \
    --prompt "$(pnix_msg msg.contribute_save_fork_confirm "$fork")"; then
    pnix_config_set PNIX_CONTRIBUTE_FORK "$fork"
    log_info_t msg.contribute_fork_saved "$fork"
  fi
fi

base="$(pnix_contribute_default_base "$upstream" || true)"
[ -n "$BASE_ARG" ] && base="$BASE_ARG"
if [ -z "$base" ]; then
  log_err_t msg.contribute_base_missing
  exit 1
fi

branch="$BRANCH_ARG"
if [ -z "$branch" ]; then
  branch="$(pnix_setting PNIX_CONTRIBUTE_BRANCH contrib/profiles)"
fi
if ! pnix_contribute_branch_valid "$branch" "$base"; then
  log_err_t msg.contribute_branch_invalid "$branch" "$base"
  exit 1
fi

head="$branch"
if [ "$GH_OK" -eq 1 ] && [ -n "$GH_USER" ]; then
  head="${GH_USER}:${branch}"
else
  fork_slug="$(pnix_contribute_github_slug "$fork" 2> /dev/null || true)"
  [ -z "$fork_slug" ] || head="${fork_slug%%/*}:${branch}"
fi

old_sha="$(pnix_contribute_branch_sha "$fork" "$branch" || true)"
pr_info=""
if [ "$GH_OK" -eq 1 ]; then
  pr_info="$(pnix_contribute_pr_info "$upstream" "$head" "$base" || true)"
fi
pr_number=""
pr_url=""
if [ -n "$pr_info" ]; then
  IFS=$'\t' read -r pr_number pr_url _ <<< "$pr_info"
fi

case_b=0
if [ -n "$pr_number" ]; then
  case_b=1
elif [ "$GH_OK" -eq 0 ] && [ -n "$old_sha" ]; then
  case_b=1
fi

# ------------------------------------------------------------------------------
# 6. WORKSPACE AND CLONE
# ------------------------------------------------------------------------------
WORK="$(pnix_contribute_workspace)" || {
  log_err_t msg.contribute_workspace_failed
  exit 1
}
PNIX_CONTRIBUTE_WORK="$WORK"
export PNIX_CONTRIBUTE_WORK
trap 'pnix_contribute_cleanup' EXIT INT TERM

git="$(pnix_contribute_git)"
if [ "$case_b" -eq 1 ]; then
  if [ -n "$pr_number" ]; then
    log_warn_t msg.contribute_pr_update "$pr_number" "$pr_url"
  fi
  if ! "$git" clone --quiet --depth 1 --branch "$branch" --single-branch "$fork" "$WORK"; then
    log_err_t msg.contribute_clone_failed "$fork"
    exit 1
  fi
  if [ "$ALLOW_AUTHOR_MISMATCH" -eq 0 ]; then
    author_email="$("$git" -C "$WORK" log -1 --format='%ae' 2> /dev/null || true)"
    user_email="$("$git" -C "$PNIX_PROFILES_ROOT" config user.email 2> /dev/null || "$git" config --global user.email 2> /dev/null || true)"
    if [ -n "$author_email" ] && [ -n "$user_email" ] && [ "$author_email" != "$user_email" ]; then
      log_err_t msg.contribute_author_mismatch "$author_email" "$user_email"
      log_err_t msg.contribute_author_mismatch_hint
      exit 1
    fi
  fi
else
  if ! "$git" clone --quiet --depth 1 --branch "$base" --single-branch "$upstream" "$WORK"; then
    log_err_t msg.contribute_clone_failed "$upstream"
    exit 1
  fi
  if ! "$git" -C "$WORK" checkout -B "$branch" > /dev/null 2>&1; then
    log_err_t msg.contribute_branch_create_failed "$branch"
    exit 1
  fi
fi

if ! pnix_contribute_set_identity "$WORK"; then
  log_err_t msg.contribute_identity_missing
  exit 1
fi

# ------------------------------------------------------------------------------
# 7. COPY PROFILES
# ------------------------------------------------------------------------------
i=0
while [ "$i" -lt ${#PROFILE_NAMES[@]} ]; do
  src="$(pnix_local_profiles_root)/cached_profiles/${PROFILE_DISTROS[$i]}/${PROFILE_NAMES[$i]}"
  dest="${WORK}/cached_profiles/${PROFILE_DISTROS[$i]}/${PROFILE_NAMES[$i]}"
  if ! pnix_contribute_copy_profile "$src" "$dest"; then
    log_err_t msg.contribute_copy_failed "${PROFILE_DISTROS[$i]}/${PROFILE_NAMES[$i]}"
    exit 1
  fi
  i=$((i + 1))
done

if find "$WORK" -name .pnix-origin -print -quit 2> /dev/null | grep -q .; then
  log_err_t msg.contribute_origin_leaked
  exit 1
fi

"$git" -C "$WORK" add -N . > /dev/null 2>&1 || true
if [ -z "$("$git" -C "$WORK" status --porcelain 2> /dev/null)" ]; then
  log_info_t msg.contribute_nothing_to_send
  exit 0
fi

# ------------------------------------------------------------------------------
# 8. DIFF, METADATA AND CONFIRM
# ------------------------------------------------------------------------------
log_info_t msg.contribute_workspace "$WORK"
"$git" -C "$WORK" status --short >&2 || true
"$git" -C "$WORK" diff --stat >&2 || true
if [ "$WIZARD" -eq 1 ] && [ "$DRY_RUN" -eq 0 ] && [ "$ASSUME_YES" -eq 0 ] && [ "$ASSUME_NO" -eq 0 ]; then
  if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.contribute_review_diff_confirm)"; then
    if [ -n "${PAGER:-}" ]; then
      read -r -a pager_argv <<< "$PAGER"
      "$git" -C "$WORK" diff | "${pager_argv[@]}" || "$git" -C "$WORK" diff >&2 || true
    else
      "$git" -C "$WORK" diff >&2 || true
    fi
  fi
else
  "$git" -C "$WORK" diff >&2 || true
fi

new_names=""
updated_names=""
all_profile_labels=""
single_distro="${PROFILE_DISTROS[0]}"
i=0
while [ "$i" -lt ${#PROFILE_NAMES[@]} ]; do
  key="${PROFILE_DISTROS[$i]}/${PROFILE_NAMES[$i]}"
  [ "${PROFILE_DISTROS[$i]}" = "$single_distro" ] || single_distro=""
  if [ "${PROFILE_NEW[$i]}" -eq 1 ]; then
    new_names="${new_names:+$new_names, }$key"
    all_profile_labels="${all_profile_labels:+$all_profile_labels, }${key} (new)"
  else
    updated_names="${updated_names:+$updated_names, }$key"
    all_profile_labels="${all_profile_labels:+$all_profile_labels, }${key} (update)"
  fi
  i=$((i + 1))
done

if [ -z "$MESSAGE" ]; then
  MESSAGE="$(pnix_contribute_default_message "$single_distro" "$new_names" "$updated_names")"
fi
if [ -z "$TITLE" ]; then
  TITLE="$MESSAGE"
fi
if [ -z "$BODY" ]; then
  BODY="$(printf 'Generated by pnix-contribute.\n\nProfiles:\n')"
  i=0
  while [ "$i" -lt ${#PROFILE_NAMES[@]} ]; do
    state="update"
    [ "${PROFILE_NEW[$i]}" -eq 1 ] && state="new"
    BODY="${BODY}$(printf -- '- %s/%s (%s)\n' "${PROFILE_DISTROS[$i]}" "${PROFILE_NAMES[$i]}" "$state")"
    i=$((i + 1))
  done
fi

if [ "$DRY_RUN" -eq 1 ]; then
  log_info_t msg.contribute_dry_run
  log_info_t msg.contribute_commit_message "$MESSAGE"
  log_info_t msg.contribute_title "$TITLE"
  exit 0
fi

if [ "$ASSUME_NO" -eq 1 ]; then
  log_info_t msg.contribute_cancelled
  exit 0
fi

# Wizard Step 4: allow editing commit message, PR title, and PR body on TTY.
WILL_CREATE_PR=0
if [ "$NO_PR" -eq 0 ] && [ "$GH_OK" -eq 1 ] && [ "$case_b" -eq 0 ]; then
  WILL_CREATE_PR=1
fi

if [ "$WIZARD" -eq 1 ] && [ "$ASSUME_YES" -eq 0 ]; then
  if [ "$MESSAGE_GIVEN" -eq 0 ]; then
    edited_msg="$(pnix_ui_ask --prompt "$(pnix_msg msg.contribute_prompt_message)" --default "$MESSAGE" || true)"
    if [ -n "$edited_msg" ]; then
      MESSAGE="$edited_msg"
      [ "$TITLE_GIVEN" -eq 0 ] && TITLE="$MESSAGE"
    fi
  fi
  if [ "$WILL_CREATE_PR" -eq 1 ] && [ "$TITLE_GIVEN" -eq 0 ]; then
    edited_title="$(pnix_ui_ask --prompt "$(pnix_msg msg.contribute_prompt_title)" --default "$TITLE" || true)"
    [ -n "$edited_title" ] && TITLE="$edited_title"
  fi
  if [ "$WILL_CREATE_PR" -eq 1 ] && [ "$BODY_GIVEN" -eq 0 ]; then
    if pnix_ui_confirm --default no --prompt "$(pnix_msg msg.contribute_edit_body_confirm)"; then
      body_tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-pr-body.XXXXXX")"
      printf '%s\n' "$BODY" > "$body_tmp"
      editor_cmd="${PNIX_EDITOR:-${VISUAL:-${EDITOR:-vi}}}"
      read -r -a editor_argv <<< "$editor_cmd"
      if "${editor_argv[@]}" "$body_tmp"; then
        new_body="$(cat "$body_tmp" 2> /dev/null || true)"
        [ -n "$new_body" ] && BODY="$new_body"
      fi
      rm -f "$body_tmp"
    fi
  fi

  # Wizard Step 5: print clear plan summary before final confirmation.
  log_info_t msg.contribute_summary_header
  log_info_t msg.contribute_summary_profiles "$all_profile_labels"
  log_info_t msg.contribute_summary_target "$upstream" "$base" "$fork" "$branch"
  log_info_t msg.contribute_commit_message "$MESSAGE"
  [ "$WILL_CREATE_PR" -eq 1 ] && log_info_t msg.contribute_title "$TITLE"
fi

if [ "$ASSUME_YES" -ne 1 ]; then
  pnix_ui_confirm --default no --prompt "$(pnix_msg msg.contribute_confirm "$branch")" || {
    log_info_t msg.contribute_cancelled
    exit 0
  }
fi

# ------------------------------------------------------------------------------
# 9. COMMIT, PUSH, PR
# ------------------------------------------------------------------------------
"$git" -C "$WORK" add -A > /dev/null 2>&1 || {
  log_err_t msg.contribute_commit_failed
  exit 1
}
if ! "$git" -C "$WORK" commit -q -m "$MESSAGE"; then
  log_err_t msg.contribute_commit_failed
  exit 1
fi

if [ "$case_b" -eq 1 ]; then
  if ! "$git" -C "$WORK" push "$fork" "HEAD:refs/heads/$branch"; then
    PNIX_CONTRIBUTE_KEEP=1
    export PNIX_CONTRIBUTE_KEEP
    log_err_t msg.contribute_push_failed "$WORK"
    exit 1
  fi
else
  if ! "$git" -C "$WORK" push "--force-with-lease=refs/heads/$branch:${old_sha}" \
    "$fork" "HEAD:refs/heads/$branch"; then
    PNIX_CONTRIBUTE_KEEP=1
    export PNIX_CONTRIBUTE_KEEP
    log_err_t msg.contribute_push_failed "$WORK"
    exit 1
  fi
fi
log_info_t msg.contribute_pushed "$branch" "$fork"

if [ "$case_b" -eq 1 ] && [ -n "$pr_url" ]; then
  log_info_t msg.contribute_pr_exists "$pr_url"
elif [ "$NO_PR" -eq 1 ] || [ "$GH_OK" -eq 0 ]; then
  compare_url="$(pnix_contribute_compare_url "$upstream" "$base" "$head" 2> /dev/null || true)"
  if [ -n "$compare_url" ]; then
    log_info_t msg.contribute_compare_url "$compare_url"
  else
    log_info_t msg.contribute_pr_skipped
  fi
else
  gh="$(pnix_contribute_gh)"
  repo_arg="$(pnix_contribute_gh_repo_arg "$upstream")"
  pr_err_file="$(mktemp "${TMPDIR:-/tmp}/pnix-pr-err.XXXXXX")"
  if pr_url="$("$gh" pr create --repo "$repo_arg" --base "$base" --head "$head" \
    --title "$TITLE" --body "$BODY" 2> "$pr_err_file")"; then
    rm -f "$pr_err_file"
    log_info_t msg.contribute_pr_created "$pr_url"
  else
    pr_err="$(cat "$pr_err_file" 2> /dev/null || true)"
    rm -f "$pr_err_file"
    log_err_t msg.contribute_pr_failed
    [ -n "$pr_err" ] && printf '%s\n' "$pr_err" >&2
    compare_url="$(pnix_contribute_compare_url "$upstream" "$base" "$head" 2> /dev/null || true)"
    [ -z "$compare_url" ] || log_info_t msg.contribute_compare_url "$compare_url"
    exit 1
  fi
fi

exit 0
