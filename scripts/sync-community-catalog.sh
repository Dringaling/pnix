#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/sync-community-catalog.sh - Query Void community XBPS repositories into a raw TSV catalog.
set -Eeuo pipefail

PNIX_ROOT="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

if [ -z "${PNIX_PROFILES_ROOT:-}" ]; then
  if [ -d "${PNIX_ROOT}/pnix-profiles/catalog" ]; then
    PNIX_PROFILES_ROOT="${PNIX_ROOT}/pnix-profiles"
  else
    PNIX_PROFILES_ROOT="$(cd -P "${PNIX_ROOT}/../pnix-profiles" > /dev/null 2>&1 && pwd)"
  fi
fi

REPOS_FILE="${PNIX_PROFILES_ROOT}/catalog/void/void-community-repos.tsv"
OUT_FILE="${PNIX_PROFILES_ROOT}/catalog/void/void-community.tsv"
ONLY_REPO=""

usage() {
  cat << 'HELP'
Usage: sync-community-catalog.sh [options]

Query Void community XBPS repositories via read-only `xbps-query -M -R -i`
and write a deterministic 6-column TSV catalog (without hardcoded versions).

Options:
  --repo <id>          Update only the given repo_id, preserving other repos in --out.
  --repos-file <path>  Path to void-community-repos.tsv.
  --out <path>         Path to output void-community.tsv.
  -h, --help           Show this help.
HELP
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --repo)
      [ "$#" -ge 2 ] || {
        echo "error: --repo requires a value" >&2
        exit 1
      }
      ONLY_REPO="$2"
      shift 2
      ;;
    --repo=*)
      ONLY_REPO="${1#*=}"
      shift
      ;;
    --repos-file)
      [ "$#" -ge 2 ] || {
        echo "error: --repos-file requires a value" >&2
        exit 1
      }
      REPOS_FILE="$2"
      shift 2
      ;;
    --repos-file=*)
      REPOS_FILE="${1#*=}"
      shift
      ;;
    --out)
      [ "$#" -ge 2 ] || {
        echo "error: --out requires a value" >&2
        exit 1
      }
      OUT_FILE="$2"
      shift 2
      ;;
    --out=*)
      OUT_FILE="${1#*=}"
      shift
      ;;
    *)
      echo "error: unknown option: $1" >&2
      exit 1
      ;;
  esac
done

if [ ! -f "$REPOS_FILE" ]; then
  echo "error: repos file not found: $REPOS_FILE" >&2
  exit 1
fi

if ! command -v xbps-query > /dev/null 2>&1; then
  echo "error: xbps-query not found in PATH" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-sync-community.XXXXXX")"
cleanup() {
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

ROWS_FILE="${WORK_DIR}/rows.tsv"
: > "$ROWS_FILE"

matched_repo=0
while IFS=$'\t' read -r repo_id repo_url _crc_profile _arch _notes; do
  [ -n "$repo_id" ] || continue
  case "$repo_id" in
    repo_id | \#*) continue ;;
  esac
  if [ -n "$ONLY_REPO" ] && [ "$repo_id" != "$ONLY_REPO" ]; then
    continue
  fi
  matched_repo=1

  raw_file="${WORK_DIR}/${repo_id}.raw"
  if ! xbps-query -M -R -i --repository="$repo_url" -s "" > "$raw_file"; then
    echo "error: failed to query repo '${repo_id}' (${repo_url})" >&2
    exit 1
  fi

  awk -v repo_id="$repo_id" -v repo_url="$repo_url" '
    function sanitize(s) {
      gsub(/[\r\n\t]+/, " ", s)
      gsub(/  +/, " ", s)
      sub(/^ +/, "", s)
      sub(/ +$/, "", s)
      return s
    }
    /^\[[-*]\] / {
      line = substr($0, 5)
      if (!match(line, /^[^[:space:]]+/)) next
      pkgver = substr(line, RSTART, RLENGTH)
      desc = substr(line, RSTART + RLENGTH)
      desc = sanitize(desc)
      gsub(/^"|"$/, "", desc)
      if (desc == "" || desc == "-") desc = pkg

      # Strip trailing -<version>_<rev> from pkgver
      pkg = pkgver
      sub(/-[^-]+_[0-9]+$/, "", pkg)
      if (pkg == "") next

      key = pkg "\t" repo_id
      if (seen[key]++) next
      printf "%s\t%s\t%s\t%s\t%s\t\n", pkg, desc, repo_id, tolower(repo_id), repo_url
    }
  ' "$raw_file" >> "$ROWS_FILE"
done < "$REPOS_FILE"

if [ "$matched_repo" -eq 0 ]; then
  if [ -n "$ONLY_REPO" ]; then
    echo "error: repo_id '${ONLY_REPO}' not found in ${REPOS_FILE}" >&2
  else
    echo "error: no repositories found in ${REPOS_FILE}" >&2
  fi
  exit 1
fi

if [ -n "$ONLY_REPO" ] && [ -f "$OUT_FILE" ]; then
  awk -F'\t' -v target="$ONLY_REPO" '
    NR == 1 && $1 == "pkg" { next }
    NF == 6 && $3 != target { print }
  ' "$OUT_FILE" >> "$ROWS_FILE"
fi

SORTED_FILE="${WORK_DIR}/sorted.tsv"
{
  printf 'pkg\tdesc\trepo_id\ttags\trepo_url\tlong_desc\n'
  LC_ALL=C sort -t $'\t' -k1,1 -k3,3 -u "$ROWS_FILE"
} > "$SORTED_FILE"

mkdir -p "$(dirname "$OUT_FILE")"
TMP_OUT="${OUT_FILE}.tmp.$$"
cp "$SORTED_FILE" "$TMP_OUT"
mv -f "$TMP_OUT" "$OUT_FILE"
