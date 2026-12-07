#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/msg-tool.sh - Developer helper to add/update pnix message catalogues.
#
# This is not a runtime command. It edits lang/<lang>/log/*.log (including
# drivers/<backend>/*.log), validates keys and message text, and keeps a key
# present in every language (placeholder when a translation is missing).
# Runtime code only reads the catalogues.
set -Eeuo pipefail

PNIX_ROOT="${PNIX_ROOT:-$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)}"
export PNIX_ROOT

# shellcheck source=../utils/common.sh
. "${PNIX_ROOT}/utils/common.sh"
pnix_trap_errors

usage() {
  cat << 'HELP'
Usage: msg-tool.sh <command> [options]

Commands:
  add <module> <key> [text] [--lang CODE]
      Add a new key. Without text, every language gets
      "placeholder for <key>". With text, the selected language gets the text
      and the other languages get the placeholder.
  update <key> <text> [--lang CODE]
      Replace the message in the selected language (default: active language).
  get <key> [--lang CODE]
      Print the message for the selected language (English fallback).
  list <module> [--lang CODE]
      Print key|message lines for a module.
  check
      Validate keys, duplicates, %s placeholder counts and help file layout in
      every language.
  -h, --help
      Show this help.

Rules:
  - Keys look like msg.lowercase_name (letters, digits, _, ., -).
  - Messages are one line; use the two characters \n for a line break.
  - Only UTF-8 text; emoji, control characters and decorative symbols are
    rejected.
  - Only %s and %% are allowed in printf templates; only \n is allowed as a
    backslash escape.
  - The tool writes atomically and preserves comments/order/mode.
HELP
}

die() {
  local key="$1"
  shift || true
  log_err_t "$key" "$@"
  exit 1
}

