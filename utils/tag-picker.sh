#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/tag-picker.sh - Taxonomy tag validation and interactive fzf tag picker (--multi=6).

pnix_taxonomy_file() {
  if [ -n "${PNIX_TAXONOMY:-}" ] && [ -f "$PNIX_TAXONOMY" ]; then
    printf '%s\n' "$PNIX_TAXONOMY"
    return 0
  fi
  local root="${PNIX_PROFILES_ROOT:-}"
  if [ -z "$root" ] && [ -n "${PNIX_ROOT:-}" ]; then
    if [ -f "${PNIX_ROOT}/catalog/taxonomy.toml" ]; then
      root="${PNIX_ROOT}"
    elif [ -f "${PNIX_ROOT}/pnix-profiles/catalog/taxonomy.toml" ]; then
      root="${PNIX_ROOT}/pnix-profiles"
    elif [ -f "${PNIX_ROOT}/../pnix-profiles/catalog/taxonomy.toml" ]; then
      root="${PNIX_ROOT}/../pnix-profiles"
    fi
  fi
  if [ -n "$root" ] && [ -f "${root}/catalog/taxonomy.toml" ]; then
    printf '%s\n' "${root}/catalog/taxonomy.toml"
    return 0
  fi
  return 1
}

# Print "<tag>\t<desc>" lines from taxonomy.toml in file order.
pnix_taxonomy_list() {
  local tax
  tax="$(pnix_taxonomy_file)" || return 1
  awk '
    /^\[tags\]/ { in_tags = 1; next }
    /^\[/ { in_tags = 0; next }
    in_tags && /^[a-z0-9][a-z0-9-]*[ \t]*=/ {
      line = $0
      tag = line
      sub(/[ \t]*=.*/, "", tag)
      desc = line
      sub(/^[^=]*=[ \t]*"/, "", desc)
      sub(/"[ \t]*$/, "", desc)
      printf "%s\t%s\n", tag, desc
    }
  ' "$tax"
}

# Suggest the closest valid tag from taxonomy.toml using Levenshtein distance.
pnix_taxonomy_suggest() {
  local bad="${1:-}" tax
  [ -n "$bad" ] || return 0
  tax="$(pnix_taxonomy_file)" || return 0
  pnix_taxonomy_list | awk -F'\t' -v bad="$(printf '%s' "$bad" | tr '[:upper:]' '[:lower:]')" '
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
    BEGIN { best = ""; best_d = 999 }
    {
      d = lev(bad, $1)
      if (d < best_d) { best_d = d; best = $1 }
    }
    END { if (best != "" && best_d <= 3) print best }
  '
}

# Validate a comma/space-separated tag list against taxonomy.toml and count bounds.
# Usage: pnix_tags_validate "<tags>" [min=1] [max=6]
pnix_tags_validate() {
  local raw="${1:-}" min="${2:-1}" max="${3:-6}"
  local norm tok count=0 suggest="" tax=""
  local -A seen=() valid_map=()
  norm="${raw//,/ }"

  if tax="$(pnix_taxonomy_file 2> /dev/null)"; then
    while IFS=$'\t' read -r tok _; do
      [ -n "$tok" ] && valid_map["$tok"]=1
    done < <(pnix_taxonomy_list)
  fi

  for tok in $norm; do
    [ -n "$tok" ] || continue
    if ! [[ "$tok" =~ ^[a-z0-9][a-z0-9-]*$ ]]; then
      suggest="$(pnix_taxonomy_suggest "$tok")"
      log_err_t msg.profile_tag_invalid "$tok" "${suggest:--}"
      return 1
    fi
    if [ -n "${seen[$tok]:-}" ]; then
      log_err_t msg.profile_tag_duplicate "$tok"
      return 1
    fi
    seen["$tok"]=1
    if [ -n "$tax" ] && [ -z "${valid_map[$tok]+x}" ]; then
      suggest="$(pnix_taxonomy_suggest "$tok")"
      log_err_t msg.profile_tag_invalid "$tok" "${suggest:--}"
      return 1
    fi
    count=$((count + 1))
  done

  if [ "$count" -lt "$min" ] || [ "$count" -gt "$max" ]; then
    log_err_t msg.profile_tags_count_range "$count" "$min" "$max"
    return 1
  fi
  return 0
}

# Interactive fzf tag picker (--multi=6) with pre-selection and live preview.
# Usage: pnix_pick_tags [--current "<tags>"] [--layout reverse|default]
pnix_pick_tags() {
  local current="" layout="reverse"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --current)
        current="${2:-}"
        shift 2
        ;;
      --layout)
        layout="${2:-reverse}"
        shift 2
        ;;
      *) shift ;;
    esac
  done

  local fzf_bin=""
  if declare -F pnix_ui_tool > /dev/null 2>&1; then
    fzf_bin="$(pnix_ui_tool fzf 2> /dev/null || true)"
  elif [ -n "${PNIX_FZF_BIN:-}" ] && [ -x "${PNIX_FZF_BIN}" ]; then
    fzf_bin="${PNIX_FZF_BIN}"
  fi
  if [ -z "$fzf_bin" ]; then
    fzf_bin="$(command -v fzf 2> /dev/null || true)"
  fi
  [ -n "$fzf_bin" ] && [ -x "$fzf_bin" ] || return 1

  local -a all_lines=() valid_cur=() invalid_cur=() ordered_lines=()
  local -A desc_map=() cur_seen=()
  local line tg desc tok

  mapfile -t all_lines < <(pnix_taxonomy_list)
  [ "${#all_lines[@]}" -gt 0 ] || return 1

  for line in "${all_lines[@]}"; do
    IFS=$'\t' read -r tg desc <<< "$line"
    [ -n "$tg" ] && desc_map["$tg"]="$desc"
  done

  local norm_cur="${current//,/ }"
  for tok in $norm_cur; do
    [ -n "$tok" ] || continue
    [ -n "${cur_seen[$tok]:-}" ] && continue
    cur_seen["$tok"]=1
    if [ -n "${desc_map[$tok]+x}" ]; then
      valid_cur+=("$tok")
    else
      invalid_cur+=("$tok")
    fi
  done

  # Put valid existing tags at the top so load-bind pre-selects exact N items.
  local -A top_set=()
  for tok in "${valid_cur[@]}"; do
    ordered_lines+=("${tok}"$'\t'"${desc_map[$tok]}")
    top_set["$tok"]=1
  done
  for line in "${all_lines[@]}"; do
    IFS=$'\t' read -r tg _ <<< "$line"
    [ -z "${top_set[$tg]:-}" ] && ordered_lines+=("$line")
  done

  local cur_display="(none)"
  [ -n "$norm_cur" ] && cur_display="$(printf '%s' "$norm_cur" | tr ' ' ',' | sed 's/,,*/,/g; s/^,//; s/,$//')"
  local invalid_display=""
  if [ "${#invalid_cur[@]}" -gt 0 ]; then
    invalid_display="$(
      IFS=,
      printf '%s' "${invalid_cur[*]}"
    )"
  fi

  local preview_cmd
  preview_cmd='printf "Current TAGS: %s\n" "${PNIX_TAG_CURRENT:-(none)}"; if [ "${FZF_SELECT_COUNT:-0}" -eq 0 ]; then printf "Selected: (none)\n"; else printf "Selected: %s\n" "$(printf "%s\n" {+1} | paste -sd, -)"; fi; if [ -n "${PNIX_TAG_INVALID:-}" ]; then printf "\nWARNING — invalid/deprecated tags (will be removed on save): %s\n" "$PNIX_TAG_INVALID"; fi'

  local -a fzf_args=(
    --multi=6
    --delimiter=$'\t'
    "--with-nth=1,2"
    --layout="$layout"
    --prompt="tags (1..6)> "
    --preview="$preview_cmd"
    --preview-window="down:5:wrap"
  )

  local n_pre="${#valid_cur[@]}"
  if [ "$n_pre" -gt 0 ]; then
    local step="toggle+down"
    [ "$layout" = "default" ] && step="toggle+up"
    local bind_seq="" i
    for ((i = 0; i < n_pre; i++)); do
      bind_seq="${bind_seq:+${bind_seq}+}${step}"
    done
    fzf_args+=(--bind "load:${bind_seq}")
  fi

  local picked="" rc=0
  picked="$(
    printf '%s\n' "${ordered_lines[@]}" \
      | PNIX_TAG_CURRENT="$cur_display" PNIX_TAG_INVALID="$invalid_display" \
        "$fzf_bin" "${fzf_args[@]}"
  )" || rc=$?

  if [ "$rc" -ne 0 ] || [ -z "$picked" ]; then
    return 1
  fi

  local out
  out="$(printf '%s\n' "$picked" | cut -f1 | awk 'NF && !seen[$0]++' | paste -sd, -)"
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}
