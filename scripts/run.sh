#!/bin/bash
# Rebuild the .app and (re)launch it.
set -euo pipefail
cd "$(dirname "$0")/.."
pkill -x PetScheduler 2>/dev/null || true
./scripts/bundle.sh
open dist/PetScheduler.app
