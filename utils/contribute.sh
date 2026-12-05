#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/contribute.sh - helpers for pnix-contribute.

pnix_contribute_git() {
  printf '%s\n' "${PNIX_GIT_BIN:-git}"
}

pnix_contribute_gh() {
  printf '%s\n' "${PNIX_GH_BIN:-gh}"
}

pnix_contribute_cache_root() {
  pnix_setting PNIX_CONTRIBUTE_CACHE "${XDG_CACHE_HOME:-$HOME/.cache}/pnix"
}

pnix_contribute_gh_ready() {
  local gh
  gh="$(pnix_contribute_gh)"
  command -v "$gh" > /dev/null 2>&1 || return 1
  "$gh" auth status > /dev/null 2>&1
}

pnix_contribute_remote_url() {
  local repo="${1:-}" name="${2:-}" git
  [ -n "$repo" ] && [ -n "$name" ] || return 1
  git="$(pnix_contribute_git)"
  "$git" -C "$repo" remote get-url "$name" 2> /dev/null
}

pnix_contribute_resolve_remote() {
  local value="${1:-}" repo="${2:-}" git
  [ -n "$value" ] || return 1
  case "$value" in
    *://* | git@* | /*) printf '%s\n' "$value" ;;
    *)
      git="$(pnix_contribute_git)"
      "$git" -C "$repo" remote get-url "$value" 2> /dev/null
      ;;
  esac
}

pnix_contribute_github_slug() {
  local url="${1:-}" slug
  case "$url" in
    https://github.com/*/*) slug="${url#https://github.com/}" ;;
    git@github.com:*/*) slug="${url#git@github.com:}" ;;
    *) return 1 ;;
  esac
  slug="${slug%.git}"
  case "$slug" in
    */*) printf '%s\n' "$slug" ;;
    *) return 1 ;;
  esac
}

# Convert a GitHub remote URL to an OWNER/REPO slug for gh --repo; fall back to
# the raw argument for non-GitHub hosts or local test repositories.
pnix_contribute_gh_repo_arg() {
  local upstream="${1:-}" slug
  [ -n "$upstream" ] || return 1
  if slug="$(pnix_contribute_github_slug "$upstream" 2> /dev/null)" && [ -n "$slug" ]; then
    printf '%s\n' "$slug"
  else
    printf '%s\n' "$upstream"
  fi
}

# Detect an existing GitHub fork owned by <gh_user> for <upstream>.
pnix_contribute_detect_gh_fork() {
  local upstream="${1:-}" gh_user="${2:-}" slug repo_name gh url
  [ -n "$upstream" ] && [ -n "$gh_user" ] || return 1
  slug="$(pnix_contribute_github_slug "$upstream" 2> /dev/null || true)"
  [ -n "$slug" ] || return 1
  repo_name="${slug#*/}"
  gh="$(pnix_contribute_gh)"
  url="$("$gh" repo view "${gh_user}/${repo_name}" --json url --jq .url 2> /dev/null || true)"
  [ -n "$url" ] || return 1
  case "$url" in
    *.git) printf '%s\n' "$url" ;;
    *) printf '%s.git\n' "${url%/}" ;;
  esac
}

_pnix_contribute_summarize_names() {
  local strip_prefix="${1:-}" csv="${2:-}" item out="" count=0 extra=0
  local -a parts=()
  [ -n "$csv" ] || return 0
  while IFS= read -r item; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [ -n "$item" ] || continue
    if [ -n "$strip_prefix" ]; then
      item="${item#"$strip_prefix"}"
    fi
    parts+=("$item")
  done < <(printf '%s\n' "$csv" | tr ',' '\n')
  count="${#parts[@]}"
  [ "$count" -gt 0 ] || return 0
  local limit="$count" i=0
  [ "$limit" -gt 3 ] && limit=3
  while [ "$i" -lt "$limit" ]; do
    out="${out:+$out, }${parts[$i]}"
    i=$((i + 1))
  done
  if [ "$count" -gt 3 ]; then
    extra=$((count - 3))
    out="${out} (+${extra} more)"
  fi
  printf '%s\n' "$out"
}

# Build a clean default commit/PR message for one or more contributed profiles.
# Usage: pnix_contribute_default_message <single_distro_or_empty> <new_csv> <updated_csv>
pnix_contribute_default_message() {
  local single_distro="${1:-}" new_csv="${2:-}" updated_csv="${3:-}"
  local prefix="" strip="" new_sum="" upd_sum=""
  if [ -n "$single_distro" ]; then
    prefix="profile(${single_distro})"
    strip="${single_distro}/"
  else
    prefix="profiles"
  fi
  new_sum="$(_pnix_contribute_summarize_names "$strip" "$new_csv")"
  upd_sum="$(_pnix_contribute_summarize_names "$strip" "$updated_csv")"
  if [ -n "$new_sum" ] && [ -z "$upd_sum" ]; then
    printf '%s: add %s\n' "$prefix" "$new_sum"
  elif [ -z "$new_sum" ]; then
    printf '%s: update %s\n' "$prefix" "$upd_sum"
  else
    printf '%s: add %s; update %s\n' "$prefix" "$new_sum" "$upd_sum"
  fi
}

