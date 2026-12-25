#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# scripts/catalog-taxonomy-check.sh - Validate catalog tags against taxonomy.toml (SSOT).
#
# Checks keyword-map.tsv, <distro>-profiles.tsv, <distro>-official.tsv and
# <distro>-recommend.tsv under PNIX_PROFILES_ROOT/catalog. Read-only.
# Taxonomy path: PNIX_TAXONOMY or <PROFILES_ROOT>/catalog/taxonomy.toml.
# When the taxonomy file is missing (release tarball), tag-membership checks are
# skipped with a warning; structural keyword-map checks still run.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -P "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" > /dev/null 2>&1 && pwd)"
PNIX_ROOT="$(cd -P "${SCRIPT_DIR}/.." > /dev/null 2>&1 && pwd)"

DISTRO="void"
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      echo "Usage: catalog-taxonomy-check.sh [--distro <name>]"
      exit 0
      ;;
    --distro)
      DISTRO="${2:?--distro needs a value}"
      shift 2
      ;;
    --distro=*)
      DISTRO="${1#*=}"
      shift
      ;;
    *)
      echo "error: unknown option $1" >&2
      exit 1
      ;;
  esac
done

if [ -n "${PNIX_PROFILES_ROOT:-}" ]; then
  PROFILES_ROOT="$PNIX_PROFILES_ROOT"
elif [ -d "${PNIX_ROOT}/../pnix-profiles" ]; then
  PROFILES_ROOT="${PNIX_ROOT}/../pnix-profiles"
else
  PROFILES_ROOT="${PNIX_ROOT}/pnix-profiles"
fi
CATALOG="${PROFILES_ROOT}/catalog"
if [ -n "${PNIX_TAXONOMY:-}" ]; then
  TAXONOMY="$PNIX_TAXONOMY"
else
  TAXONOMY="${CATALOG}/taxonomy.toml"
fi
LANG_DIR="${PNIX_LANG_DIR:-${PNIX_ROOT}/lang}"

# Tags too broad to stand alone inside an OR expansion (top-15 by frequency + roles).
BROAD="cli sys dev gui toolkit text desktop lang net daemon i18n devel tui media build viewer player"

tax_file="$(mktemp)"
trap 'rm -f "$tax_file"' EXIT
have_tax=0
if [ -f "$TAXONOMY" ]; then
  awk '/^\[tags\]/{t=1;next} /^\[/{t=0} t && /^[a-z0-9]+[ \t]*=/{sub(/[ \t]*=.*/,"");print}' "$TAXONOMY" > "$tax_file"
  have_tax=1
else
  echo "warn: taxonomy not found at $TAXONOMY; skipping tag-membership checks" >&2
fi

rc=0

# --- keyword-map.tsv (A1-A6) ---
km="${CATALOG}/keyword-map.tsv"
if [ -f "$km" ]; then
  awk -F'\t' -v have_tax="$have_tax" -v taxf="$tax_file" -v broad="$BROAD" '
    BEGIN {
      if (have_tax == 1) while ((getline l < taxf) > 0) tax[l] = 1
      n = split(broad, b, " "); for (i = 1; i <= n; i++) bd[b[i]] = 1
      split("thu nen anh", hj, " "); for (i in hj) hijack[hj[i]] = 1
    }
    function err(m) { printf "error: %s:%d: %s\n", FILENAME, NR, m > "/dev/stderr"; bad = 1 }
    NR == 1 { next }
    /^#/ || /^[ \t]*$/ { next }
    {
      phrase = $1; ex = $2
      if (NF != 2) { err("expected 2 columns"); next }
      if (phrase !~ /^[a-z0-9][a-z0-9 +._-]*[a-z0-9]$|^[a-z0-9]$/ || phrase ~ /  /) err("phrase not normalized ASCII lowercase: " phrase)
      words = split(phrase, w, " ")
      if (words > 4) err("phrase longer than 4 words: " phrase)
      if (words == 1 && (phrase in hijack)) err("token-hijacking 1-word phrase: " phrase)
      key = phrase
      if (key in seen) err("duplicate phrase (first at line " seen[key] "): " phrase)
      else seen[key] = NR
      plus = (ex ~ /\+/)
      nelem = gsub(/,/, ",", ex) + 1
      ng = split(ex, groups, /\+/)
      total = 0
      for (g = 1; g <= ng; g++) {
        gsub(/^[ \t]+|[ \t]+$/, "", groups[g])
        ne = split(groups[g], el, ",")
        total += ne
        for (e = 1; e <= ne; e++) {
          t = el[e]; gsub(/^[ \t]+|[ \t]+$/, "", t)
          if (t == "") { err("empty OR element in: " ex); continue }
          if (substr(t, 1, 1) == "#") {
            tg = substr(t, 2)
            if (have_tax == 1 && !(tg in tax)) err("unknown tag #" tg)
            if (!plus && (tg in bd) && nelem > 2) err("broad tag #" tg " must not stand alone in OR (use +; 2-element redirects allowed)")
          }
        }
      }
      if (total > 8) err("more than 8 OR elements: " ex)
    }
    END { exit bad }
  ' "$km" || rc=1
fi

