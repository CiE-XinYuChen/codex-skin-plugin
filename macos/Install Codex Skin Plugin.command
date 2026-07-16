#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd -P)"
"$ROOT/scripts/prepare-downloaded-package-macos.sh" --prompt
exec "$ROOT/scripts/install-codex-skin-plugin-macos.sh"
