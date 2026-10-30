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

# Hooks stub used when no hooks template exists.
FALLBACK_HOOKS='# Hooks for the __NAME__ profile (sourced by the backend drivers).
#
# [settings]
# Hooks run as the invoking user after the backend finished. They see NAME,
# PKG_NAME and PKG_VERSION. A non-zero exit aborts the run.
#
# [hooks]
# Define only the hooks this profile needs; remove or comment the rest.
# Keep logic here (not in <name>.conf) so it can be shellchecked and tested.

# post_install() {
#   echo "--> POST_INSTALL for ${PKG_NAME}"
# }

# post_remove() {
#   echo "--> POST_REMOVE for ${PKG_NAME}"
# }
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
POSITIONAL=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -l | --list)
      DO_LIST=true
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
  fi
  for t in "${templates[@]}"; do
    echo "  - $(basename "$t")"
  done
  echo ""
  echo "Cached profiles available in: ${CACHED_DIR}"
  echo "--------------------------------------------------"
  cached_count=0
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    echo "  - $(basename "$c")"
    cached_count=$((cached_count + 1))
  done < <(pnix_profile_confs "$CACHED_DIR")
  if [ "$cached_count" -eq 0 ]; then
    echo "(cached_profiles/ directory is empty)"
  fi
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
  pnix_bash_syntax_ok "$file" || return 1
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

# Offer to open the new profile in pnix-edit (interactive only).
prompt_open_editor() {
  local stem="$1" answer enabled
  enabled="${PNIX_EDIT_AFTER_INIT:-}"
  [ -n "$enabled" ] || enabled="$(pnix_config_get PNIX_EDIT_AFTER_INIT || true)"
  enabled="${enabled:-1}"
  [ "$enabled" = "0" ] && return 0
  [ "${PNIX_NO_PROMPT:-0}" = "1" ] && return 0
  if [ "${PNIX_ASSUME_TTY:-0}" != "1" ] && [ ! -t 0 ]; then
    return 0
  fi
  printf '[?] Open the new profile in the editor? [Y/n] '
  read -r answer || answer=""
  case "$answer" in
    n | N | no | NO) return 0 ;;
  esac
  "${PNIX_ROOT}/bin/pnix-edit.sh" "$stem" || log_warn "Editor exited with an error."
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
# ------------------------------------------------------------------------------
# 8. DUPLICATE MODE (-d / --duplicate)
# ------------------------------------------------------------------------------
if [ -n "$ARG_DUPLICATE" ]; then
  SRC_STEM="${ARG_DUPLICATE%.conf}"
  SRC_DIR="${CACHED_DIR}/${SRC_STEM}"
  SRC_FILE="${SRC_DIR}/${SRC_STEM}.conf"
  SRC_HOOKS="${SRC_DIR}/${SRC_STEM}-hooks.sh"
  if [ ! -f "$SRC_FILE" ]; then
    # Legacy flat cached profile.
    SRC_DIR=""
    SRC_FILE="${CACHED_DIR}/${SRC_STEM}.conf"
    SRC_HOOKS="${CACHED_DIR}/${SRC_STEM}-hooks.sh"
  fi
  if [ ! -f "$SRC_FILE" ]; then
    log_err "Profile '$ARG_DUPLICATE' not found in ${CACHED_DIR}"
    exit 1
  fi

  DEST_DIR="${CACHED_DIR}/${BASE_NAME}"
  if [ -e "$DEST_DIR" ] || [ -L "$DEST_DIR" ] || [ -e "${CACHED_DIR}/${CONF_FILENAME}" ]; then
    log_err "Destination already exists: ${DEST_DIR}"
    exit 1
  fi

  mkdir -p "$DEST_DIR"
  cp "$SRC_FILE" "${DEST_DIR}/${CONF_FILENAME}"
  if [ -f "$SRC_HOOKS" ]; then
    cp "$SRC_HOOKS" "${DEST_DIR}/${BASE_NAME}-hooks.sh"
  fi
  sed -i "s|^NAME=.*|NAME=\"${BASE_NAME}\"|" "${DEST_DIR}/${CONF_FILENAME}"
  sed -i "s|^DESC=.*|DESC=\"Metapackage dependencies for ${BASE_NAME}\"|" "${DEST_DIR}/${CONF_FILENAME}"

  mkdir -p "$PROFILES_DIR"
  ln -sfn "$DEST_DIR" "${PROFILES_DIR}/${BASE_NAME}"
  if [ ! -e "${PWD}/${BASE_NAME}" ] && [ ! -L "${PWD}/${BASE_NAME}" ]; then
    ln -sfn "$DEST_DIR" "${PWD}/${BASE_NAME}"
  fi

  log_info "Duplicated '${SRC_STEM}' -> '${BASE_NAME}'"
  log_info "Cached:  $DEST_DIR"
  log_info "Profile: ${PROFILES_DIR}/${BASE_NAME}"
  prompt_open_editor "$BASE_NAME"
  exit 0