trim() {
  local value="$1"
  value="${value#"${value%%[![:space:]]*}"}"
  value="${value%"${value##*[![:space:]]}"}"
  printf '%s' "$value"
}

valid_module() { [[ "${1:-}" =~ ^(drivers/[a-z0-9][a-z0-9_-]*/)?[a-z0-9][a-z0-9_-]*$ ]]; }
valid_key() { [[ "${1:-}" =~ ^msg\.[a-z0-9][a-z0-9_.-]*$ ]]; }
valid_lang() { [[ "${1:-}" =~ ^[a-z]{2,3}([_-][A-Za-z0-9]+)?$ ]]; }

catalog_root() {
  printf '%s\n' "${PNIX_ROOT}/lang"
}

language_dirs() {
  local dir found=0
  shopt -s nullglob
  for dir in "$(catalog_root)"/*/; do
    [ -d "$dir" ] || continue
    printf '%s\n' "${dir%/}"
    found=1
  done
  shopt -u nullglob
  [ "$found" -eq 1 ] || die msg.tool.no_languages
}

active_lang() {
  if [ -n "${LANG_OVERRIDE:-}" ]; then
    valid_lang "$LANG_OVERRIDE" || die msg.tool.invalid_lang "$LANG_OVERRIDE"
    [ -d "$(catalog_root)/${LANG_OVERRIDE}" ] || die msg.tool.missing_lang "$LANG_OVERRIDE"
    printf '%s\n' "$LANG_OVERRIDE"
    return 0
  fi
  _pnix_help_lang
}

catalog_file() {
  printf '%s\n' "$(catalog_root)/$1/log/$2.log"
}

lang_log_files() {
  local log_dir="$1/log"
  [ -d "$log_dir" ] || return 0
  find "$log_dir" -type f -name '*.log' | sort
}

ensure_file() {
  local file="$1" module="$2" lang="$3" tmp
  [ -f "$file" ] && return 0
  mkdir -p "$(dirname "$file")"
  tmp="${file}.tmp.$$"
  {
    printf '# SPDX-FileCopyrightText: 2026 Dringaling\n'
    printf '# SPDX-License-Identifier: MPL-2.0\n'
    printf '# pnix messages (%s) - %s\n' "$module" "$lang"
    printf '# Format: key|printf-style template. Keep %%s placeholders.\n'
  } > "$tmp"
  mv "$tmp" "$file"
}

append_entry() {
  local file="$1" key="$2" text="$3" module="$4" lang="$5" tmp last
  ensure_file "$file" "$module" "$lang"
  tmp="${file}.tmp.$$"
  cp -p "$file" "$tmp"
  if [ -s "$tmp" ]; then
    last="$(tail -c 1 "$tmp" | od -An -tu1 | tr -d ' ')"
    [ "$last" = "10" ] || printf '\n' >> "$tmp"
  fi
  printf '%s|%s\n' "$key" "$text" >> "$tmp"
  chmod --reference="$file" "$tmp" 2> /dev/null || true
  mv "$tmp" "$file"
}

key_exists_anywhere() {
  local key="$1" dir file
  while IFS= read -r dir; do
    while IFS= read -r file; do
      [ -f "$file" ] || continue
      awk -v k="$key" 'index($0, k "|") == 1 { found=1 } END { exit !found }' "$file" && return 0
    done < <(lang_log_files "$dir")
  done < <(language_dirs)
  return 1
}

find_key_file() {
  local lang="$1" key="$2" dir file matches=()
  dir="$(catalog_root)/${lang}"
  [ -d "$dir" ] || die msg.tool.missing_lang "$lang"
  while IFS= read -r file; do
    [ -f "$file" ] || continue
    if awk -v k="$key" 'index($0, k "|") == 1 { found=1 } END { exit !found }' "$file"; then
      matches+=("$file")
    fi
  done < <(lang_log_files "$dir")
  case "${#matches[@]}" in
    0) return 1 ;;
    1) printf '%s\n' "${matches[0]}" ;;
    *) die msg.tool.key_ambiguous "$key" "$lang" "${matches[*]}" ;;
  esac
}

validate_text() {
  local text="$1" left
  [ -n "$text" ] || die msg.tool.text_empty
  case "$text" in
    *$'\n'*) die msg.tool.text_newline ;;
  esac
  if printf '%s' "$text" | LC_ALL=C grep -q '[[:cntrl:]]'; then
    die msg.tool.text_control
  fi
  printf '%s' "$text" | iconv -f UTF-8 -t UTF-8 > /dev/null 2>&1 || die msg.tool.text_utf8
  if printf 'x' | LC_ALL=C.UTF-8 grep -qP 'x' 2> /dev/null; then
    if printf '%s' "$text" | LC_ALL=C.UTF-8 grep -qP '[\x{1F000}-\x{1FAFF}\x{2600}-\x{27BF}\x{FE0F}\x{200B}-\x{200F}\x{202A}-\x{202E}]'; then
      die msg.tool.text_emoji
    fi
  elif printf '%s' "$text" | LC_ALL=C grep -q $'\xF0\x9F'; then
    # Fallback without PCRE: most emoji live in the U+1F000..U+1FAFF block.
    die msg.tool.text_emoji
  fi
  left="${text//%%/}"
  left="${left//%s/}"
  case "$left" in
    *%*) die msg.tool.text_percent ;;
  esac
  left="${text//\\n/}"
  case "$left" in
    *"\\"*) die msg.tool.text_backslash ;;
  esac
}

replace_entry() {
  local file="$1" key="$2" text="$3" tmp
  tmp="${file}.tmp.$$"
  awk -v k="$key" -v t="$text" '
    index($0, k "|") == 1 { print k "|" t; next }
    { print }
  ' "$file" > "$tmp"
  chmod --reference="$file" "$tmp" 2> /dev/null || true
  mv "$tmp" "$file"
}

cmd="${1:-}"
shift || true
case "$cmd" in
  -h | --help | help)
    usage
    exit 0
    ;;
  add | update | get | list | check) ;;
  '') die msg.tool.missing_command ;;
  *) die msg.tool.unknown_command "$cmd" ;;
esac

LANG_OVERRIDE=""
POSITIONAL=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --lang)
      [ "$#" -ge 2 ] || die msg.tool.invalid_lang ""
      LANG_OVERRIDE="$2"
      shift 2
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      die msg.tool.unknown_command "$1"
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

case "$cmd" in
  add)
    [ "${#POSITIONAL[@]}" -ge 2 ] || die msg.tool.missing_command
    module="${POSITIONAL[0]}"
    key="${POSITIONAL[1]}"
    text="${POSITIONAL[2]:-}"
    [ "${#POSITIONAL[@]}" -le 3 ] || die msg.tool.unknown_command "${POSITIONAL[3]}"
    valid_module "$module" || die msg.tool.invalid_module "$module"
    valid_key "$key" || die msg.tool.invalid_key "$key"
    target_lang="$(active_lang)"
    text="$(trim "$text")"
    [ -n "$text" ] && validate_text "$text"
    if key_exists_anywhere "$key"; then
      die msg.tool.key_exists "$key"
    fi
    while IFS= read -r dir; do
      lang="$(basename "$dir")"
      entry="$text"
      [ -n "$entry" ] || entry="placeholder for $key"
      if [ -n "$text" ] && [ "$lang" != "$target_lang" ]; then
        entry="placeholder for $key"
      fi
      target_file="$(catalog_file "$lang" "$module")"
      append_entry "$target_file" "$key" "$entry" "$module" "$lang"
      printf '%s\n' "$target_file"
    done < <(language_dirs)
    ;;
  update)
    [ "${#POSITIONAL[@]}" -ge 2 ] || die msg.tool.missing_command
    key="${POSITIONAL[0]}"
    text="${POSITIONAL[1]:-}"
    [ "${#POSITIONAL[@]}" -le 2 ] || die msg.tool.unknown_command "${POSITIONAL[2]}"
    valid_key "$key" || die msg.tool.invalid_key "$key"
    text="$(trim "$text")"
    validate_text "$text"
    lang="$(active_lang)"
    file="$(find_key_file "$lang" "$key")" || die msg.tool.key_missing "$key" "$lang"
    replace_entry "$file" "$key" "$text"
    log_info_t msg.tool.wrote_file "$file"
    ;;
  get)
    [ "${#POSITIONAL[@]}" -eq 1 ] || die msg.tool.missing_command
    key="${POSITIONAL[0]}"
    valid_key "$key" || die msg.tool.invalid_key "$key"
    lang="$(active_lang)"
    (
      export PNIX_LANG="$lang"
      pnix_msg "$key"
    )
    ;;
  list)
    [ "${#POSITIONAL[@]}" -eq 1 ] || die msg.tool.missing_command
    module="${POSITIONAL[0]}"
    valid_module "$module" || die msg.tool.invalid_module "$module"
    lang="$(active_lang)"
    file="$(catalog_file "$lang" "$module")"
    [ -f "$file" ] || die msg.tool.module_missing "$file"
    grep -v '^#' "$file" | grep -v '^$' || true
    ;;
  check)
    [ "${#POSITIONAL[@]}" -eq 0 ] || die msg.tool.unknown_command "${POSITIONAL[0]}"
    mapfile -t langs < <(language_dirs)
    [ "${#langs[@]}" -gt 0 ] || die msg.tool.no_languages
    reference="en"
    [ -d "$(catalog_root)/en" ] || reference="$(basename "${langs[0]}")"
    lang_csv=""
    log_files=()
    for dir in "${langs[@]}"; do
      lang="$(basename "$dir")"
      lang_csv="${lang_csv:+${lang_csv},}${lang}"
      while IFS= read -r file; do
        [ -f "$file" ] && log_files+=("$file")
      done < <(lang_log_files "$dir")
    done
    [ "${#log_files[@]}" -gt 0 ] || log_files=(/dev/null)
    awk_out="$(
      awk -v root="$(catalog_root)/" -v ref="$reference" -v lang_csv="$lang_csv" '
        BEGIN {
          n_langs = split(lang_csv, langs, ",")
          root_len = length(root)
          had_err = 0
        }
        FNR == 1 {
          rel = substr(FILENAME, root_len + 1)
          slash = index(rel, "/")
          lang = (slash > 0) ? substr(rel, 1, slash - 1) : ""
        }
        $0 == "" || $0 ~ /^#/ { next }
        {
          bar = index($0, "|")
          if (bar == 0) {
            printf "ERR\tmsg.tool.check_malformed\t%s\t%d\n", FILENAME, FNR
            had_err = 1
            exit 1
          }
          key = substr($0, 1, bar - 1)
          text = substr($0, bar + 1)
          if (key !~ /^msg\.[a-z0-9][a-z0-9_.-]*$/) {
            printf "ERR\tmsg.tool.check_malformed\t%s\t%d\n", FILENAME, FNR
            had_err = 1
            exit 1
          }
          if ((lang SUBSEP key) in seen) {
            printf "ERR\tmsg.tool.check_duplicate\t%s\t%s\n", key, lang
            had_err = 1
            exit 1
          }
          seen[lang, key] = 1
          if (lang == ref) {
            ref_keys[++n_ref] = key
          } else {
            other_langs[++n_other] = lang
            other_keys[n_other] = key
          }
          placeholder[lang, key] = gsub(/%s/, "&", text)
        }
        END {
          if (had_err) exit 1
          for (i = 1; i <= n_ref; i++) {
            key = ref_keys[i]
            for (j = 1; j <= n_langs; j++) {
              other = langs[j]
              if (other == ref) continue
              if (!((other, key) in seen)) {
                printf "ERR\tmsg.tool.check_missing\t%s\t%s\n", key, other
                exit 1
              }
              if (placeholder[other, key] != placeholder[ref, key]) {
                printf "ERR\tmsg.tool.check_placeholder\t%s\t%s %d != %s %d\n", \
                  key, ref, placeholder[ref, key], other, placeholder[other, key]
                exit 1
              }
            }
          }
          for (i = 1; i <= n_other; i++) {
            if (!((ref, other_keys[i]) in seen)) {
              printf "ERR\tmsg.tool.check_extra\t%s\t%s\n", other_keys[i], other_langs[i]
              exit 1
            }
          }
          printf "OK\t%d\n", n_ref + 0
        }
      ' "${log_files[@]}"
    )" || true
    IFS=$'\t' read -r check_status check_a1 check_a2 check_a3 <<< "$awk_out"
    if [ "$check_status" = "ERR" ]; then
      die "$check_a1" "$check_a2" "$check_a3"
    fi
    [ "$check_status" = "OK" ] || exit 1
    total_keys="${check_a1:-0}"
    # Reject stray *.help files left under bin/ or drivers/.
    for stray_root in "${PNIX_ROOT}/bin" "${PNIX_ROOT}/drivers"; do
      [ -d "$stray_root" ] || continue
      while IFS= read -r stray; do
        [ -n "$stray" ] || continue
        die msg.tool.check_stray_help "$stray"
      done < <(find "$stray_root" -type f -name '*.help' | sort)
    done
    # Reject orphan *.help files in non-reference languages.
    for dir in "${langs[@]}"; do
      other="$(basename "$dir")"
      [ "$other" = "$reference" ] && continue
      [ -d "$dir/help" ] || continue
      while IFS= read -r hfile; do
        [ -f "$hfile" ] || continue
        rel="${hfile#"$dir/help/"}"
        [ -f "$(catalog_root)/${reference}/help/${rel}" ] \
          || die msg.tool.check_orphan_help "$rel" "$other"
      done < <(find "$dir/help" -type f -name '*.help' | sort)
    done
    log_info_t msg.tool.check_ok "$total_keys" "${#langs[@]}"
    ;;
esac

# The tool is a separate process: no reload is needed. Print a reminder for
# developers who source msg.sh in an interactive shell.
if [ "$cmd" = add ] || [ "$cmd" = update ]; then
  printf '(reload not needed in a new process; call pnix_msg_reload if you sourced msg.sh)\n'
fi
