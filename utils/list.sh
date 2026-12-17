#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/list.sh - Backend-neutral profile parsing and installed-state helpers.
#
# This file only reads files: it must not source a profile (a community .conf
# is Bash and can run arbitrary code).

# shellcheck source=ownership.sh
. "${BASH_SOURCE[0]%/*}/ownership.sh"
# shellcheck source=snapshot.sh
. "${BASH_SOURCE[0]%/*}/snapshot.sh"
# shellcheck source=notify.sh
. "${BASH_SOURCE[0]%/*}/notify.sh"
# shellcheck source=hook.sh
. "${BASH_SOURCE[0]%/*}/hook.sh"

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
  local text="$1" path="$2" conf="$3" query="$4" word lower_text lower_path lower_query
  [ -n "$query" ] || return 0
  lower_text="${text,,}"
  lower_path="${path,,}"
  for word in $query; do
    lower_query="${word,,}"
    case "$lower_text" in
      *"$lower_query"*) continue ;;
    esac
    case "$lower_path" in
      *"$lower_query"*) continue ;;
    esac
    if [ -n "$conf" ] && [ "$conf" != "-" ] && [ -f "$conf" ] \
      && grep -Fqi -- "$word" "$conf" 2> /dev/null; then
      continue
    fi
    return 1
  done
  return 0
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

# ------------------------------------------------------------------------------
# Installed-state helpers shared across frontends.
# ------------------------------------------------------------------------------

# Print installed rows from the backend driver:
# pkg<TAB>profile<TAB>token<TAB>owner_uid<TAB>owner_user<TAB>status
# Returns 1 when the backend list driver is unavailable.
pnix_list_installed_tsv() {
  local driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND:-}/${PNIX_BACKEND:-}ix-list.sh"
  [ -x "$driver" ] || return 1
  "$driver" --tsv --all-tokens 2> /dev/null
}

# Write a 4-column installed-state TSV for pnix-core (name, state, token, owner_uid).
# Classifies ownership cases A/F/B/E/C/D using only the backend list driver + .meta.
# Updates PNIX_LIST_FOREIGN_COUNT with the number of other-user packages (C/D).
# Never calls pnix-core and never reads $PNIX_STATE_DIR.
# Usage: pnix_installed_state_file <out_file> [--all-tokens]
pnix_installed_state_file() {
  local out_file="${1:-}" include_all=0
  shift || true
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all-tokens) include_all=1 ;;
    esac
    shift
  done
  [ -n "$out_file" ] || return 1

  local cur_tok cur_uid pkg profile tok uid user st state
  cur_tok="$(pnix_token 2> /dev/null || true)"
  cur_uid="$(pnix_current_uid 2> /dev/null || true)"
  PNIX_LIST_FOREIGN_COUNT=0

  {
    printf 'name\tstate\ttoken\towner_uid\n'
    while IFS=$'\t' read -r pkg profile tok uid user st; do
      [ -n "$pkg" ] && [ -n "$st" ] || continue
      [ -n "$profile" ] && [ "$profile" != "-" ] || profile="$pkg"
      tok="${tok:--}"
      uid="${uid:--}"
      user="${user:--}"

      if pnix_uid_is_other_user "$uid" "$cur_uid"; then
        PNIX_LIST_FOREIGN_COUNT=$((PNIX_LIST_FOREIGN_COUNT + 1))
        [ "$include_all" -eq 1 ] || continue
        state="other-user:${user}(${uid})"
      elif [ -n "$cur_tok" ] && [ "$tok" = "$cur_tok" ]; then
        state="$st"
      else
        if [ "$uid" != "-" ]; then
          state="old-token"
        else
          state="legacy-token"
        fi
      fi
      printf '%s\t%s\t%s\t%s\n' "$profile" "$state" "$tok" "$uid"
    done < <(pnix_list_installed_tsv || true)
  } > "$out_file"
}

# Print installed stage helper rows ("<parent>-rN") in the same shape as
# pnix_list_installed_tsv, so orphaned helpers can be detected and removed.
# Returns 1 when the backend list driver is unavailable.
pnix_list_stage_tsv() {
  local driver="${PNIX_ROOT}/drivers/${PNIX_BACKEND:-}/${PNIX_BACKEND:-}ix-list.sh"
  [ -x "$driver" ] || return 1
  "$driver" --tsv-stages 2> /dev/null
}

# Print the snapshot state of an installed profile: valid, missing or corrupted.
# When <tok> is given, a snapshot recorded for another token counts as missing.
pnix_list_snapshot_state() {
  local profile="${1:-}" tok="${2:-}" root dir snap_tok
  root="$(pnix_state_distro_dir 2> /dev/null || true)"
  dir="${root}/installed/${profile}"
  if [ -z "$root" ] || [ ! -d "$dir" ]; then
    printf 'missing\n'
    return 0
  fi
  if ! pnix_snapshot_validate "$dir" > /dev/null 2>&1; then
    printf 'corrupted\n'
    return 0
  fi
  snap_tok="$(pnix_snapshot_meta "$dir" TOKEN 2> /dev/null || true)"
  if [ -n "$tok" ] && [ "$tok" != "-" ] && [ -n "$snap_tok" ] && [ "$snap_tok" != "$tok" ]; then
    printf 'missing\n'
    return 0
  fi
  printf 'valid\n'
}

# Print the registration state of a row based on .meta and snapshot validity:
#   yes     - both .meta and a valid snapshot exist
#   no-meta - valid snapshot exists, .meta is missing
#   no-snap - .meta exists, snapshot is missing, corrupted or owned by another token
#   no      - both .meta and a valid snapshot are missing
#   -       - uninstalled profile or another user's package (Cases C & D)
pnix_list_registered_state() {
  local pkg="${1:-}" profile="${2:-}" status="${3:-}" uid="${4:-}" tok="${5:-}"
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
  [ "$(pnix_list_snapshot_state "$profile" "$tok")" = "valid" ] && has_snap=1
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
