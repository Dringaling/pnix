#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
# utils/update-release.sh - release-tarball self-update helpers for pnix.

pnix_release_manifest_get() {
  local dir="${1:-}" key="${2:-}" file line k v
  [ -n "$dir" ] && [ -n "$key" ] || return 1
  file="${dir}/MANIFEST"
  [ -f "$file" ] && [ -r "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line%$'\r'}"
    case "$line" in
      '' | '#'*) continue ;;
      *=*)
        k="${line%%=*}"
        v="${line#*=}"
        if [ "$k" = "$key" ]; then
          printf '%s\n' "$v"
          return 0
        fi
        ;;
    esac
  done < "$file"
  return 1
}

pnix_release_is_tarball() {
  local dir="${1:-}" ver
  [ -n "$dir" ] || return 1
  ver="$(pnix_release_manifest_get "$dir" version 2> /dev/null || true)"
  [[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
}

# Compare two SemVer strings (optional leading 'v').
# Returns: 0 when v1 < v2, 1 when v1 == v2, 2 when v1 > v2, 3 when invalid.
pnix_release_version_cmp() {
  local v1="${1#v}" v2="${2#v}"
  local a1 b1 c1 a2 b2 c2
  [[ "$v1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 3
  [[ "$v2" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 3
  IFS='.' read -r a1 b1 c1 <<< "$v1"
  IFS='.' read -r a2 b2 c2 <<< "$v2"
  a1=$((10#$a1))
  b1=$((10#$b1))
  c1=$((10#$c1))
  a2=$((10#$a2))
  b2=$((10#$b2))
  c2=$((10#$c2))
  if [ "$a1" -ne "$a2" ]; then
    [ "$a1" -lt "$a2" ] && return 0 || return 2
  fi
  if [ "$b1" -ne "$b2" ]; then
    [ "$b1" -lt "$b2" ] && return 0 || return 2
  fi
  if [ "$c1" -ne "$c2" ]; then
    [ "$c1" -lt "$c2" ] && return 0 || return 2
  fi
  return 1
}

pnix_release_repo() {
  pnix_setting PNIX_SELF_UPDATE_RELEASE_REPO "Dringaling/pnix"
}

pnix_release_fetch_url() {
  local url="${1:-}" dest="${2:-}" curl_bin
  [ -n "$url" ] && [ -n "$dest" ] || return 1
  curl_bin="${PNIX_SELF_UPDATE_CURL_BIN:-curl}"
  if command -v "$curl_bin" > /dev/null 2>&1; then
    "$curl_bin" -fsSL --max-time 15 "$url" -o "$dest"
    return $?
  fi
  if command -v wget > /dev/null 2>&1; then
    wget -qT 15 -O "$dest" "$url"
    return $?
  fi
  return 1
}

pnix_release_latest_tag() {
  local repo api_url tmp tag
  repo="$(pnix_release_repo)"
  api_url="${PNIX_RELEASE_API_URL:-https://api.github.com/repos/${repo}/releases/latest}"
  tmp="$(mktemp "${TMPDIR:-/tmp}/pnix-release-api.XXXXXX")" || return 1
  if ! pnix_release_fetch_url "$api_url" "$tmp" 2> /dev/null; then
    rm -f "$tmp"
    return 1
  fi
  tag="$(sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$tmp" | head -n 1)"
  rm -f "$tmp"
  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  printf '%s\n' "$tag"
}

pnix_release_verify_sha256() {
  local archive="${1:-}" sum_file="${2:-}" expected actual
  [ -f "$archive" ] && [ -f "$sum_file" ] || return 1
  expected="$(awk 'NF >= 1 { print $1; exit }' "$sum_file")"
  [[ "$expected" =~ ^[0-9a-f]{64}$ ]] || return 1
  actual="$(sha256sum -- "$archive" | awk '{print $1}')"
  [ "$actual" = "$expected" ]
}

pnix_release_verify_tar_prefix() {
  local archive="${1:-}" prefix="${2:-}" listing line
  [ -f "$archive" ] && [ -n "$prefix" ] || return 1
  listing="$(tar -tzf "$archive" 2> /dev/null)" || return 1
  [ -n "$listing" ] || return 1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    case "$line" in
      /* | *'/../'* | *'/..' | '..'*) return 1 ;;
      "${prefix}/"*) ;;
      *) return 1 ;;
    esac
  done <<< "$listing"
  return 0
}

pnix_release_detect_scope() {
  local home_prefix="${HOME:-}" sys_prefix="/usr/local"
  if [ -n "$home_prefix" ]; then
    case "${PNIX_ROOT}" in
      "${home_prefix}/"*)
        printf 'user\t\n'
        return 0
        ;;
    esac
  fi
  case "${PNIX_ROOT}" in
    */share/pnix/cores)
      sys_prefix="${PNIX_ROOT%/share/pnix/cores}"
      [ -n "$sys_prefix" ] || sys_prefix="/usr/local"
      ;;
  esac
  printf 'system\t%s\n' "$sys_prefix"
}

pnix_release_check_writable() {
  local dir="${1:-}" parent
  [ -n "$dir" ] || return 1
  parent="$(dirname "$dir")"
  if [ ! -w "$parent" ] || { [ -e "$dir" ] && [ ! -w "$dir" ]; }; then
    log_err_t msg.self_update_release_no_write "$dir"
    return 1
  fi
  return 0
}

pnix_release_apply_cores() {
  local tag="${1:-}" ver arch repo base_url dl_base tar_name
  local tmp_dl tar_file sum_file parent stage_dir stage_cores prev_dir
  local scope prefix
  local -a install_args=()

  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  pnix_release_check_writable "$PNIX_ROOT" || return 1

  ver="${tag#v}"
  arch="$(pnix_release_manifest_get "$PNIX_ROOT" arch 2> /dev/null || uname -m)"
  repo="$(pnix_release_repo)"
  base_url="${PNIX_RELEASE_BASE_URL:-https://github.com/${repo}/releases/download}"
  dl_base="${base_url%/}/${tag}"
  tar_name="pnix-cores-${ver}-${arch}.tar.gz"

  tmp_dl="$(mktemp -d "${TMPDIR:-/tmp}/pnix-update-cores.XXXXXX")" || return 1
  tar_file="${tmp_dl}/${tar_name}"
  sum_file="${tmp_dl}/${tar_name}.sha256"

  if ! pnix_release_fetch_url "${dl_base}/${tar_name}" "$tar_file" \
    || ! pnix_release_fetch_url "${dl_base}/${tar_name}.sha256" "$sum_file"; then
    log_err_t msg.self_update_release_download_failed "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi
  if ! pnix_release_verify_sha256 "$tar_file" "$sum_file"; then
    log_err_t msg.self_update_release_checksum_failed "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi
  if ! pnix_release_verify_tar_prefix "$tar_file" "pnix-cores-${ver}"; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi

  parent="$(dirname "$PNIX_ROOT")"
  stage_dir="$(mktemp -d "${parent}/.staging-cores.XXXXXX")" || {
    rm -rf "$tmp_dl"
    return 1
  }
  if ! tar -xzf "$tar_file" -C "$stage_dir"; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$stage_dir" "$tmp_dl"
    return 1
  fi
  rm -rf "$tmp_dl"

  stage_cores="${stage_dir}/pnix-cores-${ver}"
  if [ ! -f "${stage_cores}/install.sh" ]; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$stage_dir"
    return 1
  fi

  if [ -f "${PNIX_ROOT}/.pnix.local.config" ]; then
    cp -p "${PNIX_ROOT}/.pnix.local.config" "${stage_cores}/.pnix.local.config"
  fi
  if [ -f "${PNIX_ROOT}/.pnix.state" ]; then
    cp -p "${PNIX_ROOT}/.pnix.state" "${stage_cores}/.pnix.state"
  fi

  prev_dir="${parent}/cores.prev"
  rm -rf "$prev_dir"
  mv "$PNIX_ROOT" "$prev_dir"
  if ! mv "$stage_cores" "$PNIX_ROOT"; then
    mv "$prev_dir" "$PNIX_ROOT" 2> /dev/null || true
    rm -rf "$stage_dir"
    return 1
  fi
  rm -rf "$stage_dir"

  IFS=$'\t' read -r scope prefix < <(pnix_release_detect_scope)
  if [ "$scope" = "user" ]; then
    install_args=(--user --no-rc --no-configure --no-prompt)
  else
    install_args=(--system --prefix "$prefix" --no-rc --no-configure --no-prompt)
  fi

  if ! PNIX_INSTALL_NO_ELEVATE=1 PNIX_NO_PROMPT=1 \
    bash "${PNIX_ROOT}/install.sh" "${install_args[@]}" < /dev/null; then
    rm -rf "$PNIX_ROOT"
    mv "$prev_dir" "$PNIX_ROOT" 2> /dev/null || true
    return 1
  fi
  return 0
}

pnix_release_apply_profiles() {
  local tag="${1:-}" ver repo base_url dl_base tar_name
  local tmp_dl tar_file sum_file parent stage_dir stage_profiles prev_dir

  [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 1
  pnix_release_check_writable "$PNIX_PROFILES_ROOT" || return 1

  ver="${tag#v}"
  repo="$(pnix_release_repo)"
  base_url="${PNIX_RELEASE_BASE_URL:-https://github.com/${repo}/releases/download}"
  dl_base="${base_url%/}/${tag}"
  tar_name="pnix-profiles-${ver}.tar.gz"

  tmp_dl="$(mktemp -d "${TMPDIR:-/tmp}/pnix-update-profiles.XXXXXX")" || return 1
  tar_file="${tmp_dl}/${tar_name}"
  sum_file="${tmp_dl}/${tar_name}.sha256"

  if ! pnix_release_fetch_url "${dl_base}/${tar_name}" "$tar_file" \
    || ! pnix_release_fetch_url "${dl_base}/${tar_name}.sha256" "$sum_file"; then
    log_err_t msg.self_update_release_download_failed "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi
  if ! pnix_release_verify_sha256 "$tar_file" "$sum_file"; then
    log_err_t msg.self_update_release_checksum_failed "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi
  if ! pnix_release_verify_tar_prefix "$tar_file" "pnix-profiles-${ver}"; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$tmp_dl"
    return 1
  fi

  parent="$(dirname "$PNIX_PROFILES_ROOT")"
  stage_dir="$(mktemp -d "${parent}/.staging-profiles.XXXXXX")" || {
    rm -rf "$tmp_dl"
    return 1
  }
  if ! tar -xzf "$tar_file" -C "$stage_dir"; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$stage_dir" "$tmp_dl"
    return 1
  fi
  rm -rf "$tmp_dl"

  stage_profiles="${stage_dir}/pnix-profiles-${ver}"
  if [ ! -d "$stage_profiles" ]; then
    log_err_t msg.self_update_release_archive_invalid "$tar_name"
    rm -rf "$stage_dir"
    return 1
  fi
  if [ -d "${PNIX_PROFILES_ROOT}/local" ]; then
    rm -rf "${stage_profiles}/local"
    cp -a "${PNIX_PROFILES_ROOT}/local" "${stage_profiles}/local"
  fi

  prev_dir="${parent}/pnix-profiles.prev"
  rm -rf "$prev_dir"
  mv "$PNIX_PROFILES_ROOT" "$prev_dir"
  if ! mv "$stage_profiles" "$PNIX_PROFILES_ROOT"; then
    mv "$prev_dir" "$PNIX_PROFILES_ROOT" 2> /dev/null || true
    rm -rf "$stage_dir"
    return 1
  fi
  rm -rf "$stage_dir" "$prev_dir"
  return 0
}
