
#!/usr/bin/env bash
set -euo pipefail

SOURCE="${BASH_SOURCE[0]}"
while [ -L "$SOURCE" ]; do
  DIR="$(cd -P "$(dirname "$SOURCE")" > /dev/null 2>&1 && pwd)"
  SOURCE="$(readlink "$SOURCE")"
  [[ $SOURCE != /* ]] && SOURCE="$DIR/$SOURCE"
done
PNIX_ROOT="$(cd -P "$(dirname "$SOURCE")/../.." > /dev/null 2>&1 && pwd)"
export PNIX_ROOT

# shellcheck source=../../utils/detect.sh
# shellcheck disable=SC1091
. "${PNIX_ROOT}/utils/detect.sh"
# shellcheck source=../../utils/common.sh
# shellcheck disable=SC1091
. "${PNIX_ROOT}/utils/common.sh"

pnix_detect_env
pnix_mark_backend_called "$(basename "$0" .sh)"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  show_help "$(basename "$0")"
  exit 0
fi

log_err "aptix-list: not yet implemented."
exit 1
