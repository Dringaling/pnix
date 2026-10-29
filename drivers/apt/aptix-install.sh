#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 Dringaling
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail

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
pnix_mark_backend_called "$(basename "$0" .sh)"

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
ARCH="all"
DESC=""
DEPS=""
LONG_DESC=""
MAINTAINER="pnix <pnix@localhost>"
HOMEPAGE=""
CONFLICTS=""
PROVIDES=""
REPLACES=""
SECTION=""
PRIORITY="optional"

. "$CONF_FILE"

if [ -z "$NAME" ] || [ -z "$VERSION" ] || [ -z "$DESC" ]; then
  log_err "$CONF_FILE is missing NAME, VERSION or DESC."
  exit 1
fi

if ! conf_name_is_valid "$NAME"; then
  log_err "$CONF_FILE has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
  exit 1
fi

PKG_TOKEN="$(pnix_token_ensure)" || {
  log_err "Cannot read the ownership token from $(pnix_state_file)"
  exit 1
}
PKG_NAME="$(pnix_pkg_name "$NAME" "$PKG_TOKEN")" || {
  log_err "Cannot derive the package name for '$NAME'."
  exit 1
}
PKG_VERSION="$(pnix_build_version "$VERSION")"
# Token section is metadata only; the package name is the source of truth.
SECTION="${SECTION:-pnix-$PKG_TOKEN}"

# ------------------------------------------------------------------------------
# 6. ENSURE equivs IS AVAILABLE
# ------------------------------------------------------------------------------
if ! command -v equivs-build > /dev/null 2>&1; then
  log_info "equivs-build not found; installing 'equivs'..."
  elevate apt-get update -y
  elevate apt-get install -y equivs
fi

# ------------------------------------------------------------------------------
# 7. BUILD METAPACKAGE (equivs control file)
# ------------------------------------------------------------------------------
# Normalize DEPS: strip comments/blank lines, join with commas for Depends.
CLEAN_DEPS=""
if [ -n "${DEPS:-}" ]; then
  CLEAN_DEPS=$(printf '%s\n' "$DEPS" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | tr '\n' ' ' \
    | tr -s ' ' \
    | sed -e 's/^ //' -e 's/ $//' \
    | tr ' ' ',')
fi

CONTROL_FILE="${TMP_DIR}/control"
{
  echo "Section: ${SECTION}"
  echo "Priority: ${PRIORITY}"
  echo "Standards-Version: 4.6.0"
  echo "Homepage: ${HOMEPAGE}"
  echo "Package: ${PKG_NAME}"
  echo "Version: ${PKG_VERSION}"
  echo "Maintainer: ${MAINTAINER}"
  echo "Architecture: ${ARCH}"
  [ -n "$CLEAN_DEPS" ] && echo "Depends: ${CLEAN_DEPS}"
  [ -n "${CONFLICTS:-}" ] && echo "Conflicts: ${CONFLICTS}"
  [ -n "${PROVIDES:-}" ] && echo "Provides: ${PROVIDES}"
  [ -n "${REPLACES:-}" ] && echo "Replaces: ${REPLACES}"
  echo "Description: ${DESC}"
  if [ -n "${LONG_DESC:-}" ]; then
    printf '%s\n' "$LONG_DESC" | sed 's/^/ /'
  fi
} > "$CONTROL_FILE"

log_info "Building metapackage: ${PKG_NAME}-${PKG_VERSION}"
(
  cd "$TMP_DIR"
  equivs-build control > /dev/null
)

DEB_FILE="$(find "$TMP_DIR" -maxdepth 1 -name '*.deb' -print -quit)"
if [ -z "$DEB_FILE" ]; then
  log_err "equivs-build did not produce a .deb file."
  exit 1
fi

# ------------------------------------------------------------------------------
# 8. INSTALL
# ------------------------------------------------------------------------------
log_info "Installing via apt-get..."
elevate apt-get install -y "${BACKEND_FLAGS[@]}" "$DEB_FILE"

# ------------------------------------------------------------------------------
# 9. POST-INSTALL HOOK
# ------------------------------------------------------------------------------
if declare -f post_install > /dev/null 2>&1; then
  log_info "Running post_install() for ${PKG_NAME}..."
  post_install
  unset -f post_install 2> /dev/null || true
fi

log_info "Profile '${PKG_NAME}' installed successfully."
