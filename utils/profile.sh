#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/profile.sh - Profile creation and DEPS editing helpers.

if ! declare -F pnix_list_block > /dev/null 2>&1; then
  # shellcheck source=./list.sh
  . "$(dirname "${BASH_SOURCE[0]}")/list.sh"
fi

pnix_profile_dir() {
  printf '%s\n' "$(pnix_local_cached_dir)/${1:-}"
}

pnix_profile_conf() {
  local name="${1:-}"
  printf '%s/%s.conf\n' "$(pnix_profile_dir "$name")" "$name"
}

pnix_profile_hooks() {
  local name="${1:-}"
  printf '%s/%s-hooks.sh\n' "$(pnix_profile_dir "$name")" "$name"
}

# Copy regular files from a profile directory, skipping symlinks and metadata.
_pnix_profile_copy_unit() {
  local src="${1:-}" dest="${2:-}" file rel
  [ -d "$src" ] || return 1
  mkdir -p "$dest" || return 1
  while IFS= read -r -d '' file; do
    rel="${file#"$src"/}"
    case "$rel" in
      .pnix-origin) continue ;;
    esac
    [ -L "$file" ] && continue
    [ -f "$file" ] || continue
    mkdir -p "${dest}/$(dirname "$rel")" || return 1
    cp -p -- "$file" "${dest}/${rel}" || return 1
  done < <(find "$src" -type f -print0 | LC_ALL=C sort -z)
}

# Fork an upstream profile into local/cached_profiles. Writes .pnix-origin when
# the upstream repository is available. Updates the enabled symlink only when
# the profile was already enabled.
pnix_profile_fork() {
  local name="${1:-}" local_dir upstream_dir commit digest path conf
  [ -n "$name" ] || return 1
  local_dir="$(pnix_local_cached_dir)/${name}"
  conf="${local_dir}/${name}.conf"
  if [ -f "$conf" ]; then
    printf '%s\n' "$conf"
    return 0
  fi
  upstream_dir="$(pnix_upstream_cached_dir)/${name}"
  if [ -d "$upstream_dir" ]; then
    _pnix_profile_copy_unit "$upstream_dir" "$local_dir" || return 1
  elif [ -f "${upstream_dir}.conf" ]; then
    mkdir -p "$local_dir" || return 1
    cp -p "${upstream_dir}.conf" "$conf" || return 1
    if [ -f "${upstream_dir}-hooks.sh" ]; then
      cp -p "${upstream_dir}-hooks.sh" "${local_dir}/${name}-hooks.sh" || return 1
    fi
  else
    return 1
  fi
  [ -f "$conf" ] || return 1
  path="cached_profiles/${PNIX_DISTRO}/${name}"
  commit="$(git -C "$PNIX_PROFILES_ROOT" rev-parse HEAD 2> /dev/null || true)"
  digest="$(pnix_profile_tree_digest "$local_dir" 2> /dev/null || true)"
  if [ -n "$commit" ] || [ -n "$digest" ]; then
    pnix_profile_origin_write "$local_dir" "$commit" "$path" "$digest" || true
  fi
  if pnix_profile_is_enabled "$name"; then
    pnix_profile_link "$name" "$local_dir" || return 1
  fi
  printf '%s\n' "$conf"
}

_pnix_profile_set_field() {
  local file="$1" key="$2" value="$3" tmp
  tmp="$(mktemp "${file}.XXXXXX")"
  awk -v key="$key" -v value="$value" '
    BEGIN { done = 0 }
    $0 ~ "^" key "=" {
      print key "=\"" value "\""
      done = 1
      next
    }
    { print }
    END {
      if (!done) print key "=\"" value "\""
    }
  ' "$file" > "$tmp"
  mv "$tmp" "$file"
}

