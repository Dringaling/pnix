#!/usr/bin/env bash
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
LICENSE=""
CONFLICTS=""
PROVIDES=""
REPLACES=""
BUILT_WITH="pnix"
COMPRESSION="zstd"
FORCE=""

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
PKG_VERSION="$(pnix_build_version "$VERSION")_$(pnix_version_rev "$VERSION")"
# Token tag is metadata only; the package name is the source of truth.
TAGS="${TAGS:+$TAGS }pnix-${PKG_TOKEN}"

# Test hook: simulate a backend failure.
if [ "${MOCK_BACKEND_FAIL:-0}" = "1" ]; then
  log_err "Simulated backend failure (MOCK_BACKEND_FAIL=1)."
  exit 1
fi

# ------------------------------------------------------------------------------
# 6. BUILD METAPACKAGE
# ------------------------------------------------------------------------------
DESTDIR="${TMP_DIR}/destdir"
mkdir -p "$DESTDIR"

# Normalize DEPS: strip comments/blank lines, append >=0 when no operator.
CLEAN_DEPS=""
if [ -n "${DEPS:-}" ]; then
  CLEAN_DEPS=$(printf '%s\n' "$DEPS" \
    | sed -e 's/#.*//' -e '/^[[:space:]]*$/d' \
    | awk '{
        for (i=1; i<=NF; i++) {
          if ($i !~ /[<>=~]/ && $i !~ /-[0-9]/) {
            $i = $i ">=0"
          }
          printf "%s ", $i
        }
      }')
fi

CREATE_ARGS=()
CREATE_ARGS+=("-A" "$ARCH")
CREATE_ARGS+=("-n" "${PKG_NAME}-${PKG_VERSION}")
CREATE_ARGS+=("-s" "$DESC")
CREATE_ARGS+=("--compression" "$COMPRESSION")

[ -n "$CLEAN_DEPS" ] && CREATE_ARGS+=("-D" "$CLEAN_DEPS")
[ -n "${TAGS:-}" ] && CREATE_ARGS+=("-t" "$TAGS")
[ -n "${LONG_DESC:-}" ] && CREATE_ARGS+=("-S" "$LONG_DESC")
[ -n "${MAINTAINER:-}" ] && CREATE_ARGS+=("-m" "$MAINTAINER")
[ -n "${HOMEPAGE:-}" ] && CREATE_ARGS+=("-H" "$HOMEPAGE")
[ -n "${LICENSE:-}" ] && CREATE_ARGS+=("-l" "$LICENSE")
[ -n "${CONFLICTS:-}" ] && CREATE_ARGS+=("-C" "$CONFLICTS")
[ -n "${PROVIDES:-}" ] && CREATE_ARGS+=("-P" "$PROVIDES")
[ -n "${REPLACES:-}" ] && CREATE_ARGS+=("-R" "$REPLACES")
[ -n "${BUILT_WITH:-}" ] && CREATE_ARGS+=("-B" "$BUILT_WITH")

log_info "Building metapackage: ${PKG_NAME}-${PKG_VERSION}"
(
  cd "$TMP_DIR"
  xbps-create "${CREATE_ARGS[@]}" "$DESTDIR"
  log_info "Indexing local repository..."
  xbps-rindex -a ./*.xbps
)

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

log_info "Installing via xbps-install..."
elevate xbps-install -Suy "${INSTALL_ARGS[@]}" "${REPO_ARGS[@]}" "${BACKEND_FLAGS[@]}" "$PKG_NAME"

# ------------------------------------------------------------------------------
# 8. POST-INSTALL HOOK
# ------------------------------------------------------------------------------
if declare -f post_install > /dev/null 2>&1; then
  log_info "Running post_install() for ${PKG_NAME}..."
  post_install
  unset -f post_install 2> /dev/null || true
fi

log_info "Profile '${PKG_NAME}' installed successfully."
