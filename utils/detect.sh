
#!/usr/bin/env bash
# utils/detect.sh - Detect distro and package manager backend for pnix.
#
# Exposes:
#   pnix_detect_env()  -> sets PNIX_DISTRO, PNIX_BACKEND, PNIX_ROOT
#
# Environment overrides (mainly for tests):
#   PNIX_FORCE_DISTRO   Force a distro name (e.g. void, debian, arch)
#   PNIX_FORCE_BACKEND  Force a backend name (e.g. xbps, apt, pacman)
#   PNIX_OS_RELEASE     Path to os-release file (default: /etc/os-release)

# Resolve project root from this file's location (utils/detect.sh -> project root).
if [ -z "${PNIX_ROOT:-}" ]; then
    _pnix_detect_self="$(readlink -f "${BASH_SOURCE[0]}")"
    PNIX_ROOT="$(cd "$(dirname "$_pnix_detect_self")/.." && pwd)"
    unset _pnix_detect_self
fi
export PNIX_ROOT

# Map a distro name to its backend. Prints backend on success, returns 1 otherwise.
_pnix_backend_for_distro() {
    case "$1" in
        void) backend=xbps ;;
        debian | ubuntu | mint | linuxmint | antix) backend=apt ;;
        arch | artix) backend=pacman ;;
        *) return 1 ;;
    esac
    printf '%s\n' "$backend"
}

# Read a key from an os-release style file. Prints the unquoted value.
_pnix_os_release_get() {
    local file="$1" key="$2" line value
    [ -r "$file" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            "$key"=*)
                value="${line#*=}"
                # Strip surrounding single or double quotes.
                value="${value%\"}"
                value="${value#\"}"
                value="${value%\'}"
                value="${value#\'}"
                printf '%s\n' "$value"
                return 0
                ;;
        esac
    done <"$file"
    return 1
}

# Detect environment and export PNIX_DISTRO / PNIX_BACKEND.
# Returns 0 on success, non-zero on error (message on stderr).
pnix_detect_env() {
    local os_release="${PNIX_OS_RELEASE:-/etc/os-release}"
    local distro="" backend="" id id_like token

    # 1. Resolve distro.
    if [ -n "${PNIX_FORCE_DISTRO:-}" ]; then
        distro="$PNIX_FORCE_DISTRO"
    else
        if [ ! -r "$os_release" ]; then
            log_err "Cannot read os-release file: $os_release" >&2
            return 1
        fi

        id="$(_pnix_os_release_get "$os_release" ID || true)"
        if [ -n "$id" ] && _pnix_backend_for_distro "$id" >/dev/null 2>&1; then
            distro="$id"
        else
            id_like="$(_pnix_os_release_get "$os_release" ID_LIKE || true)"
            for token in $id_like; do
                if _pnix_backend_for_distro "$token" >/dev/null 2>&1; then
                    distro="$token"
                    break
                fi
            done
        fi

        if [ -z "$distro" ]; then
            log_err "Unsupported distribution: ID='${id:-}' ID_LIKE='${id_like:-}'" >&2
            return 1
        fi
    fi

    # 2. Resolve backend.
    if [ -n "${PNIX_FORCE_BACKEND:-}" ]; then
        backend="$PNIX_FORCE_BACKEND"
        # If a forced distro is also given, ensure they are consistent.
        if [ -n "${PNIX_FORCE_DISTRO:-}" ]; then
            local expected
            if expected="$(_pnix_backend_for_distro "$distro")"; then
                if [ "$expected" != "$backend" ]; then
                    log_err "Conflicting overrides: PNIX_FORCE_DISTRO='$distro' implies backend '$expected', but PNIX_FORCE_BACKEND='$backend'" >&2
                    return 1
                fi
            fi
        fi
    else
        if ! backend="$(_pnix_backend_for_distro "$distro")"; then
            log_err "Unsupported distribution: '$distro'" >&2
            return 1
        fi
    fi

    PNIX_DISTRO="$distro"
    PNIX_BACKEND="$backend"
    export PNIX_DISTRO PNIX_BACKEND
    return 0
}
