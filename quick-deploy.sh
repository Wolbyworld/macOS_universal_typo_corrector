#!/bin/bash
# Never overwrite the installed app or reset Accessibility grants.
set -euo pipefail
cd "$(dirname "$0")"
exec /bin/bash ./release.sh
