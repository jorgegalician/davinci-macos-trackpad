#!/usr/bin/env bash
# Source after setting ROOT_DIR.
#
# macOS ties the Accessibility grant to the app's signature. An ad-hoc signature changes with
# every build, so each update would silently lose the permission. Releases use one self-signed
# certificate instead, and it must never change.
RELEASE_CERT_SHA1=A53C1C6EEC3427882831F620DE8C88CD5FA46F23
SPARKLE_ACCOUNT=com.resolvetrackpad.app
SPARKLE_DIR="$ROOT_DIR/.build/artifacts/sparkle/Sparkle"

if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$CODESIGN_IDENTITY"
elif security find-identity -p codesigning 2>/dev/null | grep -q "$RELEASE_CERT_SHA1"; then
  SIGN_IDENTITY="$RELEASE_CERT_SHA1"
else
  SIGN_IDENTITY=-
fi
