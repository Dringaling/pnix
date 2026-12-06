#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/list.sh - Backend-neutral discovery of profiles and templates.
#
# This file is sourced by bin/pnix-list.sh. It only reads files: it must not
# source a profile (a community .conf is Bash and can run arbitrary code).

pnix_list_trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

# Read a simple KEY=value field without executing the profile.
pnix_list_field() {
  local file="$1" key="$2" line value
  line="$(grep -m1 -E "^[[:space:]]*${key}[[:space:]]*=" "$file" 2> /dev/null || true)"
  [ -n "$line" ] || return 1
  value="${line#*=}"
  value="$(pnix_list_trim "$value")"
  value="${value%\"}"
  value="${value#\"}"
  value="${value%\'}"
  value="${value#\'}"
  printf '%s' "$value"
}

# Print the lines of a multi-line VAR="..." block without executing the file.
pnix_list_block() {
  local file="$1" key="$2"
  awk -v var="$key" '
    BEGIN { inblock = 0 }
    !inblock {
      if ($0 ~ "^[[:space:]]*" var "[[:space:]]*=") {
        line = $0
        sub("^[^=]*=[[:space:]]*", "", line)
        if (line ~ /^"/) {
          sub(/^"/, "", line)
          if (line ~ /"/) {
            sub(/".*$/, "", line)
            print line
            exit
          }
          print line
          inblock = 1
        } else {
          print line
          exit
        }
      }
      next
    }
    {
      if ($0 ~ /"/) {
        sub(/".*$/, "", $0)
        print $0
        exit
      }
      print
    }
  ' "$file"
}

pnix_list_meta() {
  local conf="$1" name version desc
  name="$(pnix_list_field "$conf" NAME || true)"
  version="$(pnix_list_field "$conf" VERSION || true)"
  desc="$(pnix_list_field "$conf" DESC || true)"
  printf '%s\t%s\t%s\n' "${name:-}" "${version:-}" "${desc:-}"
}

pnix_list_dep_count() {
  local conf="$1" count
  count="$(
    pnix_list_block "$conf" DEPS \
      | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
      | wc -w
  )"
  printf '%s' "${count:-0}"
}

pnix_list_matches() {
  local name="$1" path="$2" conf="$3" query="$4" word lower_name lower_query
  [ -n "$query" ] || return 0
  lower_name="${name,,}"
  for word in $query; do
    lower_query="${word,,}"
    case "$lower_name" in
      *"$lower_query"*) continue ;;
    esac
    case "${path,,}" in
      *"$lower_query"*) continue ;;
    esac
    grep -Fqi -- "$word" "$conf" 2> /dev/null && continue
    return 1
  done
  return 0
}