# --- profiles / official / community tags (A7, A8) ---
check_tags() {
  local file="$1" kind="$2"
  [ -f "$file" ] || return 0
  awk -F'\t' -v kind="$kind" -v have_tax="$have_tax" -v taxf="$tax_file" '
    function min3(a, b, c) { return (a < b ? (a < c ? a : c) : (b < c ? b : c)) }
    function lev(s, t,    m, n, i, j, cost, d) {
      m = length(s); n = length(t)
      for (i = 0; i <= m; i++) d[i, 0] = i
      for (j = 0; j <= n; j++) d[0, j] = j
      for (i = 1; i <= m; i++) {
        for (j = 1; j <= n; j++) {
          cost = (substr(s, i, 1) == substr(t, j, 1)) ? 0 : 1
          d[i, j] = min3(d[i-1, j] + 1, d[i, j-1] + 1, d[i-1, j-1] + cost)
        }
      }
      return d[m, n]
    }
    function suggest(bad,    k, d, best, best_d, low) {
      low = tolower(bad)
      best = ""; best_d = 999
      for (k in tax) {
        d = lev(low, k)
        if (d < best_d) { best_d = d; best = k }
      }
      return (best != "" && best_d <= 3) ? best : ""
    }
    BEGIN { if (have_tax == 1) while ((getline l < taxf) > 0) tax[l] = 1 }
    function err(m) { printf "error: %s:%d: %s\n", FILENAME, NR, m > "/dev/stderr"; bad = 1 }
    NR == 1 {
      tag_col = 4
      for (i = 1; i <= NF; i++) if ($i == "tags") tag_col = i
      next
    }
    {
      raw = $tag_col; gsub(/,/, " ", raw)
      n = split(raw, t, " ")
      if (n == 0) err("empty tags for " $1)
      if (kind == "profile" && n > 0 && (n < 2 || n > 6)) err("profile " $1 " must have 2-6 tags (has " n ")")
      for (i = 1; i <= n; i++) {
        if (t[i] == "pnix") err("legacy tag pnix in " $1)
        else if (have_tax == 1 && !(t[i] in tax)) {
          s = suggest(t[i])
          if (s != "") err("tag " t[i] " of " $1 " not in taxonomy (did you mean: " s "?)")
          else err("tag " t[i] " of " $1 " not in taxonomy")
        }
        if (seen_tag[NR, t[i]]++) err("duplicate tag " t[i] " in " $1)
      }
    }
    END { exit bad }
  ' "$file" || rc=1
}
check_tags "${CATALOG}/${DISTRO}/${DISTRO}-profiles.tsv" profile
check_tags "${CATALOG}/${DISTRO}/${DISTRO}-official.tsv" package
check_tags "${CATALOG}/${DISTRO}/${DISTRO}-community.tsv" package

# --- recommend rules (A9) ---
rec="${CATALOG}/${DISTRO}/${DISTRO}-recommend.tsv"
if [ -f "$rec" ]; then
  profs="$(mktemp)"
  pkgs="$(mktemp)"
  trap 'rm -f "$tax_file" "$profs" "$pkgs"' EXIT
  if [ -f "${CATALOG}/${DISTRO}/${DISTRO}-profiles.tsv" ]; then
    cut -f1 "${CATALOG}/${DISTRO}/${DISTRO}-profiles.tsv" | tail -n +2 >> "$profs"
  fi
  for pdir in "${PROFILES_ROOT}/cached_profiles/${DISTRO}" "${PROFILES_ROOT}/profiles/${DISTRO}"; do
    if [ -d "$pdir" ]; then
      for d in "$pdir"/*; do
        [ -e "$d" ] && basename "$d" >> "$profs"
      done
    fi
  done
  for f in "${CATALOG}/${DISTRO}/${DISTRO}-official.tsv" "${CATALOG}/${DISTRO}/${DISTRO}-community.tsv"; do
    [ -f "$f" ] && cut -f1 "$f" | tail -n +2 >> "$pkgs"
  done
  awk -F'\t' -v have_tax="$have_tax" -v taxf="$tax_file" -v profiles="$profs" -v pkgs="$pkgs" \
    -v langdir="$LANG_DIR" '
    BEGIN {
      if (have_tax == 1) while ((getline l < taxf) > 0) tax[l] = 1
      while ((getline l < profiles) > 0) prof[l] = 1
      while ((getline l < pkgs) > 0) pk[l] = 1
      split("en vi", langs, " ")
      for (i = 1; i <= 2; i++) {
        f = langdir "/" langs[i] "/log/recommend.log"
        while ((getline l < f) > 0) {
          if (match(l, /^msg\.recommend_reason_[a-z0-9_]+\|/)) {
            k = substr(l, 22, RLENGTH - 22); rk[langs[i], k] = 1
          }
        }
      }
    }
    function err(m) { printf "error: %s:%d: %s\n", FILENAME, NR, m > "/dev/stderr"; bad = 1 }
    NR == 1 { next }
    {
      if ($1 == "tag") { if (have_tax == 1 && !($2 in tax)) err("source tag " $2 " not in taxonomy") }
      else if ($1 == "profile") { if (!($2 in prof)) err("source profile " $2 " not found") }
      if ($3 == "profile" && !($4 in prof)) err("target profile " $4 " not found")
      if ($3 == "package" && !($4 in pk)) err("target package " $4 " not in catalog")
      if ($3 == "tag" && have_tax == 1 && !($4 in tax)) err("target tag " $4 " not in taxonomy")
      for (i = 1; i <= 2; i++) if (!((langs[i], $6) in rk)) err("reason_key " $6 " missing in lang/" langs[i])
    }
    END { exit bad }
  ' "$rec" || rc=1
fi

exit "$rc"
