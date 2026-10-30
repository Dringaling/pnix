#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -Eeuo pipefail

# ------------------------------------------------------------------------------
# 1. LOCATE PROJECT ROOT & LOAD LIBRARIES
# ------------------------------------------------------------------------------
SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

. "${PNIX_ROOT}/utils/detect.sh"
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_trap_errors

# ------------------------------------------------------------------------------
# 2. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 3. ARGUMENT PARSING
# ------------------------------------------------------------------------------
CONF_FILE=""
BACKEND_FLAGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --)
      shift
      BACKEND_FLAGS=("$@")
      break
      ;;
    -*)
      # Unknown flags are forwarded to xbps-install.
      BACKEND_FLAGS+=("$1")
      shift
      ;;
    *)
      if [ -z "$CONF_FILE" ]; then
        CONF_FILE="$1"
      else
        BACKEND_FLAGS+=("$1")
      fi
      shift
      ;;
  esac
done

if [ -z "$CONF_FILE" ]; then
  log_err "No profile given."
  exit 1
fi

if [ ! -f "$CONF_FILE" ]; then
  log_err "Profile not found: $CONF_FILE"
  exit 1
fi

# ------------------------------------------------------------------------------
# 4. TEMP DIR + TRAP
# ------------------------------------------------------------------------------
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/pnix-build-XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT INT TERM HUP

# ------------------------------------------------------------------------------
# 5. LOAD PROFILE
# ------------------------------------------------------------------------------
unset -f post_install 2> /dev/null || true

NAME=""
VERSION=""
ARCH="noarch"
DESC=""
DEPS=""
REPOS=""
TAGS="pnix metapackage"
LONG_DESC=""
MAINTAINER=""
HOMEPAGE=""
LICENSE="CC0-1.0"
CONFLICTS=""
PROVIDES=""
REPLACES=""
BUILT_WITH="pnix"
COMPRESSION="zstd"
FORCE=""

. "$CONF_FILE"
# Optional hooks live next to the profile: <name>-hooks.sh.
pnix_load_conf_hooks "$CONF_FILE" || true

if [ -z "$NAME" ] || [ -z "$VERSION" ] || [ -z "$DESC" ]; then
  log_err "$CONF_FILE is missing NAME, VERSION or DESC."
  exit 1
fi

if ! conf_name_is_valid "$NAME"; then
  log_err "$CONF_FILE has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
  exit 1
fi

LICENSE="${LICENSE:-CC0-1.0}"
if ! pnix_license_is_valid "$LICENSE"; then
  log_warn "Invalid SPDX license identifier '$LICENSE'; falling back to CC0-1.0."
  LICENSE="CC0-1.0"
fi

PKG_TOKEN="$(pnix_token_ensure)" || {
  log_err "Cannot read the ownership token from $(pnix_state_file)"
  exit 1
}
PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
  log_err "Cannot derive the package name for '$NAME'."
  exit 1
}
# Installed version of a package, or nothing when it is not installed.
pkg_installed_version() {
  xbps-query -p pkgver "$1" 2> /dev/null
}

DIGEST="$(pnix_conf_digest "$CONF_FILE")" || {
  log_err "Cannot compute a digest for $CONF_FILE."
  exit 1
}

# Idempotency: skip the whole build when the profile and its helpers are
# unchanged since the last successful install (FORCE=true overrides).
if [ "${FORCE:-false}" != "true" ]; then
  RECORD="$(pnix_record_get "$PKG_NAME" || true)"
  if [ -n "$RECORD" ]; then
    rec_digest="${RECORD%% *}"
    rec_version="${RECORD#* }"
    skip=0
    if [ "$rec_digest" = "$DIGEST" ] && [ "$(pkg_installed_version "$PKG_NAME")" = "$rec_version" ]; then
      skip=1
      while IFS=$'\t' read -r stage _; do
        [ -n "$stage" ] || continue
        helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
        if [ "$(pkg_installed_version "$helper")" != "$rec_version" ]; then
          skip=0
          break
        fi
      done <<< "$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
    fi
    if [ "$skip" -eq 1 ]; then
      log_info "Profile '$NAME' is up to date (${PKG_NAME} ${rec_version}); nothing to do."
      exit 0
    fi
  fi
fi

PKG_VERSION="$(pnix_build_version "$VERSION")_$(pnix_version_rev "$VERSION")"
# Token tag is metadata only; the package name is the source of truth.
TAGS="${TAGS:+$TAGS }pnix-${PKG_TOKEN}"

