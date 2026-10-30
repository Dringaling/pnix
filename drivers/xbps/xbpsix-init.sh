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

# Test hook: record that this backend driver was invoked.
pnix_mark_backend_called "xbpsix-init"

# ------------------------------------------------------------------------------
# 2. PATHS & CONSTANTS
# ------------------------------------------------------------------------------
TEMPLATES_DIR="${PNIX_ROOT}/templates/${PNIX_DISTRO}"
CACHED_DIR="${PNIX_ROOT}/cached_profiles/${PNIX_DISTRO}"
PROFILES_DIR="${PNIX_ROOT}/profiles/${PNIX_DISTRO}"

DEFAULT_TEMPLATE_NAME="pnix-profile.conf.template"

# Fallback template used when no template file is available.
FALLBACK_TEMPLATE='NAME="__NAME__"
VERSION="1.0_1"
DESC="Metapackage dependencies for __NAME__"
DEPS="
"
REPOS=""
TAGS="pnix metapackage"
ARCH="noarch"
MAINTAINER="pnix <pnix@localhost>"
HOMEPAGE="https://github.com/Dringaling/pnix"
LICENSE="CC0-1.0"
BUILT_WITH="pnix-0.1"
COMPRESSION="zstd"
LONG_DESC="
Metapackage managed by pnix.
Do not install/remove sub-packages manually; Edit this profile and reinstall by pnix-install instead.
Profile được quản lý bởi pnix.
Không nên tự ý gỡ gói con; hãy sửa profile này rồi cài lại bằng pnix-install.
"
FORCE="true"
'

# ------------------------------------------------------------------------------
# 3. HELP
# ------------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

# ------------------------------------------------------------------------------
# 4. ARGUMENT PARSING
# ------------------------------------------------------------------------------
ARG_TEMPLATE=""
ARG_VENV=""
ARG_OUTPUT=""
ARG_DUPLICATE=""
DO_LIST=false
DO_CACHED=false
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -l | --list)
      DO_LIST=true
      shift
      ;;
    -c | --cached)
      DO_CACHED=true
      shift
      ;;
    -t | --template)
      ARG_TEMPLATE="${2:-}"
      shift 2
      ;;
    -d | --duplicate)
      ARG_DUPLICATE="${2:-}"
      shift 2
      ;;
    -v | --venv)
      ARG_VENV="${2:-}"
      shift 2
      ;;
    -o | --output)
      ARG_OUTPUT="${2:-}"
      shift 2
      ;;
    -h | --help)
      show_help "$(basename "$0")"
      exit 0
      ;;
    --)
      shift
      POSITIONAL+=("$@")
      break
      ;;
    -*)
      log_err "Unknown option: $1"
      exit 1
      ;;
    *)
      POSITIONAL+=("$1")
      shift
      ;;
  esac
done

