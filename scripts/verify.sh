#!/usr/bin/env bash
# Checks that need neither DaVinci Resolve nor a trackpad.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "==> Shell syntax"
for script in scripts/*.sh; do bash -n "$script"; done

echo "==> Release tooling tests"
PYTHONPATH=scripts python3 -B -m unittest discover -s Tests/release -v

echo "==> App icon"
# PNG data in the icp4/icp5 chunks renders as colored noise at 16 and 32 px.
ICON_DIR="$(mktemp -d)"
trap 'rm -rf "$ICON_DIR"' EXIT
swift scripts/generate-icon.swift "$ICON_DIR/AppIcon.icns"
python3 - "$ICON_DIR/AppIcon.icns" <<'PY'
import struct, sys
data = open(sys.argv[1], "rb").read()
chunks, offset = {}, 8
while offset < len(data):
    kind, length = struct.unpack(">4sI", data[offset:offset + 8])
    chunks[kind.decode()] = data[offset + 8:offset + length]
    offset += length
bad = {"icp4", "icp5"} & chunks.keys()
missing = [k for k in ("ic04", "ic05") if not chunks.get(k, b"").startswith(b"ARGB")]
if bad or missing:
    sys.exit(f"Broken small icons: PNG chunks {sorted(bad)}, missing ARGB chunks {missing}")
PY

echo "==> Swift tests"
swift test
echo "==> All checks passed"
