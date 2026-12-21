#!/bin/bash
# Build the app and install it into /Applications so it shows up in Launchpad/Spotlight.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/bundle.sh
pkill -x PetScheduler 2>/dev/null || true

DEST="/Applications/PetScheduler.app"
rm -rf "$DEST"
ditto dist/PetScheduler.app "$DEST"
# Tell Launch Services about the (possibly changed) app so its icon/name refresh.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST"

open "$DEST"
echo "Installed $DEST"