# Print source<TAB>name<TAB>path<TAB>conf rows.
# Usage: pnix_list_entries <distro> <source_filter> <include_all> <query>
pnix_list_entries() {
  local distro="$1" source_filter="$2" include_all="$3" query="$4"
  local local_root profiles cached_local cached_upstream templates unused
  local entry conf name
  local -A seen=()
  local -a rows=()

  local_root="$(pnix_local_profiles_root)"
  profiles="${local_root}/profiles/${distro}"
  cached_local="${local_root}/cached_profiles/${distro}"
  cached_upstream="${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/cached_profiles/${distro}"
  templates="${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/templates/${distro}"
  unused="${local_root}/unused/${distro}"

  add_row() {
    local src="$1" entry_path="$2" conf_path="$3" row_name="$4" rank=9
    if [ "$source_filter" = "available" ]; then
      case "$src" in
        unused | template) return 0 ;;
      esac
    elif [ "$source_filter" != "all" ] && [ "$source_filter" != "$src" ]; then
      return 0
    fi
    if [ "$include_all" -ne 1 ] && [ -n "${seen[$row_name]:-}" ]; then
      return 0
    fi
    if ! pnix_list_matches "$row_name" "$entry_path" "$conf_path" "$query"; then
      return 0
    fi
    case "$src" in
      local) rank=1 ;;
      cached) rank=2 ;;
      enabled) rank=3 ;;
      template) rank=4 ;;
      unused) rank=5 ;;
    esac
    seen["$row_name"]=1
    rows+=("${rank}"$'\t'"${src}"$'\t'"${row_name}"$'\t'"${entry_path}"$'\t'"${conf_path}")
  }

  shopt -s nullglob
  for entry in "$profiles"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    conf="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
    name="$(pnix_conf_stem "$conf")"
    add_row enabled "$entry" "$conf" "$name"
  done
  for entry in "$cached_local"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    conf="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
    name="$(pnix_conf_stem "$conf")"
    add_row local "$entry" "$conf" "$name"
  done
  for entry in "$cached_upstream"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    conf="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
    name="$(pnix_conf_stem "$conf")"
    add_row cached "$entry" "$conf" "$name"
  done
  for entry in "$templates"/*.conf.template; do
    [ -f "$entry" ] || continue
    name="$(basename "$entry")"
    name="${name%.conf.template}"
    add_row template "$entry" "$entry" "$name"
  done
  for entry in "$unused"/*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    conf="$(pnix_entry_conf "$entry" 2> /dev/null)" || continue
    name="$(pnix_conf_stem "$conf")"
    add_row unused "$entry" "$conf" "$name"
  done
  shopt -u nullglob

  if [ ${#rows[@]} -gt 0 ]; then
    printf '%s\n' "${rows[@]}" | sort -t $'\t' -k1,1n -k3,3 | cut -f2-
  fi
}

# Print the local profile directory (or flat .conf) in local/cached_profiles/
# when the profile has a writable local definition. Returns 1 for upstream-only.
pnix_list_local_unit() {
  local name="${1:-}" cached_dir
  [ -n "$name" ] || return 1
  cached_dir="$(pnix_local_cached_dir)"
  if [ -d "${cached_dir}/${name}" ] && [ ! -L "${cached_dir}/${name}" ]; then
    printf '%s\n' "${cached_dir}/${name}"
    return 0
  fi
  if [ -f "${cached_dir}/${name}.conf" ] && [ ! -L "${cached_dir}/${name}.conf" ]; then
    printf '%s\n' "${cached_dir}/${name}.conf"
    return 0
  fi
  return 1
}

# Safely move a local profile directory or .conf into local/unused/<distro>/,
# refusing anything outside local/ and appending a unique suffix on collision.
pnix_list_archive_local() {
  local src="${1:-}" local_root unused_dir base stem ext dest suffix
  [ -n "$src" ] && [ -e "$src" ] || return 1
  local_root="$(pnix_local_profiles_root)"
  case "$src" in
    "${local_root}"/*) ;;
    *)
      log_err_t msg.refusing_to_archive_upstream "$src"
      return 1
      ;;
  esac
  unused_dir="$(pnix_local_unused_dir)"
  mkdir -p "$unused_dir"
  base="$(basename "$src")"
  stem="$base"
  ext=""
  case "$base" in
    *.conf)
      stem="${base%.conf}"
      ext=".conf"
      ;;
  esac
  dest="${unused_dir}/${base}"
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    suffix="$(date +%s)-$$"
    dest="${unused_dir}/${stem}.${suffix}${ext}"
    while [ -e "$dest" ] || [ -L "$dest" ]; do
      suffix="${suffix}-x"
      dest="${unused_dir}/${stem}.${suffix}${ext}"
    done
  fi
  mv "$src" "$dest"
  log_info_t msg.list_archived_local "$dest"
}

# Print rows for one dependency field: source<TAB>package<TAB>reason.
pnix_list_dep_rows() {
  local conf="$1" key="$2" source_label="$3" stage=1 comment="" line pkg reason
  while IFS= read -r line; do
    line="$(pnix_list_trim "$line")"
    [ -n "$line" ] || continue
    case "$line" in
      \#*)
        comment="$(pnix_list_trim "${line#\#}")"
        continue
        ;;
      ---)
        stage=$((stage + 1))
        continue
        ;;
    esac
    pkg="$line"
    reason="$comment"
    case "$pkg" in
      *' #'*)
        reason="$(pnix_list_trim "${pkg#*#}")"
        pkg="$(pnix_list_trim "${pkg%%#*}")"
        ;;
    esac
    [ -n "$pkg" ] || continue
    if [ "$key" = "PRE_DEPS" ]; then
      printf '%s\t%s\t%s\n' "PRE_DEPS[$stage]" "$pkg" "$reason"
    else
      printf '%s\t%s\t%s\n' "$source_label" "$pkg" "$reason"
    fi
    comment=""
  done < <(pnix_list_block "$conf" "$key")
}

pnix_list_inline_hooks() {
  local conf="$1"
  awk '
    /^[[:space:]]*(pre_install|post_install|pre_remove|post_remove|pre_upgrade|post_upgrade|final_cleanup)[[:space:]]*\(\)/ { print_block = 1 }
    print_block { print }
    print_block && /^}/ { print_block = 0 }
  ' "$conf"
}

# Return 0 when a file defines the hook function.
pnix_list_hook_defined() {
  local file="$1" hook="$2"
  [ -f "$file" ] || return 1
  grep -Eq "^[[:space:]]*${hook}[[:space:]]*\(\)" "$file"
}

# Print the full detail view for one entry. Never executes the profile/hooks.
pnix_list_details() {
  local distro="$1" target="$2" source_filter="$3" include_all="$4"
  local line source name path conf version desc warning config_paths notes
  local -a rows=() exact=()
  while IFS=$'\t' read -r source name path conf; do
    [ -n "$name" ] || continue
    rows+=("$source"$'\t'"$name"$'\t'"$path"$'\t'"$conf")
    if [ "$name" = "$target" ]; then
      exact+=("$source"$'\t'"$name"$'\t'"$path"$'\t'"$conf")
    fi
  done < <(pnix_list_entries "$distro" "$source_filter" "$include_all" "$target")

  if [ ${#rows[@]} -eq 0 ] && [ "$source_filter" = "available" ]; then
    while IFS=$'\t' read -r source name path conf; do
      [ -n "$name" ] || continue
      rows+=("$source"$'\t'"$name"$'\t'"$path"$'\t'"$conf")
      if [ "$name" = "$target" ]; then
        exact+=("$source"$'\t'"$name"$'\t'"$path"$'\t'"$conf")
      fi
    done < <(pnix_list_entries "$distro" template "$include_all" "$target")
  fi

  if [ ${#exact[@]} -eq 1 ]; then
    rows=("${exact[0]}")
  elif [ ${#exact[@]} -gt 1 ]; then
    log_err_t msg.list_ambiguous "$target" "${exact[*]}"
    return 1
  elif [ ${#rows[@]} -eq 0 ]; then
    log_err_t msg.list_no_results "$target"
    return 1
  elif [ ${#rows[@]} -gt 1 ]; then
    log_err_t msg.list_ambiguous "$target" "${rows[*]}"
    return 1
  fi

  IFS=$'\t' read -r source name path conf <<< "${rows[0]}"
  version="$(pnix_list_field "$conf" VERSION || true)"
  desc="$(pnix_list_field "$conf" DESC || true)"

  pnix_msg msg.list_detail_profile "$name"
  pnix_msg msg.list_detail_source "$source"
  pnix_msg msg.list_detail_path "$(readlink -f "$conf" 2> /dev/null || printf '%s' "$conf")"
  [ -n "$version" ] && pnix_msg msg.list_detail_version "$version"
  [ -n "$desc" ] && pnix_msg msg.list_detail_desc "$desc"

  if [ "$source" = "template" ]; then
    printf '\n'
    log_info_t msg.list_template_hint "$name"
    return 0
  fi

  pnix_msg msg.list_detail_install "$name"
  pnix_msg msg.list_detail_remove "$name"

  warning="$(pnix_list_block "$conf" WARNING || true)"
  if [ -n "${warning//[[:space:]]/}" ]; then
    printf '\n%s\n' "$(pnix_msg msg.list_detail_warning)"
    while IFS= read -r line; do
      [ -n "$line" ] && printf '  %s\n' "$line"
    done <<< "$warning"
  fi

  local repos
  repos="$(pnix_list_block "$conf" REPOS || true)"
  if [ -n "${repos//[[:space:]]/}" ]; then
    printf '\n%s\n' "$(pnix_msg msg.list_detail_repos)"
    while IFS= read -r line; do
      [ -n "$line" ] && printf '  %s\n' "$line"
    done <<< "$repos"
  fi

  printf '\n%s\n' "$(pnix_msg msg.list_detail_deps)"
  printf '  %-12s %-24s %s\n' "SOURCE" "PACKAGE" "REASON"
  {
    pnix_list_dep_rows "$conf" DEPS "DEPS"
    pnix_list_dep_rows "$conf" PRE_DEPS "PRE_DEPS"
    pnix_list_dep_rows "$conf" SRC_DEPS "SRC_DEPS"
    pnix_list_dep_rows "$conf" NIX_INSTALLABLES "NIX"
  } | while IFS=$'\t' read -r source name reason; do
    [ -n "$name" ] || continue
    printf '  %-12s %-24s %s\n' "$source" "$name" "$reason"
  done

  config_paths="$(pnix_config_paths "$conf")"
  notes="$(pnix_profile_notes "$conf")"
  if [ -n "$config_paths" ]; then
    printf '\n%s\n' "$(pnix_msg msg.list_detail_config_paths)"
    printf '%s\n' "$config_paths" | sed 's/^/  /'
  fi
  if [ -n "$notes" ]; then
    printf '\n%s\n' "$(pnix_msg msg.list_detail_notes)"
    printf '%s\n' "$notes" | sed 's/^/  /'
  fi

  local hooks hooks_setting hooks_disable hook state
  hooks="$(pnix_conf_hooks "$conf")"
  hooks_setting="$(pnix_list_field "$conf" HOOKS || true)"
  hooks_disable="$(pnix_list_field "$conf" HOOKS_DISABLE || true)"
  printf '\n%s\n' "$(pnix_msg msg.list_detail_hooks)"
  printf '  HOOKS=%s\n' "${hooks_setting:-true (default)}"
  printf '  %s\n' "$(pnix_msg msg.list_hooks_disable "${hooks_disable:-(none)}")"
  if ! pnix_hooks_enabled "$hooks_setting"; then
    pnix_msg msg.list_detail_hooks_disabled
  fi
  for hook in pre_install post_install pre_remove post_remove pre_upgrade post_upgrade final_cleanup; do
    if pnix_list_hook_defined "$hooks" "$hook" || pnix_list_hook_defined "$conf" "$hook"; then
      if HOOKS_DISABLE="$hooks_disable" pnix_hook_disabled "$hook"; then
        state="$(pnix_msg msg.list_hook_disabled_by_list)"
      else
        state="$(pnix_msg msg.list_hook_enabled)"
      fi
    else
      state="$(pnix_msg msg.list_hook_not_defined)"
    fi
    printf '  %-15s %s\n' "$hook" "$state"
  done
  if [ -f "$hooks" ]; then
    printf '  %s\n' "$(pnix_msg msg.list_hook_install)"
    printf '  %s\n' "$(pnix_msg msg.list_hook_remove)"
    printf '  --- %s ---\n' "$hooks"
    sed 's/^/  /' "$hooks"
    printf '  --- end hooks ---\n'
    printf '\n'
    pnix_msg msg.list_hooks_safety
  elif pnix_conf_has_inline_hooks "$conf"; then
    printf '  %s\n' "$(pnix_msg msg.list_hook_install)"
    printf '  %s\n' "$(pnix_msg msg.list_hook_remove)"
    printf '  --- inline hooks in %s ---\n' "$conf"
    pnix_list_inline_hooks "$conf" | sed 's/^/  /'
    printf '  --- end hooks ---\n'
    printf '\n'
    pnix_msg msg.list_hooks_safety
  else
    pnix_msg msg.list_no_hooks
  fi
}

pnix_list_table() {
  local distro="$1" source_filter="$2" include_all="$3" query="$4" long="$5" names="$6"
  local source name path conf version deps desc count=0
  while IFS=$'\t' read -r source name path conf; do
    [ -n "$name" ] || continue
    count=$((count + 1))
    if [ "$names" -eq 1 ]; then
      printf '%s\n' "$name"
      continue
    fi
    IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
    deps="$(pnix_list_dep_count "$conf")"
    if [ "$long" -eq 1 ]; then
      printf '%-24s %-10s %-10s %-6s %-40s %s\n' \
        "$name" "$source" "${version:--}" "${deps:--}" "${desc:--}" "$conf"
    else
      printf '%-24s %-10s %-10s %-6s %-40s\n' \
        "$name" "$source" "${version:--}" "${deps:--}" "${desc:--}"
    fi
  done < <(pnix_list_entries "$distro" "$source_filter" "$include_all" "$query")

  if [ "$count" -eq 0 ] && [ -n "$query" ]; then
    log_err_t msg.list_no_results "$query"
    return 1
  fi
  return 0
}

# ------------------------------------------------------------------------------
# Unified rows (profiles + installed packages) shared by every pnix-list mode.
# ------------------------------------------------------------------------------

# Print installed rows from the backend driver:
# pkg<TAB>profile<TAB>token<TAB>owner_uid<TAB>owner_user<TAB>status
# Returns 1 when the backend list driver is unavailable.
pnix_list_installed_tsv() {
  local driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND:-}/${PNIX_BACKEND:-}ix-list.sh"
  [ -x "$driver" ] || return 1
  "$driver" --tsv --all-tokens 2> /dev/null
}

# Print the snapshot state of an installed profile: valid, missing or corrupted.
pnix_list_snapshot_state() {
  local profile="${1:-}" root dir
  root="$(pnix_state_distro_dir 2> /dev/null || true)"
  dir="${root}/installed/${profile}"
  if [ -z "$root" ] || [ ! -d "$dir" ]; then
    printf 'missing\n'
  elif pnix_snapshot_validate "$dir" > /dev/null 2>&1; then
    printf 'valid\n'
  else
    printf 'corrupted\n'
  fi
}

# Return 0 when an installed package's .meta records a different UID than the
# current user (Cases C and D in the ownership matrix).
_pnix_list_pkg_is_other_user() {
  local uid="${1:-}" cur_uid="${2:-}"
  [ -n "$uid" ] && [ "$uid" != "-" ] && [ -n "$cur_uid" ] && [ "$uid" != "$cur_uid" ]
}

# Match a multi-word case-insensitive query against an installed package row
# (profile name, full package name, token, status, or readable .conf file).
_pnix_list_pkg_matches_query() {
  local query="$1" haystack="$2" conf="${3:-}" word lower_hay lower_word
  [ -n "$query" ] || return 0
  lower_hay="${haystack,,}"
  for word in $query; do
    lower_word="${word,,}"
    case "$lower_hay" in
      *"$lower_word"*) continue ;;
    esac
    if [ -n "$conf" ] && [ "$conf" != "-" ] && [ -f "$conf" ] \
      && grep -Fqi -- "$word" "$conf" 2> /dev/null; then
      continue
    fi
    return 1
  done
  return 0
}

# Print the registration state of a row based on .meta and snapshot validity:
#   yes     - both .meta and a valid snapshot exist
#   no-meta - valid snapshot exists, .meta is missing
#   no-snap - .meta exists, snapshot is missing or corrupted
#   no      - both .meta and a valid snapshot are missing
#   -       - uninstalled profile or another user's package (Cases C & D)
pnix_list_registered_state() {
  local pkg="${1:-}" profile="${2:-}" status="${3:-}" uid="${4:-}"
  local has_meta=0 has_snap=0 meta_file
  if [ -z "$pkg" ] || [ "$pkg" = "-" ]; then
    printf '%s\n' '-'
    return 0
  fi
  case "$status" in
    other-user:*)
      printf '%s\n' '-'
      return 0
      ;;
  esac
  if [ -n "$uid" ] && [ "$uid" != "-" ]; then
    has_meta=1
  else
    meta_file="$(pnix_pkg_meta_file "$pkg" 2> /dev/null || true)"
    [ -n "$meta_file" ] && [ -f "$meta_file" ] && has_meta=1
  fi
  [ "$(pnix_list_snapshot_state "$profile")" = "valid" ] && has_snap=1
  if [ "$has_meta" -eq 1 ] && [ "$has_snap" -eq 1 ]; then
    printf 'yes\n'
  elif [ "$has_meta" -eq 0 ] && [ "$has_snap" -eq 1 ]; then
    printf 'no-meta\n'
  elif [ "$has_meta" -eq 1 ] && [ "$has_snap" -eq 0 ]; then
    printf 'no-snap\n'
  else
    printf 'no\n'
  fi
}

# Print unified rows (12 non-empty TAB fields, "-" marks empty):
#   source status registered name token version deps desc conf pkg owner_uid owner_user
# Usage: pnix_list_unified_rows <distro> <source_filter> <include_all> <query> <mode>
# Ownership matrix (A-F):
#   A: same UID + cur_tok    -> always shown, merges with .conf (STATUS=installed)
#   F: no .meta + cur_tok    -> always shown, merges with .conf (STATUS=installed)
#   B: same UID + other tok  -> always shown as separate row (STATUS=old-token)
#   E: no .meta + other tok  -> always shown as separate row (STATUS=legacy-token)
#   C: other UID + other tok -> hidden in default/--installed; read-only in --all-tokens
#   D: other UID + cur_tok   -> hidden in default/--installed; read-only in --all-tokens
pnix_list_unified_rows() {
  local distro="$1" source_filter="$2" include_all="$3" query="${4:-}" mode="${5:-available}"
  local cur_tok cur_uid src name path conf version desc deps pkg exp tok st uid user profile
  local status reg token group key snap seq=0 lname row_src resolved
  local -A inst_st=() inst_tok=() inst_uid=() inst_user=() inst_prof=() matched=()
  local -a inst_list=() lines=()

  cur_tok="$(pnix_token 2> /dev/null || true)"
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  while IFS=$'\t' read -r pkg profile tok uid user st; do
    [ -n "$pkg" ] && [ -n "$st" ] || continue
    inst_list+=("$pkg")
    inst_st[$pkg]="$st"
    inst_tok[$pkg]="${tok:--}"
    inst_uid[$pkg]="${uid:--}"
    inst_user[$pkg]="${user:--}"
    inst_prof[$pkg]="${profile:--}"
  done < <(pnix_list_installed_tsv || true)

  # Count only other-user packages (Cases C and D) hidden from default/--installed.
  PNIX_LIST_FOREIGN_COUNT=0
  for pkg in "${inst_list[@]}"; do
    if _pnix_list_pkg_is_other_user "${inst_uid[$pkg]:--}" "$cur_uid"; then
      PNIX_LIST_FOREIGN_COUNT=$((PNIX_LIST_FOREIGN_COUNT + 1))
    fi
  done

  _pnix_list_clean() {
    local v="${1//$'\t'/ }"
    v="${v//$'\n'/ }"
    printf '%s' "${v:--}"
  }

  while IFS=$'\t' read -r src name path conf; do
    [ -n "$name" ] || continue
    pkg="-"
    status="-"
    token="-"
    uid="-"
    user="-"
    if [ -n "$cur_tok" ] && exp="$(pnix_pkg_name "$name" "$cur_tok" 2> /dev/null)" \
      && [ -n "${inst_st[$exp]:-}" ] \
      && ! _pnix_list_pkg_is_other_user "${inst_uid[$exp]:--}" "$cur_uid"; then
      pkg="$exp"
      status="${inst_st[$exp]}"
      token="$cur_tok"
      uid="${inst_uid[$exp]}"
      user="${inst_user[$exp]}"
      matched[$exp]=1
    fi
    if [ "$mode" != "available" ] && [ "$pkg" = "-" ]; then
      continue
    fi
    IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
    deps="$(pnix_list_dep_count "$conf")"
    reg="$(pnix_list_registered_state "$pkg" "$name" "$status" "$uid")"
    seq=$((seq + 1))
    key="$(printf '%06d' "$seq")"
    group=0
    [ "$mode" = "available" ] || key="${name,,}"
    lines+=("${group}"$'\t'"${key}"$'\t'"$(_pnix_list_clean "$src")"$'\t'"$(_pnix_list_clean "$status")"$'\t'"$(_pnix_list_clean "$reg")"$'\t'"$(_pnix_list_clean "$name")"$'\t'"$(_pnix_list_clean "$token")"$'\t'"$(_pnix_list_clean "$version")"$'\t'"$(_pnix_list_clean "$deps")"$'\t'"$(_pnix_list_clean "$desc")"$'\t'"$(_pnix_list_clean "$conf")"$'\t'"$(_pnix_list_clean "$pkg")"$'\t'"$(_pnix_list_clean "$uid")"$'\t'"$(_pnix_list_clean "$user")")
  done < <(pnix_list_entries "$distro" "$source_filter" "$include_all" "$query")

  # Installed packages not merged into a current-token .conf row:
  #   group 1: A/F orphans (cur_tok, no .conf)
  #   group 2: B/E packages (old-token / legacy-token, always visible)
  #   group 3: C/D packages (other-user, visible only in --all-tokens as read-only)
  local extras_ok=0
  case "$mode" in
    available)
      case "$source_filter" in available | all) extras_ok=1 ;; esac
      ;;
    *) extras_ok=1 ;;
  esac
  if [ "$extras_ok" -eq 1 ]; then
    for pkg in "${inst_list[@]}"; do
      [ -z "${matched[$pkg]:-}" ] || continue
      tok="${inst_tok[$pkg]}"
      profile="${inst_prof[$pkg]}"
      [ "$profile" != "-" ] || profile="$pkg"
      uid="${inst_uid[$pkg]}"
      user="${inst_user[$pkg]}"
      row_src="orphan"
      conf="-"
      version="?"
      desc="-"
      deps="-"

      if _pnix_list_pkg_is_other_user "$uid" "$cur_uid"; then
        [ "$mode" = "all-tokens" ] || continue
        group=3
        status="other-user:${user}(${uid})"
      elif [ -n "$cur_tok" ] && [ "$tok" = "$cur_tok" ]; then
        group=1
        status="${inst_st[$pkg]}"
        snap="$(pnix_state_distro_dir 2> /dev/null || true)/installed/${profile}/${profile}.conf"
        if [ -f "$snap" ]; then
          conf="$snap"
          IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
          deps="$(pnix_list_dep_count "$conf")"
        fi
      else
        group=2
        if [ "$uid" != "-" ]; then
          status="old-token"
        else
          status="legacy-token"
        fi
        resolved="$(pnix_resolve_conf "$profile" 2> /dev/null || true)"
        if [ -n "$resolved" ] && [ -f "$resolved" ]; then
          conf="$resolved"
          if pnix_list_local_unit "$profile" > /dev/null 2>&1; then
            row_src="local"
          else
            row_src="cached"
          fi
          IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
          deps="$(pnix_list_dep_count "$conf")"
        else
          snap="$(pnix_state_distro_dir 2> /dev/null || true)/installed/${profile}/${profile}.conf"
          if [ -f "$snap" ]; then
            conf="$snap"
            IFS=$'\t' read -r _ version desc <<< "$(pnix_list_meta "$conf")"
            deps="$(pnix_list_dep_count "$conf")"
          fi
        fi
      fi

      reg="$(pnix_list_registered_state "$pkg" "$profile" "$status" "$uid")"
      if ! _pnix_list_pkg_matches_query "$query" "$profile $pkg $tok $status $reg $row_src" "$conf"; then
        continue
      fi
      lname="${profile,,}"
      lines+=("${group}"$'\t'"${lname}"$'\t'"$(_pnix_list_clean "$row_src")"$'\t'"$(_pnix_list_clean "$status")"$'\t'"$(_pnix_list_clean "$reg")"$'\t'"$(_pnix_list_clean "$profile")"$'\t'"$(_pnix_list_clean "$tok")"$'\t'"$(_pnix_list_clean "$version")"$'\t'"$(_pnix_list_clean "$deps")"$'\t'"$(_pnix_list_clean "$desc")"$'\t'"$(_pnix_list_clean "$conf")"$'\t'"$(_pnix_list_clean "$pkg")"$'\t'"$(_pnix_list_clean "$uid")"$'\t'"$(_pnix_list_clean "$user")")
    done
  fi

  [ "${#lines[@]}" -gt 0 ] || return 0
  printf '%s\n' "${lines[@]}" | sort -t $'\t' -k1,1n -k2,2 | cut -f3-
}

# Format unified rows (stdin) as an aligned table.
# Usage: pnix_list_format_table <plain|tty> [long]
# plain: SOURCE STATUS REGISTERED NAME TOKEN VERSION DEPS DESC [PATH] with a 2-line header.
# tty:   SOURCE STATUS REGISTERED NAME TOKEN VERSION; first line is the header,
#        other lines are prefixed with "<index><TAB>" for the picker.
pnix_list_format_table() {
  local mode="${1:-plain}" long="${2:-0}"
  awk -F'\t' -v mode="$mode" -v long="$long" '
    BEGIN {
      split("SOURCE STATUS REGISTERED NAME TOKEN VERSION DEPS DESC PATH", H, " ")
      ncol = (mode == "tty") ? 6 : (long == 1 ? 9 : 8)
      for (c = 1; c <= ncol; c++) W[c] = length(H[c])
    }
    {
      n = NR
      for (c = 1; c <= ncol; c++) {
        v = (c == 9) ? $9 : $c
        if (v == "") v = "-"
        R[n, c] = v
        if (length(v) > W[c]) W[c] = length(v)
      }
    }
    function line(vals, last,   c, out, pad) {
      out = ""
      for (c = 1; c <= last; c++) {
        if (c < last) out = out sprintf("%-" W[c] "s  ", vals[c])
        else out = out vals[c]
      }
      return out
    }
    END {
      for (c = 1; c <= ncol; c++) { hv[c] = H[c]; dv[c] = "" }
      for (c = 1; c <= ncol; c++) { d = ""; for (k = 0; k < length(H[c]); k++) d = d "-"; dv[c] = d }
      print line(hv, ncol)
      if (mode != "tty") print line(dv, ncol)
      for (i = 1; i <= n; i++) {
        for (c = 1; c <= ncol; c++) rv[c] = R[i, c]
        if (mode == "tty") print i "\t" line(rv, ncol)
        else print line(rv, ncol)
      }
    }'
}

# Render the unified three-part preview for one row of PNIX_LIST_ROWS_FILE.
# Usage: pnix_list_preview_row <index>
pnix_list_preview_row() {
  local idx="${1:-}" file="${PNIX_LIST_ROWS_FILE:-}" row rule filter
  local src status reg name tok version deps desc conf pkg uid user
  local cur_tok state created installed_at distro meta_uid meta_user
  case "$idx" in '' | *[!0-9]*) return 1 ;; esac
  [ -f "$file" ] || return 1
  row="$(sed -n "${idx}p" "$file")"
  [ -n "$row" ] || return 1
  IFS=$'\t' read -r src status reg name tok version deps desc conf pkg uid user <<< "$row"
  rule='──────────────────────────────────────────────────'
  cur_tok="$(pnix_token 2> /dev/null || true)"

  # Part 1: metadata and state.
  if [ "$pkg" != "-" ]; then
    pnix_msg msg.list_installed_preview_package "$pkg"
  fi
  pnix_msg msg.list_installed_preview_profile "$name"
  pnix_msg msg.list_preview_source "$src"
  pnix_msg msg.list_preview_status "$status"
  [ "$reg" != "-" ] && pnix_msg msg.list_preview_registered "$reg"
  if [ "$tok" != "-" ]; then
    if [ -n "$cur_tok" ] && [ "$tok" = "$cur_tok" ]; then
      state="$(pnix_msg msg.list_installed_preview_token_current)"
    else
      state="$(pnix_msg msg.list_installed_preview_token_other)"
    fi
    pnix_msg msg.list_installed_preview_token "$tok" "$state"
  fi
  if [ "$pkg" != "-" ]; then
    meta_uid="$(pnix_pkg_meta_get "$pkg" OWNER_UID 2> /dev/null || true)"
    meta_user="$(pnix_pkg_meta_get "$pkg" OWNER_USER 2> /dev/null || true)"
    if [ -n "$meta_uid" ]; then
      pnix_msg msg.list_installed_preview_owner "${meta_user:-?}" "$meta_uid"
    else
      pnix_msg msg.list_installed_preview_owner_missing
    fi
    created="$(pnix_pkg_meta_get "$pkg" TOKEN_CREATED 2> /dev/null || true)"
    [ -n "$created" ] && pnix_msg msg.list_installed_preview_created "$created"
    installed_at="$(pnix_pkg_meta_get "$pkg" INSTALLED_AT 2> /dev/null || true)"
    [ -n "$installed_at" ] && pnix_msg msg.list_installed_preview_installed_at "$installed_at"
    distro="$(pnix_pkg_meta_get "$pkg" DISTRO 2> /dev/null || true)"
    [ -n "$distro" ] && pnix_msg msg.list_installed_preview_distro "$distro"
    case "$status" in
      other-user:*) ;;
      *) pnix_msg msg.list_preview_snapshot "$(pnix_list_snapshot_state "$name")" ;;
    esac
  fi

  # Part 2: summary, dependencies and hooks.
  if [ "$src" != "orphan" ] && [ "$conf" != "-" ]; then
    printf '\n%s\n' "$rule"
    filter="available"
    case "$src" in template | unused) filter="$src" ;; esac
    pnix_list_details "${PNIX_DISTRO:-}" "$name" "$filter" 0 2> /dev/null || true
  fi

  # Part 3: raw profile file.
  if [ "$conf" != "-" ] && [ -f "$conf" ]; then
    printf '\n%s\n' "$rule"
    pnix_msg msg.list_preview_conf_title "$conf"
    cat -- "$conf"
  fi
}
