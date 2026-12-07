#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/update.sh - self-update helpers for pnix-cores and pnix-profiles.

[ -n "${_PNIX_UPDATE_LOADED:-}" ] && return 0
_PNIX_UPDATE_LOADED=1

pnix_self_update_cache_dir() {
  printf '%s\n' "${XDG_CACHE_HOME:-$HOME/.cache}/pnix"
}

pnix_self_update_check_file() {
  printf '%s\n' "$(pnix_self_update_cache_dir)/update-check"
}

pnix_self_update_last_check() {
  local file value
  file="$(pnix_self_update_check_file)"
  [ -r "$file" ] || return 1
  value="$(head -n 1 "$file" 2> /dev/null || true)"
  case "$value" in
    '' | *[!0-9]*) return 1 ;;
  esac
  printf '%s\n' "$value"
}

pnix_self_update_mark_checked() {
  local dir file tmp
  dir="$(pnix_self_update_cache_dir)"
  file="$(pnix_self_update_check_file)"
  mkdir -p "$dir" || return 1
  tmp="${file}.$$"
  date +%s > "$tmp" || return 1
  mv -f "$tmp" "$file"
}

pnix_self_update_git() {
  printf '%s\n' "${PNIX_GIT_BIN:-git}"
}

pnix_self_update_repo_path() {
  case "${1:-}" in
    cores) printf '%s\n' "${PNIX_ROOT}" ;;
    profiles) printf '%s\n' "${PNIX_PROFILES_ROOT}" ;;
    *) return 1 ;;
  esac
}

pnix_self_update_repo_label() {
  case "${1:-}" in
    cores) pnix_msg msg.self_update_repo_cores ;;
    profiles) pnix_msg msg.self_update_repo_profiles ;;
    *) printf '%s\n' "${1:-}" ;;
  esac
}

pnix_self_update_is_git_repo() {
  local dir="${1:-}" git
  [ -n "$dir" ] || return 1
  git="$(pnix_self_update_git)"
  command -v "$git" > /dev/null 2>&1 || return 1
  "$git" -C "$dir" rev-parse --is-inside-work-tree > /dev/null 2>&1
}

pnix_self_update_remote() {
  pnix_setting PNIX_SELF_UPDATE_REMOTE origin
}

pnix_self_update_branch() {
  local dir="${1:-}" git
  [ -n "$dir" ] || return 1
  git="$(pnix_self_update_git)"
  "$git" -C "$dir" symbolic-ref --quiet --short HEAD 2> /dev/null
}

_pnix_self_update_fetch() {
  local no_prompt="$1" dir="$2" remote="$3" branch="$4" git ssh_command=""
  local -a cmd=()
  [ -n "$dir" ] && [ -n "$remote" ] && [ -n "$branch" ] || return 1
  git="$(pnix_self_update_git)"
  command -v timeout > /dev/null 2>&1 && cmd+=(timeout 15)
  cmd+=("$git" -C "$dir" fetch --quiet "$remote" "$branch")
  if [ "$no_prompt" -eq 1 ]; then
    # An empty GIT_ASKPASS also disables SSH_ASKPASS, so no GUI prompt appears.
    ssh_command="${GIT_SSH_COMMAND:-}"
    if [ -z "$ssh_command" ]; then
      ssh_command="$("$git" -C "$dir" config --get core.sshCommand 2> /dev/null || true)"
    fi
    [ -n "$ssh_command" ] || ssh_command="ssh -o BatchMode=yes"
    GIT_TERMINAL_PROMPT=0 GIT_ASKPASS='' GIT_SSH_COMMAND="$ssh_command" "${cmd[@]}" < /dev/null
  else
    "${cmd[@]}"
  fi
}

pnix_self_update_fetch() {
  _pnix_self_update_fetch 0 "${1:-}" "${2:-}" "${3:-}"
}

# Fetch one repository without allowing any credential or SSH prompt.
# Input: dir, remote, branch. Output: none; returns git's exit status.
pnix_self_update_fetch_no_prompt() {
  _pnix_self_update_fetch 1 "${1:-}" "${2:-}" "${3:-}"
}

pnix_self_update_counts() {
  local dir="${1:-}" git
  [ -n "$dir" ] || return 1
  git="$(pnix_self_update_git)"
  "$git" -C "$dir" rev-list --left-right --count "HEAD...FETCH_HEAD" 2> /dev/null
}

pnix_self_update_dirty() {
  local dir="${1:-}" git
  [ -n "$dir" ] || return 1
  git="$(pnix_self_update_git)"
  [ -n "$("$git" -C "$dir" status --porcelain --untracked-files=no 2> /dev/null)" ]
}

pnix_self_update_pull() {
  local dir="${1:-}" git
  [ -n "$dir" ] || return 1
  git="$(pnix_self_update_git)"
  "$git" -C "$dir" merge --ff-only FETCH_HEAD
}

pnix_self_update_report() {
  local dir="${1:-}" old="${2:-}" new="${3:-}" git
  [ -n "$dir" ] && [ -n "$old" ] && [ -n "$new" ] || return 0
  git="$(pnix_self_update_git)"
  "$git" -C "$dir" log --oneline "$old..$new" 2> /dev/null | head -n 10
}

# Fetch one repository and print "ahead behind". Returns 1 on any failure.
pnix_self_update_status() {
  local dir="${1:-}" remote branch
  [ -n "$dir" ] || return 1
  pnix_self_update_is_git_repo "$dir" || return 1
  remote="$(pnix_self_update_remote)"
  branch="$(pnix_self_update_branch "$dir")" || return 1
  [ -n "$branch" ] || return 1
  pnix_self_update_fetch_no_prompt "$dir" "$remote" "$branch" || return 1
  pnix_self_update_counts "$dir"
}

