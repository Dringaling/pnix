#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/sync-profiles-catalog.sh - Generate catalog/<distro>/<distro>-profiles.tsv from upstream cached_profiles.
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

DISTRO="${PNIX_DISTRO:-void}"
OUT_FILE=""

usage() {
  cat << 'HELP'
Usage: sync-profiles-catalog.sh [--distro <name>] [--out <path>]

Scan upstream cached_profiles/<distro>/ and write a deterministic 7-column TSV:
  name	desc	guide	version	tags	conf_relpath	long_desc

Options:
  --distro <name>  Distro name (default: void).
  --out <path>     Output TSV path (default: <PNIX_PROFILES_ROOT>/catalog/<distro>/<distro>-profiles.tsv).
  -h, --help       Show this help.
HELP
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    --distro)
      [ "$#" -ge 2 ] || {
        echo "error: --distro requires a value" >&2
        exit 1
      }
      DISTRO="$2"
      shift 2
      ;;
    --distro=*)
      DISTRO="${1#*=}"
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

[ -n "$OUT_FILE" ] || OUT_FILE="${PNIX_PROFILES_ROOT}/catalog/${DISTRO}/${DISTRO}-profiles.tsv"
SRC_DIR="${PNIX_PROFILES_ROOT}/cached_profiles/${DISTRO}"

if [ ! -d "$SRC_DIR" ]; then
  echo "error: cached_profiles directory not found: $SRC_DIR" >&2
  exit 1
fi

# shellcheck source=../utils/list.sh
. "${PNIX_ROOT}/utils/list.sh"

sanitize_tsv() {
  local s="${1:-}"
  s="${s//$'\r'/ }"
  s="${s//$'\n'/ }"
  s="${s//$'\t'/ }"
  s="$(printf '%s' "$s" | sed -e 's/  \+/ /g' -e 's/^ //' -e 's/ $//')"
  if [ "$s" = "-" ]; then
    s=""
  fi
  printf '%s' "$s"
}

sanitize_tags() {
  local raw="${1:-}"
  raw="$(sanitize_tsv "$raw")"
  [ -n "$raw" ] || return 0
  printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | tr ', ' '\n' | awk '
    NF > 0 && $1 != "-" && !seen[$1]++ {
      if (out != "") out = out ","
      out = out $1
    }
    END { printf "%s", out }
  '
}

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-sync-profiles.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
ROWS_FILE="${WORK_DIR}/rows.tsv"
: > "$ROWS_FILE"

shopt -s nullglob
for entry in "$SRC_DIR"/*; do
  conf=""
  if [ -d "$entry" ]; then
    base="$(basename "$entry")"
    if [ -f "${entry}/${base}.conf" ]; then
      conf="${entry}/${base}.conf"
    else
      for c in "$entry"/*.conf; do
        conf="$c"
        break
      done
    fi
  elif [[ "$entry" == *.conf ]]; then
    conf="$entry"
  fi
  [ -n "$conf" ] && [ -f "$conf" ] || continue

  name="$(basename "$conf" .conf)"
  version="$(pnix_list_field "$conf" VERSION || true)"
  desc="$(pnix_list_field "$conf" DESC || true)"
  guide="$(pnix_list_block "$conf" GUIDE || true)"
  long_desc="$(pnix_list_block "$conf" LONG_DESC || true)"
  tags="$(pnix_list_field "$conf" TAGS || true)"
  relpath="${conf#"${PNIX_PROFILES_ROOT}/"}"

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$(sanitize_tsv "$name")" \
    "$(sanitize_tsv "$desc")" \
    "$(sanitize_tsv "$guide")" \
    "$(sanitize_tsv "$version")" \
    "$(sanitize_tags "$tags")" \
    "$relpath" \
    "$(sanitize_tsv "$long_desc")" >> "$ROWS_FILE"
done
shopt -u nullglob

SORTED_FILE="${WORK_DIR}/sorted.tsv"
{
  printf 'name\tdesc\tguide\tversion\ttags\tconf_relpath\tlong_desc\n'
  LC_ALL=C sort -t $'\t' -k1,1 -u "$ROWS_FILE"
} > "$SORTED_FILE"

mkdir -p "$(dirname "$OUT_FILE")"
TMP_OUT="${OUT_FILE}.tmp.$$"
cp "$SORTED_FILE" "$TMP_OUT"
mv -f "$TMP_OUT" "$OUT_FILE"