fi

# ------------------------------------------------------------------------------
# 9. HANDLE EXISTING PROFILE IN THE CURRENT DIRECTORY
# ------------------------------------------------------------------------------
# A profile is a directory in cached_profiles/<distro>/<name>/ holding
# <name>.conf and (optionally) <name>-hooks.sh; the current directory gets a
# symlink to that directory. Legacy <name>.conf entries are migrated.
CURRENT_DIR_LINK="${PWD}/${BASE_NAME}"
CONF_FILE=""

if [ -L "$CURRENT_DIR_LINK" ]; then
  link_target="$(readlink -f "$CURRENT_DIR_LINK" 2> /dev/null || true)"
  case "$link_target" in
    "${CACHED_DIR}"/*)
      log_info "'${BASE_NAME}/' already linked to ${link_target}; nothing to do."
      exit 0
      ;;
    *)
      log_err "'${BASE_NAME}/' already exists as a symlink in the current directory."
      exit 1
      ;;
  esac
fi

if [ -e "$CONF_FILENAME" ] || [ -L "$CONF_FILENAME" ]; then
  if [ -L "$CONF_FILENAME" ]; then
    link_target="$(readlink -f "$CONF_FILENAME" 2> /dev/null || true)"
    case "$link_target" in
      "${CACHED_DIR}/${BASE_NAME}/${CONF_FILENAME}")
        log_info "'$CONF_FILENAME' already linked to ${link_target}; nothing to do."
        exit 0
        ;;
      "${CACHED_DIR}/${CONF_FILENAME}")
        # Legacy flat cached file: rebuild the directory layout around it.
        CONF_FILE="$link_target"
        rm -f "$CONF_FILENAME"
        ;;
      "${CACHED_DIR}"/*)
        log_info "'$CONF_FILENAME' already linked to ${link_target}; nothing to do."
        exit 0
        ;;
      *)
        log_err "'$CONF_FILENAME' is a symlink outside ${CACHED_DIR}; refusing to move it."
        exit 1
        ;;
    esac
  else
    CONF_FILE="$CONF_FILENAME"
  fi

  valid_rc=0
  conf_is_valid "$CONF_FILE" || valid_rc=$?
  if [ "$valid_rc" -ne 0 ]; then
    if [ "$valid_rc" -eq 2 ]; then
      log_err "'${BASE_NAME}.conf' has an invalid NAME: use lowercase [a-z0-9+._-], keep it short, and avoid pnix command names."
    else
      log_err "'${BASE_NAME}.conf' exists but is invalid (missing NAME, VERSION, DESC, DEPS, TAGS or bad bash syntax)."
    fi
    log_err "Please fix or remove it, or use a different output name (-o)."
    exit 1
  fi

  DEST_DIR="${CACHED_DIR}/${BASE_NAME}"
  if [ -e "$DEST_DIR" ] || [ -L "$DEST_DIR" ]; then
    log_err "Cannot migrate '${CONF_FILENAME}': destination already exists at $DEST_DIR"
    exit 1
  fi
  mkdir -p "$DEST_DIR"
  mv "$CONF_FILE" "${DEST_DIR}/${CONF_FILENAME}"
  if [ -f "${PWD}/${BASE_NAME}-hooks.sh" ]; then
    mv "${PWD}/${BASE_NAME}-hooks.sh" "${DEST_DIR}/${BASE_NAME}-hooks.sh"
  fi
  ln -sfn "${DEST_DIR}/${CONF_FILENAME}" "${PWD}/${CONF_FILENAME}"
  ln -sfn "$DEST_DIR" "$CURRENT_DIR_LINK"
  mkdir -p "$PROFILES_DIR"
  ln -sfn "$DEST_DIR" "${PROFILES_DIR}/${BASE_NAME}"
  log_info "Moved existing '${CONF_FILENAME}' into ${DEST_DIR} and re-linked."
  if [ ! -f "${DEST_DIR}/${BASE_NAME}-hooks.sh" ] && pnix_conf_has_inline_hooks "${DEST_DIR}/${CONF_FILENAME}"; then
    log_info "Tip: move post_install()/post_remove() into ${DEST_DIR}/${BASE_NAME}-hooks.sh."
  fi
  prompt_open_editor "$BASE_NAME"
  exit 0
fi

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
  first_file=()
  for cand in "${TEMPLATES_DIR}"/*; do
    case "$cand" in
      *-hooks.sh.template) continue ;;
    esac
    first_file+=("$cand")
  done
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
# ------------------------------------------------------------------------------
# 12. CREATE PROFILE DIRECTORY IN CACHED_DIR
# ------------------------------------------------------------------------------
DEST_DIR="${CACHED_DIR}/${BASE_NAME}"
DEST_FILE="${DEST_DIR}/${CONF_FILENAME}"
if [ -e "$DEST_DIR" ] || [ -L "$DEST_DIR" ] || [ -e "${CACHED_DIR}/${CONF_FILENAME}" ]; then
  log_err "Destination already exists: $DEST_DIR"
  exit 1
fi

mkdir -p "$DEST_DIR"

if [ -n "$SELECTED_TEMPLATE" ]; then
  log_info "Creating '${CONF_FILENAME}' from template '$(basename "$SELECTED_TEMPLATE")'..."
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

# Hooks file: template when available, built-in stub otherwise.
HOOKS_FILE="${DEST_DIR}/${BASE_NAME}-hooks.sh"
SELECTED_HOOKS_TEMPLATE=""
for cand in \
  "${TEMPLATES_DIR}/pnix-profile-hooks.sh.template" \
  "${TEMPLATES_DIR}/pnix-hooks.sh.template"; do
  if [ -f "$cand" ]; then
    SELECTED_HOOKS_TEMPLATE="$cand"
    break
  fi
done
if [ -n "$SELECTED_HOOKS_TEMPLATE" ]; then
  cp "$SELECTED_HOOKS_TEMPLATE" "$HOOKS_FILE"
else
  printf '%s' "$FALLBACK_HOOKS" > "$HOOKS_FILE"
fi
sed -i "s|__NAME__|${BASE_NAME}|g" "$HOOKS_FILE"

# ------------------------------------------------------------------------------
# 13. LINK THE PROFILE DIRECTORY INTO profiles/ AND THE CURRENT DIRECTORY
# ------------------------------------------------------------------------------
mkdir -p "$PROFILES_DIR"
ln -sfn "$DEST_DIR" "${PROFILES_DIR}/${BASE_NAME}"

if [ -e "${PWD}/${BASE_NAME}" ] || [ -L "${PWD}/${BASE_NAME}" ]; then
  log_warn "Skipping link: '${PWD}/${BASE_NAME}' already exists."
else
  ln -sfn "$DEST_DIR" "${PWD}/${BASE_NAME}"
  log_info "Linked:  ${PWD}/${BASE_NAME} -> ${DEST_DIR}"
fi

log_info "Created: ${DEST_DIR}"
log_info "Hooks:   ${HOOKS_FILE}"
log_info "Edit the profile, then run: pnix-install ${BASE_NAME}"
prompt_open_editor "$BASE_NAME"