pnix_profile_template() {
  local distro="${1:-${PNIX_DISTRO:-}}" variant="${2:-full}" dir file
  dir="${PNIX_PROFILES_ROOT}/templates/${distro}"
  [ -d "$dir" ] || return 1
  if [ "$variant" = "minimal" ] && [ -f "${dir}/pnix-profile-min.conf.template" ]; then
    printf '%s\n' "${dir}/pnix-profile-min.conf.template"
    return 0
  fi
  if [ -f "${dir}/pnix-profile.conf.template" ]; then
    printf '%s\n' "${dir}/pnix-profile.conf.template"
    return 0
  fi
  for file in "${dir}"/*.conf.template; do
    [ -f "$file" ] || continue
    case "$file" in
      *-min.conf.template) continue ;;
    esac
    printf '%s\n' "$file"
    return 0
  done
  for file in "${dir}"/*.conf.template; do
    [ -f "$file" ] || continue
    printf '%s\n' "$file"
    return 0
  done
  return 1
}

pnix_profile_hooks_template() {
  local distro="${1:-${PNIX_DISTRO:-}}" conf_tmpl="${2:-}" variant="${3:-full}" dir base
  dir="${PNIX_PROFILES_ROOT}/templates/${distro}"
  [ -d "$dir" ] || return 1
  if [ -n "$conf_tmpl" ]; then
    base="${conf_tmpl%.conf.template}"
    if [ "$base" != "$conf_tmpl" ] && [ -f "${base}-hooks.sh.template" ]; then
      printf '%s\n' "${base}-hooks.sh.template"
      return 0
    fi
  fi
  if [ "$variant" = "minimal" ] && [ -f "${dir}/pnix-profile-min-hooks.sh.template" ]; then
    printf '%s\n' "${dir}/pnix-profile-min-hooks.sh.template"
    return 0
  fi
  if [ -f "${dir}/pnix-profile-hooks.sh.template" ]; then
    printf '%s\n' "${dir}/pnix-profile-hooks.sh.template"
    return 0
  fi
  if [ -f "${dir}/pnix-hooks.sh.template" ]; then
    printf '%s\n' "${dir}/pnix-hooks.sh.template"
    return 0
  fi
  return 1
}

# Create a hooks file from the distro hooks template (or safe fallback),
# substituting __NAME__ and injecting localized comments for non-English runs.
# Usage: pnix_profile_create_hooks <name> <hooks_path> [conf_template] [hooks_template] [variant]
pnix_profile_create_hooks() {
  local name="${1:-}" hooks="${2:-}" conf_tmpl="${3:-}" hooks_template="${4:-}" variant="${5:-full}"
  local is_minimal=0 fallback_hooks
  [ -n "$name" ] && [ -n "$hooks" ] || return 1
  mkdir -p "$(dirname "$hooks")" || return 1
  if [ -n "$hooks_template" ] && [ -f "$hooks_template" ]; then
    cp "$hooks_template" "$hooks"
  elif hooks_template="$(pnix_profile_hooks_template "${PNIX_DISTRO}" "$conf_tmpl" "$variant")"; then
    cp "$hooks_template" "$hooks"
  else
    fallback_hooks='# Hooks for the __NAME__ profile (sourced by the backend drivers).
#
# [settings]
# Hooks run as the invoking user after the backend finished. They see NAME,
# PKG_NAME and PKG_VERSION. A non-zero exit aborts the run.
#
# [hooks]

# post_install() {
#   echo "--> POST_INSTALL ${PKG_NAME}"
# }

# post_remove() {
#   echo "--> POST_REMOVE ${PKG_NAME}"
# }
'
    printf '%s' "${fallback_hooks//__NAME__/$name}" > "$hooks"
  fi
  sed -i "s|__NAME__|${name}|g" "$hooks"
  if [ "$variant" = "minimal" ]; then
    is_minimal=1
  elif [ -n "$hooks_template" ]; then
    case "$(basename "$hooks_template")" in
      *-min-hooks.sh.template) is_minimal=1 ;;
    esac
  fi
  if [ "$is_minimal" -eq 0 ]; then
    pnix_profile_localize_template "$hooks" hooks "${PNIX_DISTRO}"
  fi
}

# Ask interactively whether to use the full or minimal template.
# Prints "full" or "minimal". Non-interactive runs always return "full".
pnix_profile_prompt_template_variant() {
  local full_label min_label choice
  if ! pnix_is_interactive; then
    printf 'full\n'
    return 0
  fi
  full_label="$(pnix_msg msg.init_template_full)"
  min_label="$(pnix_msg msg.init_template_minimal)"
  if ! choice="$(pnix_ui_menu --with-desc --header "$(pnix_msg msg.init_template_prompt)" -- \
    "$full_label"$'\t'"$(pnix_msg msg.init_template_full_desc)" \
    "$min_label"$'\t'"$(pnix_msg msg.init_template_minimal_desc)")"; then
    printf 'full\n'
    return 0
  fi
  if [ "$choice" = "$min_label" ]; then
    printf 'minimal\n'
  else
    printf 'full\n'
  fi
}

# Inject localized comments from templates/lang/<lang>/{common,<distro>}.log
# immediately below the English comment of each matching field or hook.
# Usage: pnix_profile_localize_template <file> <conf|hooks> [distro]
pnix_profile_localize_template() {
  local file="${1:-}" kind="${2:-conf}" distro="${3:-${PNIX_DISTRO:-}}"
  local lang lang_dir common_log distro_log tmp
  local -a catalogs=()
  [ -f "$file" ] || return 0
  lang="$(_pnix_help_lang)"
  [ "$lang" = "en" ] && return 0
  lang_dir="${PNIX_PROFILES_ROOT}/templates/lang/${lang}"
  common_log="${lang_dir}/common.log"
  distro_log="${lang_dir}/${distro}.log"
  [ -s "$common_log" ] && catalogs+=("$common_log")
  [ -n "$distro" ] && [ -s "$distro_log" ] && catalogs+=("$distro_log")
  [ "${#catalogs[@]}" -gt 0 ] || return 0

  tmp="$(mktemp "${file}.loc.XXXXXX")"
  awk -v kind="$kind" -v ncat="${#catalogs[@]}" '
    BEGIN { cat_idx = 0 }
    FNR == 1 { cat_idx++ }
    cat_idx <= ncat {
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      pos = index($0, "|")
      if (pos <= 1) next
      k = substr($0, 1, pos - 1)
      v = substr($0, pos + 1)
      trans[k] = v
      next
    }
    {
      key = ""
      if (kind == "conf") {
        if (match($0, /^(# )?[A-Z][A-Z0-9_]*=/)) {
          line = substr($0, RSTART, RLENGTH - 1)
          sub(/^# /, "", line)
          key = "conf." line
        }
      } else if (kind == "hooks") {
        if (match($0, /^(# )?[a-z][a-z0-9_]*\(\)/)) {
          line = substr($0, RSTART, RLENGTH - 2)
          sub(/^# /, "", line)
          key = "hooks." line
        }
      }
      if (key != "" && (key in trans) && !(key in injected)) {
        injected[key] = 1
        text = trans[key]
        n = split(text, parts, /\\n/)
        for (i = 1; i <= n; i++) {
          print "# " parts[i]
        }
      }
      print
    }
  ' "${catalogs[@]}" "$file" > "$tmp" && mv "$tmp" "$file"
}

# Create a local profile directory, .conf, hooks file, and optional symlinks.
# Usage: pnix_profile_create <name> [desc] [tags] [template] [hooks_template] [variant] [no_enable] [local_link]
pnix_profile_create() {
  local name="${1:-}" desc="${2:-}" tags="${3:-}" template="${4:-}" hooks_template="${5:-}"
  local variant="${6:-full}" no_enable="${7:-0}" local_link="${8:-}"
  local requested_tags="" dir conf hooks profiles_dir is_minimal=0 fallback_conf
  conf_name_is_valid "$name" || {
    log_err_t msg.profile_invalid_name "$name"
    return 1
  }
  pnix_profile_definition_dir "$name" > /dev/null && {
    log_err_t msg.profile_exists "$name"
    return 1
  }
  case "$desc" in *'"'*)
    log_err_t msg.profile_invalid_desc
    return 1
    ;;
  esac
  case "$tags" in *'"'*)
    log_err_t msg.profile_invalid_tags
    return 1
    ;;
  esac
  requested_tags="$tags"
  [ -n "$desc" ] || desc="Metapackage dependencies for ${name}"
  dir="$(pnix_profile_dir "$name")"
  conf="$(pnix_profile_conf "$name")"
  hooks="$(pnix_profile_hooks "$name")"
  profiles_dir="$(pnix_local_profiles_dir)"
  mkdir -p "$dir"

  if [ -n "$template" ] && [ -f "$template" ]; then
    cp "$template" "$conf"
  elif template="$(pnix_profile_template "${PNIX_DISTRO}" "$variant")"; then
    cp "$template" "$conf"
  else
    fallback_conf='NAME="__NAME__"
VERSION="1.0_1"
DESC="Metapackage dependencies for __NAME__"
DEPS="
"
TAGS="pkg"
MAINTAINER="pnix <pnix@localhost>"
HOMEPAGE="https://github.com/Dringaling/pnix"
LICENSE="CC0-1.0"
LONG_DESC="
Metapackage managed by pnix.
"
FORCE="true"
'
    printf '%s' "${fallback_conf//__NAME__/$name}" > "$conf"
  fi

  if [ "$variant" = "minimal" ]; then
    is_minimal=1
  elif [ -n "$template" ]; then
    case "$(basename "$template")" in
      *-min.conf.template) is_minimal=1 ;;
    esac
  fi

  if [ -n "$requested_tags" ]; then
    tags="${requested_tags//,/ }"
  else
    tags="$(pnix_list_field "$conf" TAGS || true)"
    [ -n "$tags" ] || tags="pkg"
  fi
  _pnix_profile_set_field "$conf" NAME "$name"
  _pnix_profile_set_field "$conf" DESC "$desc"
  _pnix_profile_set_field "$conf" TAGS "$tags"
  if [ "$is_minimal" -eq 0 ]; then
    pnix_profile_localize_template "$conf" conf "${PNIX_DISTRO}"
  fi

  pnix_profile_create_hooks "$name" "$hooks" "$template" "$hooks_template" "$variant" || return 1

  if [ "$no_enable" -eq 0 ]; then
    mkdir -p "$profiles_dir"
    pnix_profile_link "$name" "$dir"
  fi
  if [ -n "$local_link" ]; then
    mkdir -p "$local_link"
    if [ ! -e "${local_link}/${name}" ] && [ ! -L "${local_link}/${name}" ]; then
      ln -sfn "$dir" "${local_link}/${name}"
    fi
  fi
  return 0
}

# Prompt to install a profile after creation, update, or editing.
# Usage: pnix_profile_prompt_install [--yes] <name> [skip_msg_key=msg.init_not_enabled]
# Returns 0 when skipped or installed, 1 when install fails.
pnix_profile_prompt_install() {
  local assume_yes=0 name skip_msg install_bin
  if [ "${1:-}" = "--yes" ]; then
    assume_yes=1
    shift
  fi
  name="${1:-}"
  skip_msg="${2:-msg.init_not_enabled}"
  [ -n "$name" ] || return 0
  if [ "$assume_yes" -eq 0 ]; then
    if ! pnix_is_interactive; then
      log_info_t "$skip_msg" "$name"
      return 0
    fi
    if ! pnix_ui_confirm --default no \
      --prompt "$(pnix_msg msg.profile_install_now "$name")"; then
      log_info_t "$skip_msg" "$name"
      return 0
    fi
  fi
  install_bin="${PNIX_INSTALL_BIN:-${PNIX_ROOT}/bin/pnix-install.sh}"
  if "$install_bin" -y "$name"; then
    return 0
  fi
  log_err_t msg.init_install_failed "$name"
  return 1
}

pnix_profile_read_deps() {
  local conf="${1:-}"
  [ -f "$conf" ] || return 1
  pnix_list_block "$conf" DEPS \
    | sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
    | awk 'NF'
}

# Extract and normalize PRE_DEP_PROFILES from a profile .conf.
# Strips # comments and blank lines, splits on whitespace, validates each name
# with conf_name_is_valid, and prints unique names in declaration order.
pnix_conf_pre_dep_profiles() {
  local conf="${1:-}" raw line tok
  local -a entries=()
  local -A seen=()
  [ -f "$conf" ] || return 1
  raw="$(pnix_conf_field "$conf" PRE_DEP_PROFILES || true)"
  [ -n "$raw" ] || return 0
  while IFS= read -r line; do
    line="${line%%#*}"
    for tok in $line; do
      [ -n "$tok" ] || continue
      if ! conf_name_is_valid "$tok"; then
        log_err_t msg.pre_dep_invalid "$tok" "$conf"
        return 1
      fi
      [ -n "${seen[$tok]:-}" ] && continue
      seen["$tok"]=1
      entries+=("$tok")
    done
  done <<< "$raw"
  if [ "${#entries[@]}" -gt 0 ]; then
    printf '%s\n' "${entries[@]}"
  fi
  return 0
}

pnix_profile_dep_name() {
  printf '%s\n' "${1:-}" | sed -E 's/[<>=].*$//'
}

_pnix_profile_dedup_tokens() {
  local token bare
  local -A seen=()
  while IFS= read -r token; do
    [ -n "$token" ] || continue
    bare="$(pnix_profile_dep_name "$token")"
    [ -n "${seen[$bare]:-}" ] && continue
    seen["$bare"]=1
    printf '%s\n' "$token"
  done | sort
}

pnix_profile_write_deps() {
  local conf="${1:-}" mode="${2:-replace}"
  shift 2 || true
  local tmp token bare newblock=""
  local -a new_tokens=()
  local -A seen=()
  [ -f "$conf" ] || return 1
  if [ "$mode" = "replace" ]; then
    for token in "$@"; do
      [ -n "$token" ] && new_tokens+=("$token")
    done
  else
    while IFS= read -r token; do
      [ -n "$token" ] || continue
      bare="$(pnix_profile_dep_name "$token")"
      seen["$bare"]=1
    done < <(pnix_profile_read_deps "$conf")
    for token in "$@"; do
      [ -n "$token" ] || continue
      bare="$(pnix_profile_dep_name "$token")"
      [ -n "${seen[$bare]:-}" ] && continue
      seen["$bare"]=1
      new_tokens+=("$token")
    done
  fi
  if [ "${#new_tokens[@]}" -gt 0 ]; then
    mapfile -t new_tokens < <(printf '%s\n' "${new_tokens[@]}" | _pnix_profile_dedup_tokens)
    newblock="$(printf '%s\n' "${new_tokens[@]}")"
  fi
  tmp="$(mktemp "${conf}.XXXXXX")"
  awk -v mode="$mode" -v newblock="$newblock" '
    function print_new(    i) {
      for (i = 1; i <= n; i++) if (new[i] != "") print "  " new[i]
    }
    BEGIN { n = split(newblock, new, "\n"); done = 0; inblock = 0 }
    {
      if (!inblock && $0 ~ /^DEPS="/) {
        if (mode == "replace") {
          print "DEPS=\""
          print_new()
          print "\""
          done = 1
          if ($0 !~ /^DEPS=".*"$/) inblock = 1
          next
        }
        if ($0 ~ /^DEPS=".*"$/) {
          line = $0
          sub(/^DEPS="/, "", line)
          sub(/"$/, "", line)
          print "DEPS=\""
          if (line != "") print "  " line
          print_new()
          print "\""
          done = 1
          next
        }
        print
        inblock = 1
        next
      }
      if (inblock) {
        if ($0 ~ /^"/) {
          if (mode != "replace") {
            print_new()
            print
            done = 1
          }
          inblock = 0
          next
        }
        if (mode != "replace") print
        next
      }
      print
    }
    END {
      if (!done) {
        print "DEPS=\""
        print_new()
        print "\""
      }
    }
  ' "$conf" > "$tmp"
  if ! bash -n "$tmp" 2> /dev/null; then
    rm -f "$tmp"
    log_err_t msg.profile_bad_deps "$conf"
    return 1
  fi
  mv "$tmp" "$conf"
  return 0
}

pnix_profile_normalize_repos() {
  local raw line tok
  local -A seen=()
  for raw in "$@"; do
    [ -n "$raw" ] || continue
    while IFS= read -r line; do
      line="${line%%#*}"
      line="${line//,/ }"
      for tok in $line; do
        tok="${tok#repository=}"
        while [ "${#tok}" -gt 1 ] && [[ "$tok" == */ ]]; do
          tok="${tok%/}"
        done
        [ -n "$tok" ] || continue
        [ -n "${seen[$tok]:-}" ] && continue
        seen["$tok"]=1
        printf '%s\n' "$tok"
      done
    done <<< "$raw"
  done
}

