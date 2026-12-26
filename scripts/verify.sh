#!/usr/bin/env bash
# Checks that need neither DaVinci Resolve nor a trackpad.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "==> Shell syntax"
for script in scripts/*.sh; do bash -n "$script"; done

echo "==> Release tooling tests"
PYTHONPATH=scripts python3 -B -m unittest discover -s Tests/release -v

echo "==> Swift tests"
swift test
echo "==> All checks passed"
