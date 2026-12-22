#!/bin/bash
# Compatibility entry point. Stage a signed ZIP without changing the installed app.
set -euo pipefail
cd "$(dirname "$0")"
exec /bin/bash ./release.sh