pnix_profile_read_repos() {
  local conf="${1:-}" raw=""
  [ -f "$conf" ] || return 1
  if declare -F pnix_list_block > /dev/null 2>&1; then
    raw="$(pnix_list_block "$conf" REPOS || true)"
  else
    raw="$(awk '
      /^REPOS="/ {
        sub(/^REPOS="/, "")
        if (/"$/) { sub(/"$/, ""); print; next }
        inblock = 1; print; next
      }
      inblock {
        if (/^"/) { inblock = 0; next }
        print
      }
    ' "$conf")"
  fi
  [ -n "$raw" ] && pnix_profile_normalize_repos "$raw"
  return 0
}

pnix_profile_write_repos() {
  local conf="${1:-}" mode="${2:-merge}"
  shift 2 || true
  local tmp repo_val="" warn_val="" has_active_warn=0
  local -a existing=() combined=() new_repos=()
  [ -f "$conf" ] || return 1
  if [ "$mode" = "merge" ]; then
    mapfile -t existing < <(pnix_profile_read_repos "$conf")
    combined=("${existing[@]}" "$@")
  else
    combined=("$@")
  fi
  if [ "${#combined[@]}" -gt 0 ]; then
    mapfile -t new_repos < <(pnix_profile_normalize_repos "${combined[@]}")
  fi
  if [ "${#new_repos[@]}" -gt 0 ]; then
    repo_val="$(printf '%s ' "${new_repos[@]}")"
    repo_val="${repo_val% }"
    if awk '
      /^WARNING="/ {
        v = $0
        sub(/^WARNING="/, "", v)
        sub(/"$/, "", v)
        if (v != "") { found = 1; exit 0 }
      }
      END { exit !found }
    ' "$conf"; then
      has_active_warn=1
    else
      warn_val="$(pnix_msg msg.profile_third_party_repo_warning)"
    fi
  fi

  tmp="$(mktemp "${conf}.XXXXXX")"
  awk -v repo_val="$repo_val" -v warn_val="$warn_val" -v has_warn="$has_active_warn" '
    function print_repos() {
      if (repo_val == "") {
        print "REPOS=\"\""
      } else {
        print "REPOS=\"" repo_val "\""
      }
      repos_done = 1
    }
    BEGIN { repos_done = 0; warn_done = (warn_val == "" || has_warn == 1); in_repos = 0 }
    {
      if (!in_repos && $0 ~ /^REPOS="/) {
        print_repos()
        if ($0 !~ /^REPOS=".*"$/) in_repos = 1
        next
      }
      if (in_repos) {
        if ($0 ~ /^"/) in_repos = 0
        next
      }
      if (!repos_done && $0 ~ /^#[[:space:]]*REPOS=/) {
        print_repos()
        next
      }
      if (!warn_done && $0 ~ /^#[[:space:]]*WARNING=/) {
        print "WARNING=\"" warn_val "\""
        warn_done = 1
        next
      }
      print
    }
    END {
      if (!repos_done) print_repos()
      if (!warn_done) print "WARNING=\"" warn_val "\""
    }
  ' "$conf" > "$tmp"
  if ! bash -n "$tmp" 2> /dev/null; then
    rm -f "$tmp"
    log_err_t msg.profile_bad_deps "$conf"
    return 1
  fi
  mv "$tmp" "$conf"
  return 0
}

pnix_profile_resolve_writable() {
  local name="${1:-}" conf
  conf="$(pnix_resolve_conf "$name" 2> /dev/null || true)"
  [ -n "$conf" ] || return 1
  if pnix_profile_is_local "$conf"; then
    printf '%s\n' "$conf"
    return 0
  fi
  if pnix_profile_is_upstream "$conf"; then
    pnix_profile_fork "$name"
    return
  fi
  return 1
}

pnix_profile_apply() {
  local mode="${1:-merge}" name="${2:-}"
  shift 2 || true
  local conf tmp
  conf="$(pnix_profile_resolve_writable "$name")" || {
    log_err_t msg.profile_not_writable "$name"
    return 1
  }
  tmp="$(mktemp "${conf}.new.XXXXXX")"
  cp -p "$conf" "$tmp"
  if ! pnix_profile_write_deps "$tmp" "$mode" "$@"; then
    rm -f "$tmp"
    return 1
  fi
  if [ "${PNIX_APPLY_HAS_REPOS:-0}" = "1" ]; then
    local -a apply_repos=()
    if [ -n "${PNIX_APPLY_REPOS:-}" ]; then
      mapfile -t apply_repos < <(pnix_profile_normalize_repos "$PNIX_APPLY_REPOS")
    fi
    if ! pnix_profile_write_repos "$tmp" "$mode" "${apply_repos[@]}"; then
      rm -f "$tmp"
      return 1
    fi
  fi
  if diff -q "$conf" "$tmp" > /dev/null 2>&1; then
    rm -f "$tmp"
    log_info_t msg.profile_no_change
    return 0
  fi
  log_info_t msg.profile_diff_header "$conf"
  diff -u --label "a/$(basename "$conf")" --label "b/$(basename "$conf")" "$conf" "$tmp" || true
  if [ "${PNIX_APPLY_DRY_RUN:-0}" = "1" ]; then
    rm -f "$tmp"
    return 0
  fi
  if [ "${PNIX_APPLY_YES:-0}" != "1" ]; then
    pnix_ui_confirm --default no --prompt "$(pnix_msg msg.profile_apply_confirm "$name")" || {
      rm -f "$tmp"
      return 1
    }
  fi
  if [ "${PNIX_APPLY_NO_BACKUP:-0}" != "1" ]; then
    cp -p "$conf" "${conf}.bak" && log_info_t msg.profile_backup "${conf}.bak"
  fi
  mv "$tmp" "$conf"
  log_info_t msg.profile_updated "$conf"
  return 0
}
