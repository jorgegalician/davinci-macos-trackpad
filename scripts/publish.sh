#!/usr/bin/env bash
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"
source scripts/signing.sh
export SPARKLE_ACCOUNT SPARKLE_BIN="$SPARKLE_DIR/bin"
swift package resolve
exec python3 -u scripts/publish.py "$@"