# Positional args: [ten-file-.conf] [ten-template] [ten-venv]
[ -z "$ARG_OUTPUT" ] && [ ${#POSITIONAL[@]} -ge 1 ] && ARG_OUTPUT="${POSITIONAL[0]}"
[ -z "$ARG_TEMPLATE" ] && [ ${#POSITIONAL[@]} -ge 2 ] && ARG_TEMPLATE="${POSITIONAL[1]}"
[ -z "$ARG_VENV" ] && [ ${#POSITIONAL[@]} -ge 3 ] && ARG_VENV="${POSITIONAL[2]}"

# ------------------------------------------------------------------------------
# 5. LIST MODES
# ------------------------------------------------------------------------------
if [ "$DO_LIST" = true ]; then
  echo "Templates available in: ${TEMPLATES_DIR}"
  echo "--------------------------------------------------"
  shopt -s nullglob
  templates=("${TEMPLATES_DIR}"/*)
  shopt -u nullglob
  if [ ${#templates[@]} -eq 0 ]; then
    echo "(templates/ directory is empty)"
    exit 0
  fi
  for t in "${templates[@]}"; do
    echo "  - $(basename "$t")"
  done
  exit 0
fi

if [ "$DO_CACHED" = true ]; then
  echo "Cached profiles available in: ${CACHED_DIR}"
  echo "--------------------------------------------------"
  shopt -s nullglob
  cached=("${CACHED_DIR}"/*.conf)
  shopt -u nullglob
  if [ ${#cached[@]} -eq 0 ]; then
    echo "(cached_profiles/ directory is empty)"
    exit 0
  fi
  for c in "${cached[@]}"; do
    echo "  - $(basename "$c")"
  done
  exit 0
fi

# ------------------------------------------------------------------------------
# 6. VALIDATION HELPERS
# ------------------------------------------------------------------------------
# Check that a .conf file defines all required fields and a valid NAME.
# Returns 0 when valid, 1 when fields are missing/unreadable, 2 when NAME is
# invalid (bad charset, reserved command name, or too long once prefixed).
conf_is_valid() {
  local file="$1" name
  [ -f "$file" ] || return 1
  name="$(
    . "$file" > /dev/null 2>&1 || exit 1
    for v in NAME VERSION DESC DEPS TAGS; do
      [ -n "${!v+x}" ] || exit 1
    done
    printf '%s\n' "$NAME"
  )" || return 1
  conf_name_is_valid "$name" || return 2
  return 0
}

# ------------------------------------------------------------------------------
# 7. DETERMINE OUTPUT FILENAME
# ------------------------------------------------------------------------------
CURRENT_DIR_NAME="$(basename "$(pwd)")"

if [ -n "$ARG_OUTPUT" ]; then
  CONF_FILENAME="$ARG_OUTPUT"
else
  CONF_FILENAME="${CURRENT_DIR_NAME}.conf"
fi
[[ "$CONF_FILENAME" != *.conf ]] && CONF_FILENAME="${CONF_FILENAME}.conf"

BASE_NAME="$(basename "$CONF_FILENAME" .conf)"

# ------------------------------------------------------------------------------
# 8. DUPLICATE MODE (-d / --duplicate)
# ------------------------------------------------------------------------------
if [ -n "$ARG_DUPLICATE" ]; then
  SRC_NAME="$ARG_DUPLICATE"
  [[ "$SRC_NAME" != *.conf ]] && SRC_NAME="${SRC_NAME}.conf"
  SRC_FILE="${CACHED_DIR}/${SRC_NAME}"

  if [ ! -f "$SRC_FILE" ]; then
    log_err "Profile '$ARG_DUPLICATE' not found in ${CACHED_DIR}"
    exit 1
  fi

  DEST_FILE="${CACHED_DIR}/${CONF_FILENAME}"
  if [ -e "$DEST_FILE" ]; then
    log_err "Destination already exists: $DEST_FILE"
    exit 1
  fi

  cp "$SRC_FILE" "$DEST_FILE"
  sed -i "s|^NAME=.*|NAME=\"${BASE_NAME}\"|" "$DEST_FILE"
  sed -i "s|^DESC=.*|DESC=\"Metapackage dependencies for ${BASE_NAME}\"|" "$DEST_FILE"

  mkdir -p "$PROFILES_DIR"
  ln -sfn "$DEST_FILE" "${PROFILES_DIR}/${CONF_FILENAME}"

  if [ ! -e "$CONF_FILENAME" ]; then
    ln -sfn "$DEST_FILE" "${PWD}/${CONF_FILENAME}"
  fi

  log_info "Duplicated '${SRC_NAME}' -> '${CONF_FILENAME}'"
  log_info "Cached:  $DEST_FILE"
  log_info "Profile: ${PROFILES_DIR}/${CONF_FILENAME}"
  exit 0
fi

# ------------------------------------------------------------------------------
# 9. HANDLE EXISTING .conf IN CURRENT DIRECTORY
# ------------------------------------------------------------------------------
if [ -e "$CONF_FILENAME" ] || [ -L "$CONF_FILENAME" ]; then
  if [ -L "$CONF_FILENAME" ]; then
    # Idempotent: a symlink already pointing into cached_profiles is fine.
    link_target="$(readlink -f "$CONF_FILENAME" 2> /dev/null || true)"
    case "$link_target" in
      "${CACHED_DIR}"/*)
        log_info "'$CONF_FILENAME' already linked to ${link_target}; nothing to do."
        exit 0
        ;;
      *)
        log_err "'$CONF_FILENAME' already exists as a symlink in current directory."
        exit 1
        ;;
    esac
  fi

  valid_rc=0
  conf_is_valid "$CONF_FILENAME" || valid_rc=$?
  if [ "$valid_rc" -eq 0 ]; then
    # Real, valid file: move into cached_profiles and symlink back.
    DEST_FILE="${CACHED_DIR}/${CONF_FILENAME}"
    if [ -e "$DEST_FILE" ]; then
      log_err "Cannot move '$CONF_FILENAME': destination already exists at $DEST_FILE"
      exit 1
    fi
    mv "$CONF_FILENAME" "$DEST_FILE"
    ln -sfn "$DEST_FILE" "${PWD}/${CONF_FILENAME}"
    log_info "Moved existing '$CONF_FILENAME' into ${CACHED_DIR} and re-linked."
    exit 0
  else
    if [ "$valid_rc" -eq 2 ]; then
      log_err "'$CONF_FILENAME' has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
    else
      log_err "'$CONF_FILENAME' exists but is missing required fields (NAME, VERSION, DESC, DEPS, TAGS)."
    fi
    log_err "Please fix or remove it, or use a different output name (-o)."
    exit 1
  fi
fi

# ------------------------------------------------------------------------------
# 10. SELECT TEMPLATE
# ------------------------------------------------------------------------------
SELECTED_TEMPLATE=""

if [ -n "$ARG_TEMPLATE" ] && [ "$ARG_TEMPLATE" != "default" ]; then
  for cand in \
    "${TEMPLATES_DIR}/${ARG_TEMPLATE}" \
    "${TEMPLATES_DIR}/${ARG_TEMPLATE}.conf" \
    "${TEMPLATES_DIR}/${ARG_TEMPLATE}.template" \
    "${TEMPLATES_DIR}/${ARG_TEMPLATE}.conf.template"; do
    if [ -f "$cand" ]; then
      SELECTED_TEMPLATE="$cand"
      break
    fi
  done
  if [ -z "$SELECTED_TEMPLATE" ]; then
    log_err "Template '$ARG_TEMPLATE' not found in ${TEMPLATES_DIR}"
    exit 1
  fi
elif [ -f "${TEMPLATES_DIR}/${DEFAULT_TEMPLATE_NAME}" ]; then
  SELECTED_TEMPLATE="${TEMPLATES_DIR}/${DEFAULT_TEMPLATE_NAME}"
else
  shopt -s nullglob
  first_file=("${TEMPLATES_DIR}"/*)
  shopt -u nullglob
  if [ ${#first_file[@]} -gt 0 ]; then
    SELECTED_TEMPLATE="${first_file[0]}"
  fi
fi

# ------------------------------------------------------------------------------
# 11. SCAN VENV FOR MISSING SHARED LIBRARIES (-v / --venv)
# ------------------------------------------------------------------------------
SUGGESTIONS=""

if [ -n "$ARG_VENV" ]; then
  if [ ! -d "$ARG_VENV" ]; then
    log_warn "Venv directory '$ARG_VENV' does not exist. Skipping venv scan."
  else
    log_info "Scanning .so files in '$ARG_VENV'..."

    mapfile -t MISSING_LIBS < <(
      find "$ARG_VENV" -type f \( -name "*.so" -o -name "*.so.*" \) -exec ldd {} + 2> /dev/null \
        | grep "not found" \
        | awk '{print $1}' \
        | sort -u
    )

    if [ ${#MISSING_LIBS[@]} -gt 0 ]; then
      log_info "Detected ${#MISSING_LIBS[@]} missing shared libraries."
      SUGGESTIONS+=$'\n  # --- [pnix scan] C/C++ libraries suggested from venv: '"$ARG_VENV"$'\n'

      HAS_XLOCATE=false
      command -v xlocate > /dev/null 2>&1 && HAS_XLOCATE=true

      for lib in "${MISSING_LIBS[@]}"; do
        PKG_HINT=""
        if [ "$HAS_XLOCATE" = true ]; then
          PKG_HINT="$(xlocate "/${lib}" 2> /dev/null | awk '{print $1}' | sort -u | head -n 1 || true)"
        fi
        if [ -n "$PKG_HINT" ]; then
          SUGGESTIONS+="  # ${PKG_HINT}>=0    # suggested for: ${lib}"$'\n'
        else
          SUGGESTIONS+="  # ???>=0           # required file: ${lib}"$'\n'
        fi
      done
    else
      log_info "All shared libraries in '$ARG_VENV' are satisfied."
    fi
  fi
fi

# ------------------------------------------------------------------------------
# 12. CREATE .conf IN CACHED_DIR
# ------------------------------------------------------------------------------
DEST_FILE="${CACHED_DIR}/${CONF_FILENAME}"
if [ -e "$DEST_FILE" ]; then
  log_err "Destination already exists: $DEST_FILE"
  exit 1
fi

if [ -n "$SELECTED_TEMPLATE" ]; then
  log_info "Creating '$CONF_FILENAME' from template '$(basename "$SELECTED_TEMPLATE")'..."
  cp "$SELECTED_TEMPLATE" "$DEST_FILE"
else
  log_info "No template found. Using built-in fallback template."
  printf '%s' "${FALLBACK_TEMPLATE//__NAME__/${BASE_NAME}}" > "$DEST_FILE"
fi

# Normalize NAME / DESC
if grep -q '^NAME=' "$DEST_FILE"; then
  sed -i "s|^NAME=.*|NAME=\"${BASE_NAME}\"|" "$DEST_FILE"
else
  sed -i "1i NAME=\"${BASE_NAME}\"" "$DEST_FILE"
fi

if grep -q '^DESC=' "$DEST_FILE"; then
  sed -i "s|^DESC=.*|DESC=\"Metapackage dependencies for ${BASE_NAME}\"|" "$DEST_FILE"
else
  sed -i "1a DESC=\"Metapackage dependencies for ${BASE_NAME}\"" "$DEST_FILE"
fi

# Inject venv suggestions right after the DEPS=" opening line
if [ -n "$SUGGESTIONS" ]; then
  awk -v inject="$SUGGESTIONS" '
    BEGIN { done = 0 }
    /^DEPS="/ && !done {
      print $0 inject
      done = 1
      next
    }
    { print }
  ' "$DEST_FILE" > "${DEST_FILE}.tmp" && mv "${DEST_FILE}.tmp" "$DEST_FILE"
fi

# ------------------------------------------------------------------------------
# 13. SYMLINK INTO CURRENT DIRECTORY
# ------------------------------------------------------------------------------
ln -sfn "$DEST_FILE" "${PWD}/${CONF_FILENAME}"

log_info "Created: $DEST_FILE"
log_info "Linked:  ${PWD}/${CONF_FILENAME}"
log_info "Edit the file, then run: pnix-install ${CONF_FILENAME}"
