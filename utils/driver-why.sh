#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# Shared backend-neutral driver logic for *ix-why.sh.

[ -n "${_PNIX_DRIVER_WHY_LOADED:-}" ] && return 0
_PNIX_DRIVER_WHY_LOADED=1

pnix_driver_why_main() {
  local profiles_dir target
  profiles_dir="$(pnix_local_profiles_dir)"

  if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
    show_help "$(basename "$0")"
    return 0
  fi

  target="${1:-}"
  if [ -z "$target" ]; then
    log_err_t msg.missing_package_name
    return 1
  fi

  pnix_msg msg.tracing_package "$target"
  echo ""

  # One installed-package query for all matches below.
  local -A installed=()
  local pkg_name
  while IFS= read -r pkg_name; do
    [ -n "$pkg_name" ] && installed["$pkg_name"]=1
  done < <(backend_installed_pkg_names)

  local found=0
  local conf match stage_match src_source st stage_deps status
  while IFS= read -r conf; do
    [ -n "$conf" ] || continue

    NAME=""
    VERSION=""
    DESC=""
    DEPS=""
    PRE_DEPS=""
    SRC_DEPS=""
    # shellcheck disable=SC1090
    . "$conf" 2> /dev/null || true

    # Match target as a whole token (optionally followed by a version operator).
    match=$(printf '%s\n' "${DEPS:-}" \
      | sed -e 's/#.*//' \
      | grep -E "(^|[[:space:]])${target}([<>=~].*)?([[:space:]]|$)" || true)
    stage_match=""
    src_source=""

    # Source-built packages (e.g. SRC_DEPS) are handled by backend adapters that support them.
    if [ -z "$match" ]; then
      if src_source="$(backend_why_src_match "$target" "${SRC_DEPS:-}")"; then
        match="$target"
      else
        src_source=""
      fi
    fi

    # Pre-requisite stages count too; report which stage declares the package.
    if [ -z "$match" ] && [ -n "${PRE_DEPS:-}" ]; then
      while IFS=$'\t' read -r st stage_deps; do
        [ -n "$st" ] || continue
        if printf '%s\n' "$stage_deps" \
          | grep -Eq "(^|[[:space:]])${target}([<>=~].*)?([[:space:]]|$)"; then
          match="$target"
          stage_match="$st"
          break
        fi
      done <<< "$(pnix_pre_deps_stages "$PRE_DEPS")"
    fi

    if [ -n "$match" ]; then
      found=1
      pkg_name="$(pnix_pkg_name "${NAME:-}" 2> /dev/null || true)"
      if [ -n "$pkg_name" ] && [[ -v installed["$pkg_name"] ]]; then
        status="$(pnix_msg msg.why_status_active)"
      else
        status="$(pnix_msg msg.why_status_unregistered)"
      fi
      pnix_msg msg.why_profile "${NAME:-$(basename "$conf")}"
      pnix_msg msg.why_package "${pkg_name:-?}"
      if [ -n "$stage_match" ]; then
        pnix_msg msg.why_stage "$stage_match"
      fi
      if [ -n "$src_source" ]; then
        pnix_msg msg.why_source "$src_source"
      fi
      pnix_msg msg.why_version "${VERSION:-1.0}"
      pnix_msg msg.why_status "$status"
      pnix_msg msg.why_purpose "${DESC:-$(pnix_msg msg.why_no_desc)}"
      pnix_msg msg.why_path "$(readlink -f "$conf")"
      echo "    --------------------------------------------------"
    fi
  done < <(pnix_profile_confs "$profiles_dir")

  # Also check reverse dependencies for pnix metapackages owned by another token/user.
  local cur_token rpkg rtok rprof ruid ruser
  cur_token="$(pnix_token 2> /dev/null || true)"
  local -a other_holders=()
  local -A seen_holder=()
  while IFS= read -r rpkg; do
    [ -n "$rpkg" ] || continue
    pnix_pkg_name_matches "$rpkg" any || continue
    rtok="$(pnix_pkg_token_from_name "$rpkg" 2> /dev/null || true)"
    [ -n "$rtok" ] || continue
    if [ -n "$cur_token" ] && [ "$rtok" = "$cur_token" ]; then
      continue
    fi
    if [ -z "${seen_holder[$rpkg]:-}" ]; then
      seen_holder["$rpkg"]=1
      other_holders+=("$rpkg")
    fi
  done < <(backend_why_rdeps "$target")

  if [ ${#other_holders[@]} -gt 0 ]; then
    found=1
    pnix_msg msg.why_other_token_header "$target"
    for rpkg in "${other_holders[@]}"; do
      rtok="$(pnix_pkg_token_from_name "$rpkg" 2> /dev/null || true)"
      rprof="$(pnix_pkg_meta_get "$rpkg" PROFILE 2> /dev/null || pnix_pkg_profile_from_name "$rpkg" 2> /dev/null || printf '%s' "$rpkg")"
      ruid="$(pnix_pkg_meta_get "$rpkg" OWNER_UID 2> /dev/null || true)"
      ruser="$(pnix_pkg_meta_get "$rpkg" OWNER_USER 2> /dev/null || true)"
      if [ -n "$ruid" ]; then
        pnix_msg msg.why_other_token_entry "$rprof" "$rpkg" "${ruser:-?}" "$ruid" "$rtok"
      else
        pnix_msg msg.why_other_token_entry_unknown "$rprof" "$rpkg" "$rtok"
      fi
    done
  fi

  if [ "$found" -eq 0 ]; then
    pnix_msg msg.why_not_found "$target"
    pnix_msg msg.why_not_found_hint
  fi
}
