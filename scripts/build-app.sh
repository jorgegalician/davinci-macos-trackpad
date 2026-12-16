#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ResolveTrackpad"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"

INSTALL=false
OPEN_APP=false

for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=true ;;
    --open) OPEN_APP=true ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--install] [--open]" >&2
      exit 1
      ;;
  esac
done

CACHE_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/resolvetrackpad-build.XXXXXX")"
STAGING=""
cleanup() {
  rm -rf "$CACHE_ROOT"
  if [[ -n "$STAGING" && -d "$STAGING" ]]; then
    rm -rf "$STAGING"
  fi
}
trap cleanup EXIT
export CLANG_MODULE_CACHE_PATH="$CACHE_ROOT/clang-cache"

echo "==> Building $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release --disable-sandbox

BINARY_PATH="$(swift build -c release --disable-sandbox --show-bin-path)/$APP_NAME"
if [[ ! -f "$BINARY_PATH" ]]; then
  echo "Error: release binary not found at $BINARY_PATH" >&2
  exit 1
fi

echo "==> Generating AppIcon.icns..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
swift -module-cache-path "$CACHE_ROOT/swift-cache" "$ROOT_DIR/scripts/generate-icon.swift" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

echo "==> Assembling $APP_BUNDLE..."
cp "$BINARY_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

echo "==> Code signing $APP_BUNDLE (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" --identifier "com.resolvetrackpad.app" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Built: $APP_BUNDLE"

if [[ "$INSTALL" == true ]]; then
  TARGET="/Applications/$APP_NAME.app"
  STAGING="/Applications/.$APP_NAME.staging.$$.app"
  BACKUP="/Applications/.$APP_NAME.backup.$$.app"
  echo "==> Installing to $TARGET..."
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "==> Stopping running $APP_NAME..."
    pkill -x "$APP_NAME" || true
    sleep 0.4
  fi
  rm -rf "$STAGING" "$BACKUP"
  cp -R "$APP_BUNDLE" "$STAGING"
  codesign --verify --deep --strict "$STAGING"
  if [[ -d "$TARGET" ]]; then
    mv "$TARGET" "$BACKUP"
  fi
  if mv "$STAGING" "$TARGET"; then
    STAGING=""
    rm -rf "$BACKUP"
  else
    if [[ -d "$BACKUP" ]]; then
      mv "$BACKUP" "$TARGET"
    fi
    exit 1
  fi
  echo "==> Installed: $TARGET"
  if [[ "$OPEN_APP" == true ]]; then
    open "$TARGET"
  fi
elif [[ "$OPEN_APP" == true ]]; then
  open "$APP_BUNDLE"
fi