# Test hook: simulate a backend failure.
if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
  log_err "Simulated backend failure (MOCK_BACKEND_FAIL=1)."
  exit 1
fi

# ------------------------------------------------------------------------------
# 6. BUILD HELPERS
# ------------------------------------------------------------------------------
DESTDIR="${TMP_DIR}/destdir"
mkdir -p "$DESTDIR"

# Normalize a dependency string: strip comments/blank lines and append >=0 when
# no operator is given. Used for DEPS and for every PRE_DEPS stage.
normalize_deps() {
  printf '%s\n' "${1:-}" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | awk '{
        for (i=1; i<=NF; i++) {
          if ($i !~ /[<>=~]/ && $i !~ /-[0-9]/) {
            $i = $i ">=0"
          }
          printf "%s ", $i
        }
      }'
}

# Build one metapackage into the local repository and install it.
# Args: name, version, description, normalized deps, long description.
build_and_install() {
  local pkg="$1" ver="$2" desc="$3" deps="$4" long_desc="$5"
  local args=()

  args+=("-A" "$ARCH")
  args+=("-n" "${pkg}-${ver}")
  args+=("-s" "$desc")
  args+=("--compression" "$COMPRESSION")
  [ -n "$deps" ] && args+=("-D" "$deps")
  [ -n "${TAGS:-}" ] && args+=("-t" "$TAGS")
  [ -n "$long_desc" ] && args+=("-S" "$long_desc")
  [ -n "${MAINTAINER:-}" ] && args+=("-m" "$MAINTAINER")
  [ -n "${HOMEPAGE:-}" ] && args+=("-H" "$HOMEPAGE")
  [ -n "${LICENSE:-}" ] && args+=("-l" "$LICENSE")
  [ -n "${CONFLICTS:-}" ] && args+=("-C" "$CONFLICTS")
  [ -n "${PROVIDES:-}" ] && args+=("-P" "$PROVIDES")
  [ -n "${REPLACES:-}" ] && args+=("-R" "$REPLACES")
  [ -n "${BUILT_WITH:-}" ] && args+=("-B" "$BUILT_WITH")

  log_info "Building metapackage: ${pkg}-${ver}"
  (
    cd "$TMP_DIR"
    xbps-create "${args[@]}" "$DESTDIR"
    log_info "Indexing local repository..."
    xbps-rindex -a ./*.xbps
  )
  log_info "Installing via xbps-install: $pkg"
  elevate xbps-install -Suy "${INSTALL_ARGS[@]}" "${REPO_ARGS[@]}" "${BACKEND_FLAGS[@]}" "$pkg"
}

# ------------------------------------------------------------------------------
# 7. INSTALL
# ------------------------------------------------------------------------------
REPO_ARGS=("--repository=$TMP_DIR")

if [ -n "${REPOS:-}" ]; then
  for r in $REPOS; do
    REPO_ARGS+=("--repository=$r")
  done
fi

INSTALL_ARGS=()
if [ "${FORCE:-false}" = "true" ]; then
  INSTALL_ARGS+=("-f")
fi

CLEAN_DEPS="$(normalize_deps "${DEPS:-}")"

# Pre-requisite stages run in order, each in its own transaction, so a stage can
# add repositories or tooling that later stages (and the profile) need.
STAGE_TABLE="$(pnix_pre_deps_stages "${PRE_DEPS:-}")"
if [ -n "$STAGE_TABLE" ]; then
  while IFS=$'\t' read -r stage stage_deps; do
    [ -n "$stage" ] || continue
    helper="$(pnix_stage_pkg_name "$PKG_NAME" "$stage")"
    if ! build_and_install "$helper" "$PKG_VERSION" \
      "Pre-requisite stage $stage for $NAME" "$(normalize_deps "$stage_deps")" ""; then
      log_err "Pre-requisite stage $stage failed for '$NAME'."
      exit 1
    fi
  done <<< "$STAGE_TABLE"
fi

build_and_install "$PKG_NAME" "$PKG_VERSION" "$DESC" "$CLEAN_DEPS" "${LONG_DESC:-}"

# ------------------------------------------------------------------------------
# 8. POST-INSTALL HOOK
# ------------------------------------------------------------------------------
if declare -f post_install > /dev/null 2>&1; then
  log_info "Running post_install() for ${PKG_NAME}..."
  post_install
  unset -f post_install 2> /dev/null || true
fi

pnix_record_set "$PKG_NAME" "$DIGEST" "$PKG_VERSION" || log_warn "Cannot record the build digest in $(pnix_state_file)."
log_info "Profile '${PKG_NAME}' installed successfully."
