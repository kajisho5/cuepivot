#!/bin/bash
# Install the external client separately. No SDK, saved cameras or credentials in the app.
set -euo pipefail
cd "$(dirname "$0")/.."
root="${CUEPIVOT_OSMO_HOME:-$HOME/Library/Application Support/CuePivot/Osmo}"
revision=96cff353fb2ea582ed2e9835b183a82aeecf430b
src="$root/$revision"
if [[ ${1:-} = setup ]]; then
    mkdir -p "$root"
    "${PYTHON:-python3}" -c 'import sys; assert sys.version_info >= (3, 11), "Python 3.11+ required"'
    if [[ ! -d "$src/.git" ]]; then
        git clone --no-checkout https://github.com/luisreysan/osmo-client.git "$src"
        git -C "$src" checkout --detach "$revision"
    fi
    "${PYTHON:-python3}" -m venv "$root/env"
    "$root/env/bin/python" -m pip install 'bleak==3.1.0' 'av==19.1.0' 'pillow==13.0.0'
    echo "Installed locally. Start with scripts/osmo.sh"
    exit
fi
[[ -x "$root/env/bin/python" && -d "$src/.git" ]] || { echo "Run scripts/osmo.sh setup first." >&2; exit 1; }
[[ "$(git -C "$src" rev-parse HEAD)" = "$revision" ]] && git -C "$src" diff --quiet HEAD -- ||
    { echo "Unexpected osmo-client version or local edits." >&2; exit 1; }
export PYTHONDONTWRITEBYTECODE=1
export PYTHONPATH="$src"
exec "$root/env/bin/python" Tools/Osmo/launch.py "$@"
