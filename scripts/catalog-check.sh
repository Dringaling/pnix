#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/catalog-check.sh - Validate pnix catalog data files.
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend

usage() {
  cat << 'HELP'
Usage: catalog-check.sh [--strict] [--distro <name>]

Validate catalog/<distro>-official.tsv, <distro>-profiles.tsv, <distro>-community.tsv,
and catalog/keyword-map.tsv files under PNIX_PROFILES_ROOT.

Options:
  --strict         Fail when no catalog files are found.
  --distro <name>  Validate only <name>-{official,profiles,community}.tsv plus shared TSVs.
  -h, --help       Show this help.
HELP
}

STRICT=0
DISTRO=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --strict)
      STRICT=1
      shift
      ;;
    --distro)
      [ "$#" -ge 2 ] || {
        log_err_t msg.list_missing_value "--distro"
        exit 1
      }
      DISTRO="$2"
      shift 2
      ;;
    --distro=*)
      DISTRO="${1#*=}"
      shift
      ;;
    *)
      log_err_t msg.unknown_option "$1"
      exit 1
      ;;
  esac
done

if [ -n "$DISTRO" ]; then
  case "$DISTRO" in
    */* | *..*)
      log_err_t msg.state_distro_invalid "$DISTRO"
      exit 1
      ;;
  esac
fi

CATALOG_DIR="${PNIX_PROFILES_ROOT}/catalog"
shopt -s nullglob
if [ -n "$DISTRO" ]; then
  FILES=("${CATALOG_DIR}/${DISTRO}-official.tsv")
  [ -f "${FILES[0]}" ] || FILES=()
else
  FILES=()
  for candidate in "${CATALOG_DIR}"/*-official.tsv; do
    FILES+=("$candidate")
  done
fi
shopt -u nullglob

if [ ${#FILES[@]} -eq 0 ]; then
  log_warn_t msg.catalog_no_files "$CATALOG_DIR"
  [ "$STRICT" -eq 1 ] && exit 1
fi

for file in "${FILES[@]}"; do
  err_info=""
  count=0
  if ! err_info="$(awk -F'\t' '
    {
      sub(/\r$/, "", $0)
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      if (NF != 6) { printf "COLS:%d:%d\n", NR, NF; failed = 1; exit 1 }
      if ($1 == "") { printf "EMPTY_KW:%d\n", NR; failed = 1; exit 1 }
      if ($2 !~ /^[a-z0-9][a-z0-9+._-]*$/) { printf "BAD_PKG:%d:%s\n", NR, $2; failed = 1; exit 1 }
      if (length($3) > 80) { printf "DESC_LEN:%d\n", NR; failed = 1; exit 1 }
      if (seen[$2]++) { printf "DUP:%d:%s\n", NR, $2; failed = 1; exit 1 }
      count++
    }
    END { if (!failed) print count + 0 }
  ' "$file")"; then
    case "$err_info" in
      COLS:*)
        rest="${err_info#COLS:}"
        log_err_t msg.catalog_bad_columns "$file" "${rest%%:*}" "${rest#*:}"
        ;;
      EMPTY_KW:*)
        log_err_t msg.catalog_empty_keywords "$file" "${err_info#EMPTY_KW:}"
        ;;
      BAD_PKG:*)
        rest="${err_info#BAD_PKG:}"
        log_err_t msg.catalog_bad_package "$file" "${rest%%:*}" "${rest#*:}"
        ;;
      DESC_LEN:*)
        log_err_t msg.catalog_desc_too_long "$file" "${err_info#DESC_LEN:}"
        ;;
      DUP:*)
        rest="${err_info#DUP:}"
        log_err_t msg.catalog_duplicate_package "$file" "${rest%%:*}" "${rest#*:}"
        ;;
    esac
    exit 1
  fi
  count="${err_info:-0}"
  log_info_t msg.catalog_checked "$file" "$count"
done

MAP_FILE="${CATALOG_DIR}/keyword-map.tsv"
if [ -f "$MAP_FILE" ]; then
  map_out=""
  if ! map_out="$(awk -F'\t' '
    {
      sub(/\r$/, "", $0)
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      if (NF != 4) { printf "COLS:%d:%d\n", NR, NF; failed = 1; exit 1 }
      if ($1 !~ /^[a-z]{2,3}(-[A-Za-z0-9]+)?$/) { printf "LANG:%d:%s\n", NR, $1; failed = 1; exit 1 }
      if ($2 == "" || $2 ~ /^[[:space:]]|[[:space:]]$|  / || $2 ~ /[A-Z[:punct:]]/ || $2 ~ /[àáảãạăằắẳẵặâầấẩẫậèéẻẽẹêềếểễệìíỉĩịòóỏõọôồốổỗộơờớởỡợùúủũụưừứửữựỳýỷỹỵđÀÁẢÃẠĂẰẮẲẴẶÂẦẤẨẪẬÈÉẺẼẸÊỀẾỂỄỆÌÍỈĨỊÒÓỎÕỌÔỒỐỔỖỘƠỜỚỞỠỢÙÚỦŨỤƯỪỨỬỮỰỲÝỶỸỴĐçÇñÑüÜöÖäÄåÅøØæÆœŒß]/) {
        printf "TERM:%d:%s\n", NR, $2; failed = 1; exit 1
      }
      n = split($3, parts, ",")
      if (n < 1 || n > 2) { printf "EN:%d:%s\n", NR, $3; failed = 1; exit 1 }
      for (i = 1; i <= n; i++) {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", parts[i])
        if (parts[i] !~ /^[a-z0-9][a-z0-9+._ -]*$/) { printf "EN:%d:%s\n", NR, $3; failed = 1; exit 1 }
      }
      key = $1 SUBSEP $2
      if (seen[key]++) { printf "DUP:%d:%s:%s\n", NR, $2, $1; failed = 1; exit 1 }
      count++
    }
    END { if (!failed) print count + 0 }
  ' "$MAP_FILE")"; then
    case "$map_out" in
      COLS:*)
        rest="${map_out#COLS:}"
        log_err_t msg.keyword_bad_columns "$MAP_FILE" "${rest%%:*}" "${rest#*:}"
        ;;
      LANG:*)
        rest="${map_out#LANG:}"
        log_err_t msg.keyword_bad_lang "$MAP_FILE" "${rest%%:*}" "${rest#*:}"
        ;;
      TERM:*)
        rest="${map_out#TERM:}"
        log_err_t msg.keyword_bad_term "$MAP_FILE" "${rest%%:*}" "${rest#*:}"
        ;;
      EN:*)
        rest="${map_out#EN:}"
        log_err_t msg.keyword_bad_en "$MAP_FILE" "${rest%%:*}" "${rest#*:}"
        ;;
      DUP:*)
        rest="${map_out#DUP:}"
        lineno="${rest%%:*}"
        rest="${rest#*:}"
        log_err_t msg.keyword_duplicate "$MAP_FILE" "$lineno" "${rest%%:*}" "${rest#*:}"
        ;;
    esac
    exit 1
  fi
  log_info_t msg.keyword_checked "$MAP_FILE" "${map_out:-0}"
fi

RECOMMEND_FILE="${CATALOG_DIR}/recommend.tsv"
if [ -f "$RECOMMEND_FILE" ]; then
  rec_rows=""
  if ! rec_rows="$(awk -F'\t' '
    {
      sub(/\r$/, "", $0)
      if ($0 == "" || $0 ~ /^[[:space:]]*#/) next
      if (NF != 6) { printf "ERR:COLS:%d:%d\n", NR, NF > "/dev/stderr"; exit 1 }
      if ($1 != "profile" && $1 != "tag") { printf "ERR:SK:%d:%s\n", NR, $1 > "/dev/stderr"; exit 1 }
      if ($2 !~ /^[a-z0-9][a-z0-9+._-]*$/) { printf "ERR:SRC:%d:%s\n", NR, $2 > "/dev/stderr"; exit 1 }
      if ($3 != "profile" && $3 != "package") { printf "ERR:TK:%d:%s\n", NR, $3 > "/dev/stderr"; exit 1 }
      if ($4 !~ /^[a-z0-9][a-z0-9+._-]*$/) { printf "ERR:TGT:%d:%s\n", NR, $4 > "/dev/stderr"; exit 1 }
      if ($5 !~ /^[0-9]+$/ || ($5 + 0) < 1 || ($5 + 0) > 100) { printf "ERR:WT:%d:%s\n", NR, $5 > "/dev/stderr"; exit 1 }
      if ($6 !~ /^[a-z0-9_]+$/) { printf "ERR:RSN:%d:%s\n", NR, $6 > "/dev/stderr"; exit 1 }
      key = $1 SUBSEP $2 SUBSEP $3 SUBSEP $4
      if (seen[key]++) { printf "ERR:DUP:%d:%s:%s\n", NR, $2, $4 > "/dev/stderr"; exit 1 }
      print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6
    }
  ' "$RECOMMEND_FILE")"; then
    exit 1
  fi
  rec_count=0
  if [ -n "$rec_rows" ]; then
    rec_count="$(printf '%s\n' "$rec_rows" | wc -l)"
  fi
  log_info_t msg.recommend_checked "$RECOMMEND_FILE" "$rec_count"
  if [ "$STRICT" -eq 1 ] && [ -z "$DISTRO" ]; then
    while IFS=$'\t' read -r _ _ target_kind target _ _; do
      [ -n "$target" ] || continue
      case "$target_kind" in
        package)
          found=0
          for file in "${FILES[@]}"; do
            if awk -F'\t' -v pkg="$target" '$2 == pkg { found = 1 } END { exit !found }' "$file"; then
              found=1
              break
            fi
          done
          if [ "$found" -ne 1 ]; then
            log_err_t msg.recommend_missing_target "$RECOMMEND_FILE" "$target" "$target_kind"
            exit 1
          fi
          ;;
        profile)
          if ! pnix_resolve_conf "$target" > /dev/null 2>&1; then
            log_warn_t msg.recommend_missing_target "$RECOMMEND_FILE" "$target" "$target_kind"
          fi
          ;;
      esac
    done <<< "$rec_rows"
  fi
fi

COMMUNITY_REPOS_FILE="${CATALOG_DIR}/void-community-repos.tsv"
COMMUNITY_CATALOG_FILE="${CATALOG_DIR}/void-community.tsv"
PROFILES_CATALOG_FILE="${CATALOG_DIR}/${DISTRO:-void}-profiles.tsv"
if [ -f "$PROFILES_CATALOG_FILE" ]; then
  if ! awk -F'\t' '
    NR == 1 {
      if ($0 != "name\tversion\tdesc\tlong_desc\ttags\tdeps_count\tconf_relpath") {
        printf "error: %s:1: invalid header\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    NF != 7 {
      printf "error: %s:%d: expected 7 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    $1 == "" || $7 == "" {
      printf "error: %s:%d: empty name or conf_relpath\n", FILENAME, NR > "/dev/stderr"
      exit 1
    }
    seen[$1]++ {
      printf "error: %s:%d: duplicate profile name %s\n", FILENAME, NR, $1 > "/dev/stderr"
      exit 1
    }
  ' "$PROFILES_CATALOG_FILE"; then
    exit 1
  fi
fi
if [ -f "$COMMUNITY_REPOS_FILE" ]; then
  if ! awk -F'\t' '
    NR == 1 {
      if ($0 != "repo_id\trepo_url\tcrc_profile\tarch\tnotes") {
        printf "error: %s:1: invalid header\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    NF != 5 {
      printf "error: %s:%d: expected 5 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    $1 == "" || $2 == "" {
      printf "error: %s:%d: empty repo_id or repo_url\n", FILENAME, NR > "/dev/stderr"
      exit 1
    }
    seen[$1]++ {
      printf "error: %s:%d: duplicate repo_id %s\n", FILENAME, NR, $1 > "/dev/stderr"
      exit 1
    }
  ' "$COMMUNITY_REPOS_FILE"; then
    exit 1
  fi
fi

if [ -f "$COMMUNITY_CATALOG_FILE" ]; then
  if [ ! -f "$COMMUNITY_REPOS_FILE" ]; then
    echo "error: ${COMMUNITY_CATALOG_FILE} requires ${COMMUNITY_REPOS_FILE}" >&2
    exit 1
  fi
  if ! awk -F'\t' '
    NR == FNR {
      if (FNR == 1 || /^[[:space:]]*$/ || /^[[:space:]]*#/) next
      valid_repo[$1] = 1
      next
    }
    FNR == 1 {
      if ($0 != "pkg\trepo_id\trepo_url\tdesc\tlong_desc\ttags") {
        printf "error: %s:1: invalid header\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    NF != 6 {
      printf "error: %s:%d: expected 6 columns, got %d\n", FILENAME, FNR, NF > "/dev/stderr"
      exit 1
    }
    $1 == "" || $2 == "" || $3 == "" {
      printf "error: %s:%d: empty required field\n", FILENAME, FNR > "/dev/stderr"
      exit 1
    }
    $1 ~ /-[0-9]+(\.[0-9]+)*_[0-9]+$/ {
      printf "error: %s:%d: hardcoded version in pkg column: %s\n", FILENAME, FNR, $1 > "/dev/stderr"
      exit 1
    }
    !($2 in valid_repo) {
      printf "error: %s:%d: unknown repo_id %s\n", FILENAME, FNR, $2 > "/dev/stderr"
      exit 1
    }
    seen[$1 SUBSEP $2]++ {
      printf "error: %s:%d: duplicate (pkg, repo_id): (%s, %s)\n", FILENAME, FNR, $1, $2 > "/dev/stderr"
      exit 1
    }
  ' "$COMMUNITY_REPOS_FILE" "$COMMUNITY_CATALOG_FILE"; then
    exit 1
  fi
fi
