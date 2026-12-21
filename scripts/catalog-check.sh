#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/catalog-check.sh - Validate pnix catalog data files (v2 unified schema, standalone awk).
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../utils/bootstrap.sh
. "${PNIX_ROOT}/utils/bootstrap.sh"
pnix_bootstrap_frontend

usage() {
  cat << 'HELP'
Usage: catalog-check.sh [--strict] [--distro <name>]

Validate unified v2 catalog TSV files under PNIX_PROFILES_ROOT:
  <distro>-official.tsv, <distro>-community.tsv, <distro>-community-repos.tsv,
  <distro>-profiles.tsv, <distro>-recommend.tsv, keyword-map.tsv,
  and optional <distro>/lang/<lang>/<distro>-overlay.tsv.

Options:
  --strict         Fail when no catalog files are found; verify recommend targets.
  --distro <name>  Validate only <name>-*.tsv plus shared TSVs.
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
  OFFICIAL_FILES=("${CATALOG_DIR}/${DISTRO}/${DISTRO}-official.tsv")
  [ -f "${OFFICIAL_FILES[0]}" ] || OFFICIAL_FILES=()
  COMMUNITY_FILES=("${CATALOG_DIR}/${DISTRO}/${DISTRO}-community.tsv")
  [ -f "${COMMUNITY_FILES[0]}" ] || COMMUNITY_FILES=()
  PROFILES_FILES=("${CATALOG_DIR}/${DISTRO}/${DISTRO}-profiles.tsv")
  [ -f "${PROFILES_FILES[0]}" ] || PROFILES_FILES=()
  PROFILES_OVERRIDE_FILES=("${CATALOG_DIR}/${DISTRO}/${DISTRO}-profiles-override.tsv")
  [ -f "${PROFILES_OVERRIDE_FILES[0]}" ] || PROFILES_OVERRIDE_FILES=()
  PROFILES_OVERLAY_FILES=("${CATALOG_DIR}/${DISTRO}"/lang/*/"${DISTRO}-profiles-overlay.tsv")
  RECOMMEND_FILES=("${CATALOG_DIR}/${DISTRO}/${DISTRO}-recommend.tsv")
  [ -f "${RECOMMEND_FILES[0]}" ] || RECOMMEND_FILES=()
  OVERLAY_FILES=("${CATALOG_DIR}/${DISTRO}"/lang/*/"${DISTRO}-overlay.tsv")
else
  OFFICIAL_FILES=("${CATALOG_DIR}"/*/*-official.tsv)
  COMMUNITY_FILES=("${CATALOG_DIR}"/*/*-community.tsv)
  PROFILES_FILES=("${CATALOG_DIR}"/*/*-profiles.tsv)
  PROFILES_OVERRIDE_FILES=("${CATALOG_DIR}"/*/*-profiles-override.tsv)
  PROFILES_OVERLAY_FILES=("${CATALOG_DIR}"/*/lang/*/*-profiles-overlay.tsv)
  RECOMMEND_FILES=("${CATALOG_DIR}"/*/*-recommend.tsv)
  OVERLAY_FILES=("${CATALOG_DIR}"/*/lang/*/*-overlay.tsv)
fi
shopt -u nullglob

if [ ${#OFFICIAL_FILES[@]} -eq 0 ] && [ ${#COMMUNITY_FILES[@]} -eq 0 ]; then
  log_warn_t msg.catalog_no_files "$CATALOG_DIR"
  [ "$STRICT" -eq 1 ] && exit 1
fi

# Shared validator for <distro>-official.tsv and <distro>-community.tsv (1 rule set).
validate_pkg_tsv() {
  local file="$1"
  local kind="$2" # official or community
  local repos_file="${3:-}"
  local count=""

  if [ "$kind" = "community" ] && [ ! -f "$repos_file" ]; then
    echo "error: ${file} requires ${repos_file}" >&2
    return 1
  fi

  if [ "$kind" = "community" ]; then
    count="$(awk -F'\t' -v kind="community" '
      function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
      function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
      NR == FNR {
        sub(/\r$/, "", $0)
        if (FNR == 1 || $0 ~ /^[[:space:]]*$/) next
        valid_repo[$1] = 1
        next
      }
      { sub(/\r$/, "", $0) }
      FNR == 1 {
        if ($0 != "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc") {
          printf "error: %s:1: invalid header (expected name\\trepo_id\\tdesc\\tnote\\ttags\\trepo_url\\tlong_desc); run pnix-update\n", FILENAME > "/dev/stderr"
          failed = 1; exit 1
        }
        next
      }
      /^[[:space:]]*$/ { next }
      NF != 7 {
        printf "error: %s:%d: expected 7 columns, got %d\n", FILENAME, FNR, NF > "/dev/stderr"
        failed = 1; exit 1
      }
      {
        for (i = 1; i <= 7; i++) {
          if (has_csv_quote($i)) {
            printf "error: %s:%d: CSV-style quoted field in column %d\n", FILENAME, FNR, i > "/dev/stderr"
            failed = 1; exit 1
          }
        }
        if ($1 == "" || $2 == "" || $3 == "") {
          printf "error: %s:%d: empty required field (name, repo_id, or desc)\n", FILENAME, FNR > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($1 !~ /^[A-Za-z0-9][A-Za-z0-9+._-]*$/) {
          printf "error: %s:%d: invalid package name %s\n", FILENAME, FNR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($1 ~ /-[0-9]+(\.[0-9]+)*_[0-9]+$/) {
          printf "error: %s:%d: hardcoded version in name column: %s\n", FILENAME, FNR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        if (trim($4) == "-" || trim($5) == "-" || trim($6) == "-" || trim($7) == "-") {
          printf "error: %s:%d: optional column must be empty instead of \"-\"\n", FILENAME, FNR > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($5 != "" && $5 !~ /^[a-z0-9][a-z0-9._-]*([,][a-z0-9][a-z0-9._-]*)*$/) {
          printf "error: %s:%d: invalid tags %s\n", FILENAME, FNR, $5 > "/dev/stderr"
          failed = 1; exit 1
        }
        if (!($2 in valid_repo)) {
          printf "error: %s:%d: unknown repo_id %s\n", FILENAME, FNR, $2 > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($6 == "") {
          printf "error: %s:%d: empty repo_url for community package %s\n", FILENAME, FNR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        if (seen[$1 SUBSEP $2]++) {
          printf "error: %s:%d: duplicate (name, repo_id): (%s, %s)\n", FILENAME, FNR, $1, $2 > "/dev/stderr"
          failed = 1; exit 1
        }
        rows++
      }
      END { if (!failed) print rows + 0 }
    ' "$repos_file" "$file")" || return 1
  else
    count="$(awk -F'\t' '
      function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
      function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
      { sub(/\r$/, "", $0) }
      NR == 1 {
        if ($0 != "name\trepo_id\tdesc\tnote\ttags\trepo_url\tlong_desc") {
          printf "error: %s:1: invalid header (expected name\\trepo_id\\tdesc\\tnote\\ttags\\trepo_url\\tlong_desc); run pnix-update\n", FILENAME > "/dev/stderr"
          failed = 1; exit 1
        }
        next
      }
      /^[[:space:]]*$/ { next }
      NF != 7 {
        printf "error: %s:%d: expected 7 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
        failed = 1; exit 1
      }
      {
        for (i = 1; i <= 7; i++) {
          if (has_csv_quote($i)) {
            printf "error: %s:%d: CSV-style quoted field in column %d\n", FILENAME, NR, i > "/dev/stderr"
            failed = 1; exit 1
          }
        }
        if ($1 == "" || $2 == "" || $3 == "") {
          printf "error: %s:%d: empty required field (name, repo_id, or desc)\n", FILENAME, NR > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($1 !~ /^[A-Za-z0-9][A-Za-z0-9+._-]*$/) {
          printf "error: %s:%d: invalid package name %s\n", FILENAME, NR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($1 ~ /-[0-9]+(\.[0-9]+)*_[0-9]+$/) {
          printf "error: %s:%d: hardcoded version in name column: %s\n", FILENAME, NR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        if (trim($4) == "-" || trim($5) == "-" || trim($6) == "-" || trim($7) == "-") {
          printf "error: %s:%d: optional column must be empty instead of \"-\"\n", FILENAME, NR > "/dev/stderr"
          failed = 1; exit 1
        }
        if ($5 != "" && $5 !~ /^[a-z0-9][a-z0-9._-]*([,][a-z0-9][a-z0-9._-]*)*$/) {
          printf "error: %s:%d: invalid tags %s\n", FILENAME, NR, $5 > "/dev/stderr"
          failed = 1; exit 1
        }
        if (seen[$1]++) {
          printf "error: %s:%d: duplicate package %s\n", FILENAME, NR, $1 > "/dev/stderr"
          failed = 1; exit 1
        }
        rows++
      }
      END { if (!failed) print rows + 0 }
    ' "$file")" || return 1
  fi
  log_info_t msg.catalog_checked "$file" "${count:-0}"
}

for file in "${OFFICIAL_FILES[@]}"; do
  validate_pkg_tsv "$file" official || exit 1
done

# Validate community repos and community catalogs.
for file in "${COMMUNITY_FILES[@]}"; do
  base="$(basename "$file" -community.tsv)"
  repos_file="$(dirname "$file")/${base}-community-repos.tsv"
  if [ -f "$repos_file" ]; then
    if ! awk -F'\t' '
      function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
      { sub(/\r$/, "", $0) }
      NR == 1 {
        if ($0 != "repo_id\trepo_url\tcrc_profile\tarch\tnotes") {
          printf "error: %s:1: invalid header\n", FILENAME > "/dev/stderr"
          exit 1
        }
        next
      }
      /^[[:space:]]*$/ { next }
      NF != 5 {
        printf "error: %s:%d: expected 5 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
        exit 1
      }
      $1 == "" || $2 == "" {
        printf "error: %s:%d: empty repo_id or repo_url\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      trim($3) == "-" {
        printf "error: %s:%d: optional crc_profile must be empty instead of \"-\"\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      seen[$1]++ {
        printf "error: %s:%d: duplicate repo_id %s\n", FILENAME, NR, $1 > "/dev/stderr"
        exit 1
      }
    ' "$repos_file"; then
      exit 1
    fi
  fi
  validate_pkg_tsv "$file" community "$repos_file" || exit 1
done

# Validate <distro>-profiles.tsv (7 columns: name, desc, guide, version, tags, conf_relpath, long_desc).
for file in "${PROFILES_FILES[@]}"; do
  if ! awk -F'\t' '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc") {
        printf "error: %s:1: invalid header (expected name\\tdesc\\tguide\\tversion\\ttags\\tconf_relpath\\tlong_desc); run pnix-update\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 7 {
      printf "error: %s:%d: expected 7 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    {
      for (i = 1; i <= 7; i++) {
        if (has_csv_quote($i)) {
          printf "error: %s:%d: CSV-style quoted field in column %d\n", FILENAME, NR, i > "/dev/stderr"
          exit 1
        }
      }
      if ($1 == "" || $2 == "" || $6 == "") {
        printf "error: %s:%d: empty required field (name, desc, or conf_relpath)\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      if (trim($3) == "-" || trim($4) == "-" || trim($5) == "-" || trim($7) == "-") {
        printf "error: %s:%d: optional column must be empty instead of \"-\"\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      if ($5 != "" && $5 !~ /^[a-z0-9][a-z0-9._-]*([,][a-z0-9][a-z0-9._-]*)*$/) {
        printf "error: %s:%d: invalid tags %s\n", FILENAME, NR, $5 > "/dev/stderr"
        exit 1
      }
      if (seen[$1]++) {
        printf "error: %s:%d: duplicate profile name %s\n", FILENAME, NR, $1 > "/dev/stderr"
        exit 1
      }
    }
  ' "$file"; then
    exit 1
  fi
done

# Validate <distro>-profiles-override.tsv (4 columns).
for pov_file in "${PROFILES_OVERRIDE_FILES[@]}"; do
  if ! awk -F'\t' '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "name\tdesc_override\tguide_override\tlong_desc_override") {
        printf "error: %s:1: invalid header (expected name\\tdesc_override\\tguide_override\\tlong_desc_override)\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 4 {
      printf "error: %s:%d: expected 4 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    trim($1) == "" || trim($1) == "-" {
      printf "error: %s:%d: empty or dash name\n", FILENAME, NR > "/dev/stderr"
      exit 1
    }
    seen[$1]++ {
      printf "error: %s:%d: duplicate profile name %s\n", FILENAME, NR, $1 > "/dev/stderr"
      exit 1
    }
  ' "$pov_file"; then
    exit 1
  fi
done

# Validate <distro>/lang/<lang>/<distro>-profiles-overlay.tsv (4 columns).
for pov_file in "${PROFILES_OVERLAY_FILES[@]}"; do
  if ! awk -F'\t' '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "name\tdesc_overlay\tguide_overlay\tlong_desc_overlay") {
        printf "error: %s:1: invalid header (expected name\\tdesc_overlay\\tguide_overlay\\tlong_desc_overlay)\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 4 {
      printf "error: %s:%d: expected 4 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    trim($1) == "" || trim($1) == "-" {
      printf "error: %s:%d: empty or dash name\n", FILENAME, NR > "/dev/stderr"
      exit 1
    }
    seen[$1]++ {
      printf "error: %s:%d: duplicate profile name %s\n", FILENAME, NR, $1 > "/dev/stderr"
      exit 1
    }
  ' "$pov_file"; then
    exit 1
  fi
done

# Validate shared keyword-map.tsv (2 columns: phrase\texpand).
MAP_FILE="${CATALOG_DIR}/keyword-map.tsv"
if [ -f "$MAP_FILE" ]; then
  map_out=""
  if ! map_out="$(awk -F'\t' '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "phrase\texpand") {
        printf "error: %s:1: invalid header (expected phrase\\texpand); run pnix-update\n", FILENAME > "/dev/stderr"
        failed = 1; exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 2 {
      printf "error: %s:%d: expected 2 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      failed = 1; exit 1
    }
    {
      if (has_csv_quote($1) || has_csv_quote($2)) {
        printf "error: %s:%d: CSV-style quoted field\n", FILENAME, NR > "/dev/stderr"
        failed = 1; exit 1
      }
      if ($1 == "" || $1 !~ /^[a-z0-9]+( [a-z0-9]+)*$/) {
        printf "error: %s:%d: phrase must be lowercase ASCII without diacritics: %s\n", FILENAME, NR, $1 > "/dev/stderr"
        failed = 1; exit 1
      }
      if (trim($2) == "" || trim($2) == "-") {
        printf "error: %s:%d: empty or dash expand expression\n", FILENAME, NR > "/dev/stderr"
        failed = 1; exit 1
      }
      if (seen[$1]++) {
        printf "error: %s:%d: duplicate phrase %s\n", FILENAME, NR, $1 > "/dev/stderr"
        failed = 1; exit 1
      }
      count++
    }
    END { if (!failed) print count + 0 }
  ' "$MAP_FILE")"; then
    exit 1
  fi
  log_info_t msg.keyword_checked "$MAP_FILE" "${map_out:-0}"
fi

# Validate <distro>-recommend.tsv (6 columns, real header).
for rec_file in "${RECOMMEND_FILES[@]}"; do
  rec_rows=""
  if ! rec_rows="$(awk -F'\t' '
    function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "source_kind\tsource\ttarget_kind\ttarget\tweight\treason_key") {
        printf "error: %s:1: invalid header (expected source_kind\\tsource\\ttarget_kind\\ttarget\\tweight\\treason_key)\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 6 { printf "error: %s:%d: expected 6 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"; exit 1 }
    {
      for (i = 1; i <= 6; i++) {
        if (has_csv_quote($i)) {
          printf "error: %s:%d: CSV-style quoted field in column %d\n", FILENAME, NR, i > "/dev/stderr"
          exit 1
        }
      }
    }
    $1 != "profile" && $1 != "tag" { printf "error: %s:%d: invalid source_kind %s\n", FILENAME, NR, $1 > "/dev/stderr"; exit 1 }
    $2 !~ /^[a-z0-9][a-z0-9+._-]*$/ { printf "error: %s:%d: invalid source %s\n", FILENAME, NR, $2 > "/dev/stderr"; exit 1 }
    $3 != "profile" && $3 != "package" && $3 != "tag" { printf "error: %s:%d: invalid target_kind %s\n", FILENAME, NR, $3 > "/dev/stderr"; exit 1 }
    $4 !~ /^[a-z0-9][a-z0-9+._-]*$/ { printf "error: %s:%d: invalid target %s\n", FILENAME, NR, $4 > "/dev/stderr"; exit 1 }
    $5 !~ /^[0-9]+$/ || ($5 + 0) < 1 || ($5 + 0) > 100 { printf "error: %s:%d: invalid weight %s\n", FILENAME, NR, $5 > "/dev/stderr"; exit 1 }
    $6 !~ /^[a-z0-9_]+$/ { printf "error: %s:%d: invalid reason_key %s\n", FILENAME, NR, $6 > "/dev/stderr"; exit 1 }
    {
      key = $1 SUBSEP $2 SUBSEP $3 SUBSEP $4
      if (seen[key]++) { printf "error: %s:%d: duplicate rule %s -> %s\n", FILENAME, NR, $2, $4 > "/dev/stderr"; exit 1 }
      print $1 "\t" $2 "\t" $3 "\t" $4 "\t" $5 "\t" $6
    }
  ' "$rec_file")"; then
    exit 1
  fi
  rec_count=0
  if [ -n "$rec_rows" ]; then
    rec_count="$(printf '%s\n' "$rec_rows" | wc -l)"
  fi
  log_info_t msg.recommend_checked "$rec_file" "$rec_count"
  if [ "$STRICT" -eq 1 ] && [ -z "$DISTRO" ]; then
    while IFS=$'\t' read -r _ _ target_kind target _ _; do
      [ -n "$target" ] || continue
      case "$target_kind" in
        package)
          found=0
          for file in "${OFFICIAL_FILES[@]}" "${COMMUNITY_FILES[@]}"; do
            if awk -F'\t' -v pkg="$target" 'NR > 1 && $1 == pkg { found = 1 } END { exit !found }' "$file"; then
              found=1
              break
            fi
          done
          if [ "$found" -ne 1 ]; then
            log_err_t msg.recommend_missing_target "$rec_file" "$target" "$target_kind"
            exit 1
          fi
          ;;
        profile)
          if ! pnix_resolve_conf "$target" > /dev/null 2>&1; then
            log_warn_t msg.recommend_missing_target "$rec_file" "$target" "$target_kind"
          fi
          ;;
        tag)
          if [ ${#PROFILES_FILES[@]} -gt 0 ]; then
            found=0
            for file in "${PROFILES_FILES[@]}"; do
              if awk -F'\t' -v tg="$target" '
                NR > 1 && $4 != "" {
                  n = split($4, arr, ",")
                  for (i = 1; i <= n; i++) {
                    if (arr[i] == tg) { found = 1; exit 0 }
                  }
                }
                END { exit !found }
              ' "$file"; then
                found=1
                break
              fi
            done
            if [ "$found" -ne 1 ]; then
              log_warn_t msg.recommend_missing_target "$rec_file" "$target" "$target_kind"
            fi
          fi
          ;;
      esac
    done <<< "$rec_rows"
  fi
done

# Validate optional <distro>/lang/<lang>/<distro>-overlay.tsv (5 columns: scope\trepo_id\tname\tdesc_overlay\tnote_overlay).
for ov_file in "${OVERLAY_FILES[@]}"; do
  case "$ov_file" in
    *-profiles-overlay.tsv) continue ;;
  esac
  ov_distro="$(basename "$ov_file" -overlay.tsv)"
  if ! awk -F'\t' -v distro="$ov_distro" '
    function trim(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); return s }
    function has_csv_quote(s) { return (length(s) >= 2 && substr(s, 1, 1) == "\"" && substr(s, length(s), 1) == "\"") }
    { sub(/\r$/, "", $0) }
    NR == 1 {
      if ($0 != "scope\trepo_id\tname\tdesc_overlay\tnote_overlay") {
        printf "error: %s:1: invalid header (expected scope\\trepo_id\\tname\\tdesc_overlay\\tnote_overlay)\n", FILENAME > "/dev/stderr"
        exit 1
      }
      next
    }
    /^[[:space:]]*$/ { next }
    NF != 5 {
      printf "error: %s:%d: expected 5 columns, got %d\n", FILENAME, NR, NF > "/dev/stderr"
      exit 1
    }
    {
      for (i = 1; i <= 5; i++) {
        if (has_csv_quote($i)) {
          printf "error: %s:%d: CSV-style quoted field in column %d\n", FILENAME, NR, i > "/dev/stderr"
          exit 1
        }
      }
      if ($1 != distro && $1 != "community") {
        printf "error: %s:%d: invalid package overlay scope %s (expected %s or community)\n", FILENAME, NR, $1, distro > "/dev/stderr"
        exit 1
      }
      if (trim($3) == "" || trim($3) == "-") {
        printf "error: %s:%d: empty or dash name\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      if (trim($2) == "-" || trim($4) == "-" || trim($5) == "-") {
        printf "error: %s:%d: optional column must be empty instead of \"-\"\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      if (trim($4) == "" && trim($5) == "") {
        printf "error: %s:%d: empty desc_overlay and note_overlay\n", FILENAME, NR > "/dev/stderr"
        exit 1
      }
      if (seen[$1 SUBSEP $2 SUBSEP $3]++) {
        printf "error: %s:%d: duplicate (scope, repo_id, name): (%s, %s, %s)\n", FILENAME, NR, $1, $2, $3 > "/dev/stderr"
        exit 1
      }
    }
  ' "$ov_file"; then
    exit 1
  fi
done

if [ "${PNIX_SKIP_TAXONOMY_CHECK:-0}" != "1" ] && [ -x "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh" ]; then
  if [ -n "$DISTRO" ]; then
    "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh" --distro "$DISTRO" || exit 1
  else
    "${PNIX_ROOT}/scripts/catalog-taxonomy-check.sh" || exit 1
  fi
fi
