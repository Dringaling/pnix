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

  local_root="${PNIX_LOCAL_PROFILES_ROOT:-${PNIX_PROFILES_ROOT:-${PNIX_ROOT:-}}/local}"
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
