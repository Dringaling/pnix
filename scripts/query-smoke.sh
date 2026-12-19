#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/query-smoke.sh - Run the query fixture (tests/core/search/query-fixture.tsv)
# against libexec/pnix-core.
#
# Usage: query-smoke.sh [--dist <void-official.tsv>] [--verbose]
#   (default)  mode=repo : uses the real pnix-profiles catalog.
#   --dist F   mode=smoke: copies the catalog, replaces void/void-official.tsv with F.
# Assertions: top1 | any10 | forbid (--explain must not contain #tag) | nonzero.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" > /dev/null 2>&1 && pwd)"
PNIX_ROOT="$(cd -P "${SCRIPT_DIR}/.." > /dev/null 2>&1 && pwd)"
CORE="${PNIX_CORE_BIN:-${PNIX_ROOT}/libexec/pnix-core}"
FIXTURE="${PNIX_QUERY_FIXTURE:-${PNIX_ROOT}/tests/core/search/query-fixture.tsv}"

DIST=""
VERBOSE=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --dist)
      DIST="${2:?--dist needs a file}"
      shift 2
      ;;
    --verbose)
      VERBOSE=1
      shift
      ;;
    -h | --help)
      sed -n 4,12p "${BASH_SOURCE[0]}"
      exit 0
      ;;
    *)
      echo "error: unknown option $1" >&2
      exit 1
      ;;
  esac
done

[ -x "$CORE" ] || {
  echo "skip: $CORE not built (make build-core)" >&2
  exit 77
}

if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
  SRC_PROFILES="$PNIX_PROFILES_ROOT"
else
  SRC_PROFILES="${PNIX_ROOT}/../pnix-profiles"
fi

mode="repo"
export PNIX_ROOT
PROFILES="$SRC_PROFILES"
tmp=""
if [ -n "$DIST" ]; then
  [ -f "$DIST" ] || {
    echo "skip: $DIST missing" >&2
    exit 77
  }
  mode="smoke"
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  mkdir -p "$tmp/catalog/void"
  cp -R "$SRC_PROFILES/catalog/." "$tmp/catalog/"
  cp -R "$SRC_PROFILES/cached_profiles" "$tmp/cached_profiles"
  cp "$DIST" "$tmp/catalog/void/void-official.tsv"
  PROFILES="$tmp"
fi
export PNIX_PROFILES_ROOT="$PROFILES"
export PNIX_LOCAL_PROFILES_ROOT="${tmp:-${TMPDIR:-/tmp}}/no-local"

q() { "$CORE" query --distro void --scope all --source available --format tsv --width 200 --query "$1" 2> /dev/null || true; }

rc=0
total=0
while IFS=$'\t' read -r query kind arg qmode; do
  case "$query" in '' | '#'*) continue ;; esac
  case "$qmode" in both | "$mode") ;; *) continue ;; esac
  total=$((total + 1))
  out="$(q "$query")"
  hits="$(printf '%s' "$out" | grep -c . || true)"
  top="$(printf '%s\n' "$out" | head -n 10 | cut -f2 | tr '\n' ' ')"
  ok=0
  case "$kind" in
    top1) [ "$(printf '%s\n' "$out" | head -n 1 | cut -f2)" = "$arg" ] && ok=1 ;;
    any10)
      top10_names="$(printf '%s\n' "$out" | head -n 10 | cut -f2)"
      grep -Eqx "$arg" <<< "$top10_names" && ok=1
      ;;
    nonzero) [ "$hits" -gt 0 ] && ok=1 ;;
    forbid)
      expl="$("$CORE" query --distro void --explain --query "$query" 2> /dev/null || true)"
      grep -q "groups:.*${arg}\b" <<< "$expl" || ok=1
      ;;
    *)
      echo "error: bad assertion $kind" >&2
      exit 1
      ;;
  esac
  if [ "$ok" -eq 1 ]; then
    [ "$VERBOSE" -eq 0 ] || printf 'ok   [%s] %s (%s hits) top: %s\n' "$kind" "$query" "$hits" "$top"
  else
    printf 'FAIL [%s %s] %s (%s hits) top: %s\n' "$kind" "$arg" "$query" "$hits" "$top" >&2
    rc=1
  fi
done < "$FIXTURE"
echo "query-smoke ($mode): $total assertions, rc=$rc"
exit "$rc"