pnix_contribute_default_base() {
  local upstream="${1:-}" base
  [ -n "$upstream" ] || return 1
  base="$(pnix_setting PNIX_CONTRIBUTE_BASE contrib/review)"
  [ -n "$base" ] || return 1
  printf '%s\n' "$base"
}

pnix_contribute_branch_valid() {
  local branch="${1:-}" git base="${2:-}"
  [ -n "$branch" ] || return 1
  git="$(pnix_contribute_git)"
  "$git" check-ref-format --branch "$branch" > /dev/null 2>&1 || return 1
  case "$branch" in
    main | master | "$base") return 1 ;;
  esac
  return 0
}

pnix_contribute_branch_sha() {
  local fork="${1:-}" branch="${2:-}" git
  [ -n "$fork" ] && [ -n "$branch" ] || return 1
  git="$(pnix_contribute_git)"
  "$git" ls-remote "$fork" "refs/heads/$branch" 2> /dev/null | awk '{ print $1; exit }'
}

pnix_contribute_pr_info() {
  local upstream="${1:-}" head="${2:-}" base="${3:-}" gh repo_arg
  [ -n "$upstream" ] && [ -n "$head" ] && [ -n "$base" ] || return 1
  pnix_contribute_gh_ready || return 1
  gh="$(pnix_contribute_gh)"
  repo_arg="$(pnix_contribute_gh_repo_arg "$upstream")"
  "$gh" pr list --repo "$repo_arg" --head "$head" --base "$base" --state open \
    --json number,url,author \
    --jq '.[0] | "\(.number)\t\(.url)\t\(.author.login)"' 2> /dev/null
}

pnix_contribute_workspace() {
  local cache
  cache="$(pnix_contribute_cache_root)"
  mkdir -p "$cache" || return 1
  mktemp -d "$cache/contribute-XXXXXX"
}

pnix_contribute_copy_profile() {
  local src="${1:-}" dest="${2:-}" file rel
  [ -d "$src" ] || return 1
  rm -rf -- "$dest" || return 1
  mkdir -p "$dest" || return 1
  while IFS= read -r -d '' file; do
    rel="${file#"$src"/}"
    case "$rel" in
      .pnix-origin | .git/* | */.git/* | .DS_Store | *.bak | *.swp) continue ;;
    esac
    [ -L "$file" ] && continue
    [ -f "$file" ] || continue
    mkdir -p "${dest}/$(dirname "$rel")" || return 1
    cp -p -- "$file" "${dest}/${rel}" || return 1
  done < <(find "$src" -type f -print0 | LC_ALL=C sort -z)
}

pnix_contribute_warn_secrets() {
  local dir="${1:-}" file
  [ -d "$dir" ] || return 0
  while IFS= read -r -d '' file; do
    if grep -Eqi '(TOKEN|PASSWORD|SECRET|PRIVATE[ _-]?KEY)[[:space:]]*=' "$file" 2> /dev/null \
      || grep -Eq 'BEGIN [A-Z ]*PRIVATE KEY' "$file" 2> /dev/null; then
      log_warn_t msg.contribute_secret_warning "${file#"$dir"/}"
    fi
  done < <(find "$dir" -type f -print0 | LC_ALL=C sort -z)
}

pnix_contribute_validate_profile() {
  local dir="${1:-}" file size
  [ -d "$dir" ] || return 1
  pnix_profile_validate "$dir" || return 1
  while IFS= read -r -d '' file; do
    size="$(wc -c < "$file" 2> /dev/null || printf '0')"
    [ "$size" -le 262144 ] || return 1
  done < <(find "$dir" -type f -print0)
  if find "$dir" -type f \( -name '*.bak' -o -name '*.swp' -o -name '.DS_Store' \) -print -quit 2> /dev/null | grep -q .; then
    return 1
  fi
  pnix_contribute_warn_secrets "$dir"
  return 0
}

pnix_contribute_set_identity() {
  local repo="${1:-}" name email git
  [ -n "$repo" ] || return 1
  git="$(pnix_contribute_git)"
  name="$("$git" -C "$PNIX_PROFILES_ROOT" config user.name 2> /dev/null || "$git" config --global user.name 2> /dev/null || true)"
  email="$("$git" -C "$PNIX_PROFILES_ROOT" config user.email 2> /dev/null || "$git" config --global user.email 2> /dev/null || true)"
  [ -n "$name" ] && [ -n "$email" ] || return 1
  "$git" -C "$repo" config user.name "$name" || return 1
  "$git" -C "$repo" config user.email "$email" || return 1
}

pnix_contribute_cleanup() {
  [ "${PNIX_CONTRIBUTE_KEEP:-0}" = "1" ] && return 0
  [ -n "${PNIX_CONTRIBUTE_WORK:-}" ] && rm -rf -- "$PNIX_CONTRIBUTE_WORK"
}

pnix_contribute_compare_url() {
  local upstream="${1:-}" base="${2:-}" head="${3:-}" slug owner repo
  slug="$(pnix_contribute_github_slug "$upstream" 2> /dev/null || true)"
  [ -n "$slug" ] || return 1
  owner="${slug%%/*}"
  repo="${slug#*/}"
  printf 'https://github.com/%s/%s/compare/%s...%s?expand=1\n' \
    "$owner" "$repo" "$base" "$head"
}