pnix_self_update_reexec() {
  exec env PNIX_SELF_UPDATE_REEXEC=1 "$0" "$@"
}

# Throttled check used by every frontend except pnix-update itself.
# Never pulls without confirmation; re-execs once when cores changed.
pnix_self_update_autocheck() {
  local arg assume_no=0 assume_yes=0 interval now last
  local key counts b rc has_git=0 has_rel=0 any_behind=0 any_rel_new=0
  local latest_tag="" latest_ver="" cur_display="" changed_cores=0
  local -A dir=() mode=() behind=() cur_ver=() rel_new=()

  [ "${PNIX_SELF_UPDATE_REEXEC:-0}" = "1" ] && return 0
  [ "${PNIX_NO_SELF_UPDATE_CHECK:-0}" = "1" ] && return 0
  [ "$(pnix_setting PNIX_SELF_UPDATE_CHECK 1)" = "0" ] && return 0

  for arg in "$@"; do
    case "$arg" in
      -h | --help) return 0 ;;
      --assume-no) assume_no=1 ;;
      -y | --yes | --assume-yes | --no-confirm) assume_yes=1 ;;
    esac
  done
  [ "$assume_no" -eq 1 ] && return 0

  interval="$(pnix_setting PNIX_SELF_UPDATE_INTERVAL 24)"
  case "$interval" in
    '' | *[!0-9]*) interval=24 ;;
  esac
  now="$(date +%s)"
  last="$(pnix_self_update_last_check || true)"
  if [ -n "$last" ] && [ $((last + interval * 3600)) -gt "$now" ]; then
    return 0
  fi

  command -v "$(pnix_self_update_git)" > /dev/null 2>&1 && has_git=1
  for key in cores profiles; do
    dir[$key]="$(pnix_self_update_repo_path "$key")"
    mode[$key]="none"
    if [ "$has_git" -eq 1 ] && pnix_self_update_is_git_repo "${dir[$key]}"; then
      mode[$key]="git"
    elif [ ! -e "${dir[$key]}/.git" ] && [ -r "${dir[$key]}/MANIFEST" ]; then
      # Lazy-load release helpers only when a tarball MANIFEST is present.
      # shellcheck source=update-release.sh
      . "${BASH_SOURCE[0]%/*}/update-release.sh"
      if pnix_release_is_tarball "${dir[$key]}"; then
        mode[$key]="release"
        has_rel=1
      fi
    fi
  done

  if [ "${mode[cores]}" = "none" ] && [ "${mode[profiles]}" = "none" ]; then
    return 0
  fi

  if [ "$has_rel" -eq 1 ]; then
    latest_tag="$(pnix_release_latest_tag 2> /dev/null || true)"
    latest_ver="${latest_tag#v}"
  fi
  for key in cores profiles; do
    behind[$key]=0
    rel_new[$key]=0
    if [ "${mode[$key]}" = "git" ]; then
      counts="$(pnix_self_update_status "${dir[$key]}" 2> /dev/null || true)"
      if [ -n "$counts" ]; then
        read -r _ b <<< "$counts"
        behind[$key]="${b:-0}"
        [ "${behind[$key]}" -gt 0 ] && any_behind=1
      fi
    elif [ "${mode[$key]}" = "release" ] && [ -n "$latest_ver" ]; then
      cur_ver[$key]="$(pnix_release_manifest_get "${dir[$key]}" version 2> /dev/null || true)"
      rc=0
      pnix_release_version_cmp "${cur_ver[$key]}" "$latest_ver" || rc=$?
      if [ "$rc" -eq 0 ]; then
        rel_new[$key]=1
        any_rel_new=1
        [ -n "$cur_display" ] || cur_display="${cur_ver[$key]}"
      fi
    fi
  done
  pnix_self_update_mark_checked || true

  [ "$any_behind" -eq 0 ] && [ "$any_rel_new" -eq 0 ] && return 0

  [ "$any_behind" -eq 1 ] && log_info_t msg.self_update_autocheck_notice "${behind[cores]}" "${behind[profiles]}"
  [ "$any_rel_new" -eq 1 ] && log_info_t msg.self_update_autocheck_release_notice "$cur_display" "$latest_ver"

  if [ "$(pnix_setting PNIX_SELF_UPDATE_PROMPT 1)" = "0" ] \
    || [ "${PNIX_NO_PROMPT:-0}" = "1" ] \
    || { [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; }; then
    return 0
  fi
  if [ "$assume_yes" -ne 1 ]; then
    pnix_ui_confirm --default no --prompt "$(pnix_msg msg.self_update_autocheck_confirm)" || return 0
  fi

  for key in profiles cores; do
    if [ "${behind[$key]}" -gt 0 ]; then
      if pnix_self_update_pull "${dir[$key]}"; then
        [ "$key" = "cores" ] && changed_cores=1
      else
        log_err_t msg.self_update_pull_failed "$(pnix_self_update_repo_label "$key")"
      fi
    elif [ "${rel_new[$key]}" -eq 1 ]; then
      if _pnix_release_apply_target "$key" "$latest_tag"; then
        [ "$key" = "cores" ] && changed_cores=1
      else
        log_err_t msg.self_update_pull_failed "$(pnix_self_update_repo_label "$key")"
      fi
    fi
  done
  if [ "$changed_cores" -eq 1 ]; then
    log_info_t msg.self_update_autocheck_done
    pnix_self_update_reexec "$@" || log_err_t msg.self_update_reexec_failed
  fi
  return 0
}
